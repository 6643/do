use anyhow::{Context, Result, bail};
use futures::channel::oneshot;
use std::alloc::{Layout, alloc_zeroed, dealloc};
use std::collections::{HashMap, VecDeque};
use std::future::Future;
use std::mem::size_of;
use std::path::Path;
use std::pin::Pin;
use std::ptr::{copy_nonoverlapping, write_bytes};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::task::{Context as TaskContext, Poll};
use wasmtime::component::{
    Component, Linker, Resource, ResourceTable, ResourceType, Source, StreamConsumer, StreamReader,
    StreamResult,
};
use wasmtime::{Config, Engine, LinearMemory, MemoryCreator, MemoryType, Store, StoreContextMut};

const TYPES_INSTANCE: &str = "do:recursive-producer/types@0.1.0";
const SOURCE_INSTANCE: &str = "do:recursive-producer/source@0.1.0";
const SINK_INSTANCE: &str = "do:recursive-producer/sink@0.1.0";
const TEST_TRACE_INSTANCE: &str = "do:recursive-producer/test-trace@0.1.0";
const TEST_ALLOCATOR_MEMORY_BYTES: usize = 3 * 65_536;
const TEST_MEMORY_PAGE_BYTES: usize = 65_536;
const TEST_TRACE_WORD_COUNT: usize = 8;
const TEST_TRACE_BYTES: usize = TEST_TRACE_WORD_COUNT * size_of::<u32>();
const TEST_TRACE_MAGIC: u32 = 0x5250_5244;
const SCALAR_SOURCE_INSTANCE: &str = "do:recursive-producer-scalar/source@0.1.0";
const SCALAR_SINK_INSTANCE: &str = "do:recursive-producer-scalar/sink@0.1.0";
const TUPLE_LIST_SOURCE_INSTANCE: &str = "do:recursive-producer-tuple-list/source@0.1.0";
const TUPLE_LIST_SINK_INSTANCE: &str = "do:recursive-producer-tuple-list/sink@0.1.0";
const VARIANT_TYPES_INSTANCE: &str = "do:recursive-producer-variant/types@0.1.0";
const VARIANT_SOURCE_INSTANCE: &str = "do:recursive-producer-variant/source@0.1.0";
const VARIANT_SINK_INSTANCE: &str = "do:recursive-producer-variant/sink@0.1.0";
const VARIANT_LIST_TYPES_INSTANCE: &str = "do:recursive-producer-variant-list/types@0.1.0";
const VARIANT_LIST_SOURCE_INSTANCE: &str = "do:recursive-producer-variant-list/source@0.1.0";
const VARIANT_LIST_SINK_INSTANCE: &str = "do:recursive-producer-variant-list/sink@0.1.0";

type PairList = Vec<(u32, u32, Vec<u32>)>;
type ReceivedEntry = (PairList, u32);
type HostGateSenders = Arc<Mutex<Vec<Option<oneshot::Sender<()>>>>>;
type HostGateReceivers = Arc<Mutex<VecDeque<oneshot::Receiver<()>>>>;

pub struct Ticket {
    seed: u32,
    host_drop_counter: Option<Arc<AtomicUsize>>,
}

impl Drop for Ticket {
    fn drop(&mut self) {
        if let Some(counter) = &self.host_drop_counter {
            counter.fetch_add(1, Ordering::Relaxed);
        }
    }
}

#[derive(
    Clone,
    Copy,
    Debug,
    PartialEq,
    Eq,
    wasmtime::component::ComponentType,
    wasmtime::component::Lift,
    wasmtime::component::Lower,
)]
#[component(enum)]
#[repr(u8)]
#[allow(dead_code)]
enum ErrorCode {
    #[component(name = "io")]
    Io,
    #[component(name = "pipe")]
    Pipe,
    #[component(name = "invalid-mode")]
    InvalidMode,
}

#[derive(
    wasmtime::component::ComponentType, wasmtime::component::Lift, wasmtime::component::Lower,
)]
#[component(record)]
struct Details {
    pairs: HashMap<u32, (u32, Vec<u32>)>,
}

#[derive(
    wasmtime::component::ComponentType, wasmtime::component::Lift, wasmtime::component::Lower,
)]
#[component(record)]
struct Entry {
    data: Details,
    ticket: Resource<Ticket>,
}

#[derive(
    wasmtime::component::ComponentType, wasmtime::component::Lift, wasmtime::component::Lower,
)]
#[component(variant)]
enum ProducerEvent {
    #[component(name = "ticket")]
    Ticket(Resource<Ticket>),
    #[component(name = "idle")]
    Idle,
    #[component(name = "value")]
    Value(u32),
}

#[derive(
    wasmtime::component::ComponentType, wasmtime::component::Lift, wasmtime::component::Lower,
)]
#[component(variant)]
enum ProducerVariantListEvent {
    #[component(name = "ticket")]
    Ticket(Resource<Ticket>),
    #[component(name = "idle")]
    Idle,
    #[component(name = "values")]
    Values(Vec<u32>),
    #[component(name = "value")]
    Value(u32),
}

#[derive(Clone, Debug, Eq, PartialEq)]
enum ObservedVariant {
    Ticket(u32),
    Idle,
    Values(Vec<u32>),
    Value(u32),
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Case {
    Ready,
    EmptyMap,
    EmptyList,
    NestedListOverCapacity,
    MapOverCapacity,
    AllocatorFailure,
    Pending,
    SinkErrorBefore,
    SinkErrorAfter,
    CancelBeforeTransfer,
    CancelAfterTransfer,
    EarlyDropBeforeTransfer,
    EarlyDropAfterTransfer,
    Repeat,
    Invalid,
}

#[derive(Clone, Copy)]
enum ScalarCase {
    Zero,
    Nonzero,
}

impl ScalarCase {
    fn label(self) -> &'static str {
        match self {
            Self::Zero => "scalar-zero",
            Self::Nonzero => "scalar-nonzero",
        }
    }

    fn input(self) -> u32 {
        match self {
            Self::Zero => 0,
            Self::Nonzero => 1,
        }
    }

    fn expected(self) -> u32 {
        match self {
            Self::Zero => 0,
            Self::Nonzero => u32::MAX,
        }
    }
}

#[derive(Clone, Copy)]
enum TupleListCase {
    Empty,
    Nonempty,
}

impl TupleListCase {
    fn label(self) -> &'static str {
        match self {
            Self::Empty => "tuple-list-empty",
            Self::Nonempty => "tuple-list-nonempty",
        }
    }

    fn input(self) -> u32 {
        match self {
            Self::Empty => 0,
            Self::Nonempty => 1,
        }
    }

    fn expected(self) -> (u64, Vec<u32>) {
        match self {
            Self::Empty => (0x0102_0304_0506_0708, Vec::new()),
            Self::Nonempty => (0x0807_0605_0403_0201, vec![0, 7, u32::MAX]),
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum VariantCase {
    Ticket,
    Idle,
    Value,
    SinkErrorBefore,
    CancelBeforeTransfer,
    CancelAfterTransfer,
    EarlyDropBeforeTransfer,
    EarlyDropAfterTransfer,
    Repeat,
}

impl VariantCase {
    fn parse(value: &str) -> Result<Self> {
        match value {
            "variant-ticket" => Ok(Self::Ticket),
            "variant-idle" => Ok(Self::Idle),
            "variant-value" => Ok(Self::Value),
            "variant-sink-error-before" => Ok(Self::SinkErrorBefore),
            "variant-cancel-before-transfer" => Ok(Self::CancelBeforeTransfer),
            "variant-cancel-after-transfer" => Ok(Self::CancelAfterTransfer),
            "variant-early-drop-before-transfer" => Ok(Self::EarlyDropBeforeTransfer),
            "variant-early-drop-after-transfer" => Ok(Self::EarlyDropAfterTransfer),
            "variant-repeat" => Ok(Self::Repeat),
            other => bail!("unknown recursive producer variant case: {other}"),
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ticket => "variant-ticket",
            Self::Idle => "variant-idle",
            Self::Value => "variant-value",
            Self::SinkErrorBefore => "variant-sink-error-before",
            Self::CancelBeforeTransfer => "variant-cancel-before-transfer",
            Self::CancelAfterTransfer => "variant-cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "variant-early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "variant-early-drop-after-transfer",
            Self::Repeat => "variant-repeat",
        }
    }

    fn input(self) -> u32 {
        match self {
            Self::Ticket | Self::Idle | Self::Value => 0,
            Self::SinkErrorBefore => 2,
            Self::CancelBeforeTransfer => 3,
            Self::CancelAfterTransfer => 4,
            Self::EarlyDropBeforeTransfer => 5,
            Self::EarlyDropAfterTransfer => 6,
            Self::Repeat => 7,
        }
    }

    fn is_ticket(self) -> bool {
        !matches!(self, Self::Idle | Self::Value)
    }

    fn is_sink_error_before(self) -> bool {
        self == Self::SinkErrorBefore
    }

    fn should_hold_call(self) -> bool {
        matches!(
            self,
            Self::CancelBeforeTransfer
                | Self::CancelAfterTransfer
                | Self::EarlyDropBeforeTransfer
                | Self::EarlyDropAfterTransfer
        )
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        match self {
            Self::SinkErrorBefore
            | Self::CancelBeforeTransfer
            | Self::CancelAfterTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::EarlyDropAfterTransfer => Err(ErrorCode::Pipe),
            Self::Ticket | Self::Idle | Self::Value | Self::Repeat => Ok(()),
        }
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::Repeat { 4 } else { 1 }
    }

    fn expected_received(self) -> Vec<ObservedVariant> {
        match self {
            Self::Ticket | Self::CancelAfterTransfer | Self::EarlyDropAfterTransfer => {
                vec![ObservedVariant::Ticket(901)]
            }
            Self::Idle => vec![ObservedVariant::Idle],
            Self::Value => vec![ObservedVariant::Value(3735928559)],
            Self::SinkErrorBefore | Self::CancelBeforeTransfer | Self::EarlyDropBeforeTransfer => {
                Vec::new()
            }
            Self::Repeat => vec![ObservedVariant::Ticket(901); 4],
        }
    }

    fn expected_resource_drops(self) -> u32 {
        match self {
            Self::SinkErrorBefore | Self::CancelBeforeTransfer | Self::EarlyDropBeforeTransfer => {
                self.expected_invocations()
            }
            _ => 0,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum VariantListCase {
    Ticket,
    Idle,
    ValuesEmpty,
    ValuesNonempty,
    Value,
    OverCapacity,
    SinkErrorBefore,
    Repeat,
}

impl VariantListCase {
    fn parse(value: &str) -> Result<Self> {
        match value {
            "variant-list-ticket" => Ok(Self::Ticket),
            "variant-list-idle" => Ok(Self::Idle),
            "variant-list-values-empty" => Ok(Self::ValuesEmpty),
            "variant-list-values-nonempty" => Ok(Self::ValuesNonempty),
            "variant-list-value" => Ok(Self::Value),
            "variant-list-over-capacity" => Ok(Self::OverCapacity),
            "variant-list-sink-error-before" => Ok(Self::SinkErrorBefore),
            "variant-list-repeat" => Ok(Self::Repeat),
            other => bail!("unknown recursive producer variant-list case: {other}"),
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ticket => "variant-list-ticket",
            Self::Idle => "variant-list-idle",
            Self::ValuesEmpty => "variant-list-values-empty",
            Self::ValuesNonempty => "variant-list-values-nonempty",
            Self::Value => "variant-list-value",
            Self::OverCapacity => "variant-list-over-capacity",
            Self::SinkErrorBefore => "variant-list-sink-error-before",
            Self::Repeat => "variant-list-repeat",
        }
    }

    fn input(self) -> u32 {
        // The producer template reserves modes 3-7 for lifecycle probes.
        match self {
            Self::Ticket => 0,
            Self::Idle
            | Self::ValuesEmpty
            | Self::ValuesNonempty
            | Self::Value
            | Self::OverCapacity
            | Self::SinkErrorBefore
            | Self::Repeat => 0,
        }
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        match self {
            Self::OverCapacity => Err(ErrorCode::InvalidMode),
            Self::SinkErrorBefore => Err(ErrorCode::Pipe),
            _ => Ok(()),
        }
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::Repeat { 4 } else { 1 }
    }

    fn expected_created(self) -> u32 {
        u32::from(self == Self::Ticket)
    }

    fn expected_sink_calls(self) -> u32 {
        if self == Self::OverCapacity {
            0
        } else {
            self.expected_invocations()
        }
    }

    fn expected_received(self) -> Vec<ObservedVariant> {
        match self {
            Self::Ticket => vec![ObservedVariant::Ticket(901)],
            Self::Idle => vec![ObservedVariant::Idle],
            Self::ValuesEmpty => vec![ObservedVariant::Values(Vec::new())],
            Self::ValuesNonempty => vec![ObservedVariant::Values(vec![10, 20, 30])],
            Self::Value => vec![ObservedVariant::Value(3735928559)],
            Self::OverCapacity | Self::SinkErrorBefore => Vec::new(),
            Self::Repeat => vec![ObservedVariant::Values(vec![7, 8, 9]); 4],
        }
    }

    fn expected_allocations(self) -> u32 {
        match self {
            Self::ValuesNonempty | Self::OverCapacity | Self::SinkErrorBefore => 1,
            Self::Repeat => self.expected_invocations(),
            Self::Ticket | Self::Idle | Self::ValuesEmpty | Self::Value => 0,
        }
    }

    fn expected_releases(self) -> u32 {
        self.expected_allocations()
    }

    fn expected_host_drops(self) -> u32 {
        self.expected_created()
    }
}

impl Case {
    fn parse(value: &str) -> Result<Self> {
        match value {
            "ready" => Ok(Self::Ready),
            "empty-map" => Ok(Self::EmptyMap),
            "empty-list" => Ok(Self::EmptyList),
            "nested-list-over-capacity" => Ok(Self::NestedListOverCapacity),
            "map-over-capacity" => Ok(Self::MapOverCapacity),
            "allocator-failure" => Ok(Self::AllocatorFailure),
            "pending" => Ok(Self::Pending),
            "sink-error-before" => Ok(Self::SinkErrorBefore),
            "sink-error-after" => Ok(Self::SinkErrorAfter),
            "cancel-before-transfer" => Ok(Self::CancelBeforeTransfer),
            "cancel-after-transfer" => Ok(Self::CancelAfterTransfer),
            "early-drop-before-transfer" => Ok(Self::EarlyDropBeforeTransfer),
            "early-drop-after-transfer" => Ok(Self::EarlyDropAfterTransfer),
            "repeat" => Ok(Self::Repeat),
            "invalid" => Ok(Self::Invalid),
            other => bail!("unknown recursive producer case: {other}"),
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ready => "ready",
            Self::EmptyMap => "empty-map",
            Self::EmptyList => "empty-list",
            Self::NestedListOverCapacity => "nested-list-over-capacity",
            Self::MapOverCapacity => "map-over-capacity",
            Self::AllocatorFailure => "allocator-failure",
            Self::Pending => "pending",
            Self::SinkErrorBefore => "sink-error-before",
            Self::SinkErrorAfter => "sink-error-after",
            Self::CancelBeforeTransfer => "cancel-before-transfer",
            Self::CancelAfterTransfer => "cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "early-drop-after-transfer",
            Self::Repeat => "repeat",
            Self::Invalid => "invalid",
        }
    }

    fn input(self) -> u32 {
        match self {
            Self::Ready
            | Self::EmptyMap
            | Self::EmptyList
            | Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure => 0,
            Self::Pending => 1,
            Self::SinkErrorBefore | Self::SinkErrorAfter => 2,
            Self::CancelBeforeTransfer => 3,
            Self::CancelAfterTransfer => 4,
            Self::EarlyDropBeforeTransfer => 5,
            Self::EarlyDropAfterTransfer => 6,
            Self::Repeat => 7,
            Self::Invalid => 255,
        }
    }

    fn is_repeat(self) -> bool {
        self == Self::Repeat
    }

    fn is_sink_error_before(self) -> bool {
        self == Self::SinkErrorBefore
    }

    fn is_sink_error_after(self) -> bool {
        self == Self::SinkErrorAfter
    }

    fn should_hold_call(self) -> bool {
        matches!(
            self,
            Self::CancelBeforeTransfer
                | Self::CancelAfterTransfer
                | Self::EarlyDropBeforeTransfer
                | Self::EarlyDropAfterTransfer
        )
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        match self {
            Self::Ready | Self::EmptyMap | Self::EmptyList | Self::Pending | Self::Repeat => Ok(()),
            Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure
            | Self::Invalid => Err(ErrorCode::InvalidMode),
            Self::SinkErrorBefore
            | Self::SinkErrorAfter
            | Self::CancelBeforeTransfer
            | Self::CancelAfterTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::EarlyDropAfterTransfer => Err(ErrorCode::Pipe),
        }
    }

    fn expected_invocations(self) -> u32 {
        match self {
            Self::Invalid => 0,
            Self::Repeat => 4,
            _ => 1,
        }
    }

    fn expected_sink_calls(self) -> u32 {
        match self {
            Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure
            | Self::Invalid => 0,
            _ => self.expected_invocations(),
        }
    }

    fn expected_poll_calls(self) -> u32 {
        match self {
            Self::Invalid
            | Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure => 0,
            Self::CancelBeforeTransfer | Self::EarlyDropBeforeTransfer => 0,
            Self::Pending => 2,
            Self::Repeat => 4,
            _ => 1,
        }
    }

    fn expected_future_completions(self) -> u32 {
        match self {
            Self::Invalid
            | Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure => 0,
            Self::CancelBeforeTransfer
            | Self::CancelAfterTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::EarlyDropAfterTransfer => 0,
            Self::Repeat => 4,
            _ => 1,
        }
    }

    fn expected_pending_future_drops(self) -> u32 {
        match self {
            Self::CancelBeforeTransfer
            | Self::CancelAfterTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::EarlyDropAfterTransfer => self.expected_invocations(),
            _ => 0,
        }
    }

    fn expected_allocations_per_invocation(self) -> u32 {
        match self {
            Self::EmptyMap | Self::Invalid => 0,
            Self::EmptyList => 1,
            Self::NestedListOverCapacity => 2,
            Self::MapOverCapacity => 5,
            Self::AllocatorFailure => 2,
            _ => 3,
        }
    }

    fn expected_received(self) -> Vec<ReceivedEntry> {
        let pairs = expected_pairs(self);
        match self {
            Self::SinkErrorBefore
            | Self::CancelBeforeTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::NestedListOverCapacity
            | Self::MapOverCapacity
            | Self::AllocatorFailure
            | Self::Invalid => Vec::new(),
            Self::EmptyMap => vec![(pairs, 112)],
            Self::EmptyList => vec![(pairs, 113)],
            Self::Ready => vec![(pairs, 111)],
            Self::Pending => vec![(pairs, 222)],
            Self::SinkErrorAfter => vec![(pairs, 333)],
            Self::CancelAfterTransfer => vec![(pairs, 555)],
            Self::EarlyDropAfterTransfer => vec![(pairs, 777)],
            Self::Repeat => (0..4).map(|_| (pairs.clone(), 888)).collect(),
        }
    }

    fn expected_pending_polls(self) -> u32 {
        u32::from(self == Self::Pending)
    }

    fn expected_stream_drops(self) -> u32 {
        self.expected_sink_calls()
    }
}

fn expected_pairs(case: Case) -> PairList {
    match case {
        Case::EmptyMap | Case::Invalid => Vec::new(),
        Case::EmptyList => vec![(2, 20, Vec::new())],
        Case::NestedListOverCapacity => vec![(1, 10, vec![100, 101, 102, 103])],
        Case::AllocatorFailure => vec![(2, 20, vec![200])],
        Case::MapOverCapacity => vec![
            (1, 10, vec![101]),
            (2, 20, vec![201]),
            (3, 30, vec![301]),
            (4, 40, vec![401]),
        ],
        _ => vec![(1, 10, vec![100, 101]), (2, 20, vec![200])],
    }
}

fn make_pairs(case: Case) -> HashMap<u32, (u32, Vec<u32>)> {
    expected_pairs(case)
        .into_iter()
        .map(|(key, value, list)| (key, (value, list)))
        .collect()
}

#[derive(Default)]
struct Stats {
    source_calls: u32,
    created: u32,
    resource_drops: u32,
    received: Vec<ReceivedEntry>,
    received_variants: Vec<ObservedVariant>,
    sink_calls: u32,
    pending_polls: u32,
    poll_calls: u32,
    stream_drops: u32,
    future_drops: u32,
    future_polls: u32,
    future_completions: u32,
    pending_future_drops: u32,
    cancel_calls: u32,
    list_read_releases: u32,
}

struct State {
    table: ResourceTable,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum TestAllocatorEvent {
    SourceReturned,
}

#[derive(Clone, Copy, Debug)]
struct TrackedMemory {
    initial_size: usize,
    byte_size: usize,
    byte_capacity: usize,
    pointer: usize,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct TestMemoryLifecycle {
    pointer: usize,
    byte_size: usize,
    byte_capacity: usize,
}

#[derive(Clone)]
struct TestMemoryCreator {
    memories: Arc<Mutex<Vec<TrackedMemory>>>,
}

struct TestLinearMemory {
    memories: Arc<Mutex<Vec<TrackedMemory>>>,
    memory_index: usize,
    byte_size: usize,
    byte_capacity: usize,
    maximum: Option<usize>,
    pointer: usize,
    layout: Layout,
}

#[derive(Debug)]
struct TestAllocatorMemoryTrace {
    allocation_count: u32,
    release_count: u32,
    release_order: u32,
    pointers: [u32; 3],
    source_return_count: u32,
}

impl Default for TestMemoryCreator {
    fn default() -> Self {
        Self {
            memories: Arc::new(Mutex::new(Vec::new())),
        }
    }
}

impl TestMemoryCreator {
    fn read_allocator_trace(&self) -> Result<TestAllocatorMemoryTrace> {
        let memories = self
            .memories
            .lock()
            .map_err(|_| anyhow::anyhow!("test memory trace mutex poisoned"))?;
        let matching_memories = memories
            .iter()
            .filter(|memory| memory.initial_size == TEST_ALLOCATOR_MEMORY_BYTES)
            .copied()
            .collect::<Vec<_>>();
        if matching_memories.len() != 1 {
            bail!(
                "expected one three-page test memory, found {} memories={memories:?}",
                matching_memories.len()
            );
        }
        let memory = matching_memories[0];
        if memory.pointer == 0
            || memory.byte_size < TEST_TRACE_BYTES
            || memory.byte_capacity < memory.byte_size
            || memory.byte_size > isize::MAX as usize
            || memory.pointer % TEST_MEMORY_PAGE_BYTES != 0
        {
            bail!("test memory trace area is unavailable: {memory:?}");
        }

        let trace_start = memory.byte_size - TEST_TRACE_BYTES;
        // SAFETY: the Store owns this memory and the invocation has returned. Holding the memory
        // record lock prevents growth or drop while the trace bytes are read. No guest task can
        // mutate the memory after the invocation returns.
        let bytes =
            unsafe { std::slice::from_raw_parts(memory.pointer as *const u8, memory.byte_size) };
        let allocation_count = read_memory_word(bytes, trace_start)?;
        let release_count = read_memory_word(bytes, trace_start + size_of::<u32>())?;
        let release_order = read_memory_word(bytes, trace_start + 2 * size_of::<u32>())?;
        let pointers = [
            read_memory_word(bytes, trace_start + 3 * size_of::<u32>())?,
            read_memory_word(bytes, trace_start + 4 * size_of::<u32>())?,
            read_memory_word(bytes, trace_start + 5 * size_of::<u32>())?,
        ];
        let source_return_count = read_memory_word(bytes, trace_start + 6 * size_of::<u32>())?;
        let trace_magic = read_memory_word(bytes, trace_start + 7 * size_of::<u32>())?;
        if trace_magic != TEST_TRACE_MAGIC {
            bail!(
                "test allocator memory trace marker mismatch expected=0x{TEST_TRACE_MAGIC:x} actual=0x{trace_magic:x} memory={memory:?}"
            );
        }
        if allocation_count > 3 || release_count > 3 {
            bail!(
                "test allocator memory trace count is out of range allocations={allocation_count} releases={release_count}"
            );
        }
        drop(memories);

        Ok(TestAllocatorMemoryTrace {
            allocation_count,
            release_count,
            release_order,
            pointers,
            source_return_count,
        })
    }

    fn read_memory_lifecycle(&self) -> Result<TestMemoryLifecycle> {
        let memories = self
            .memories
            .lock()
            .map_err(|_| anyhow::anyhow!("test memory lifecycle mutex poisoned"))?;
        let matching_memories = memories
            .iter()
            .filter(|memory| memory.initial_size == TEST_ALLOCATOR_MEMORY_BYTES)
            .copied()
            .collect::<Vec<_>>();
        if matching_memories.len() != 1 {
            bail!(
                "expected one three-page test memory lifecycle record, found {} memories={memories:?}",
                matching_memories.len()
            );
        }
        let memory = matching_memories[0];
        Ok(TestMemoryLifecycle {
            pointer: memory.pointer,
            byte_size: memory.byte_size,
            byte_capacity: memory.byte_capacity,
        })
    }

    fn record_memory(&self, memory: TrackedMemory) -> std::result::Result<usize, String> {
        let mut memories = self
            .memories
            .lock()
            .map_err(|_| "test memory trace mutex poisoned".to_owned())?;
        let index = memories.len();
        memories.push(memory);
        Ok(index)
    }
}

fn read_memory_word(bytes: &[u8], offset: usize) -> Result<u32> {
    let end = offset
        .checked_add(size_of::<u32>())
        .context("test memory trace offset overflowed")?;
    let word = bytes
        .get(offset..end)
        .context("test memory trace word is outside the accessible memory")?;
    let word: [u8; 4] = word
        .try_into()
        .map_err(|_| anyhow::anyhow!("test memory trace word has an invalid size"))?;
    Ok(u32::from_le_bytes(word))
}

fn allocate_test_memory(byte_size: usize) -> std::result::Result<(usize, Layout), String> {
    if byte_size % TEST_MEMORY_PAGE_BYTES != 0 {
        return Err(format!(
            "test linear memory size is not page-aligned: {byte_size}"
        ));
    }
    let allocation_size = byte_size.max(TEST_MEMORY_PAGE_BYTES);
    let layout = Layout::from_size_align(allocation_size, TEST_MEMORY_PAGE_BYTES)
        .map_err(|error| format!("invalid test memory layout: {error}"))?;
    let pointer = unsafe { alloc_zeroed(layout) };
    if pointer.is_null() {
        return Err(format!(
            "unable to allocate {allocation_size} bytes for test memory"
        ));
    }
    Ok((pointer as usize, layout))
}

// SAFETY: this creator accepts only unshared wasm32 memories with 64-KiB pages. Allocations are
// zeroed, page-aligned, and paired with an Engine that requests no guard region, so Wasmtime
// retains explicit bounds checks. Growth zero-fills new bytes and may relocate because the Engine
// enables memory movement.
unsafe impl MemoryCreator for TestMemoryCreator {
    fn new_memory(
        &self,
        ty: MemoryType,
        minimum: usize,
        maximum: Option<usize>,
        reserved_size_in_bytes: Option<usize>,
        guard_size_in_bytes: usize,
    ) -> std::result::Result<Box<dyn LinearMemory>, String> {
        if ty.is_shared() || ty.is_64() || ty.page_size() != TEST_MEMORY_PAGE_BYTES as u64 {
            return Err(
                "test memory creator only supports unshared wasm32 memories with 64-KiB pages"
                    .to_owned(),
            );
        }
        if guard_size_in_bytes != 0 {
            return Err(format!(
                "test memory creator requires a zero guard region, got {guard_size_in_bytes}"
            ));
        }
        if minimum % TEST_MEMORY_PAGE_BYTES != 0 {
            return Err(format!(
                "test linear memory minimum is not page-aligned: {minimum}"
            ));
        }
        if maximum.is_some_and(|maximum| minimum > maximum) {
            return Err("test memory minimum exceeds its maximum".to_owned());
        }
        if reserved_size_in_bytes.is_some() && maximum.is_none() {
            return Err("test memory reservation requires a finite maximum".to_owned());
        }
        let byte_capacity = reserved_size_in_bytes.unwrap_or(minimum).max(minimum);
        if maximum.is_some_and(|maximum| byte_capacity > maximum) {
            return Err("test memory reservation exceeds its maximum".to_owned());
        }
        if reserved_size_in_bytes.is_some()
            && maximum.is_some_and(|maximum| byte_capacity < maximum)
        {
            return Err("test memory reservation cannot hold its maximum".to_owned());
        }
        let (pointer, layout) = allocate_test_memory(byte_capacity)?;
        let memory = TrackedMemory {
            initial_size: minimum,
            byte_size: minimum,
            byte_capacity,
            pointer,
        };
        let memory_index = match self.record_memory(memory) {
            Ok(memory_index) => memory_index,
            Err(error) => {
                unsafe {
                    dealloc(pointer as *mut u8, layout);
                }
                return Err(error);
            }
        };
        Ok(Box::new(TestLinearMemory {
            memories: Arc::clone(&self.memories),
            memory_index,
            byte_size: minimum,
            byte_capacity,
            maximum,
            pointer,
            layout,
        }))
    }
}

// SAFETY: the allocation remains valid until this object is dropped. It is zero-initialized,
// page-aligned, and only grows through `grow_to`, which updates its tracked base pointer.
unsafe impl LinearMemory for TestLinearMemory {
    fn byte_size(&self) -> usize {
        self.byte_size
    }

    fn byte_capacity(&self) -> usize {
        self.byte_capacity
    }

    fn grow_to(&mut self, new_size: usize) -> wasmtime::Result<()> {
        if new_size < self.byte_size || self.maximum.is_some_and(|maximum| new_size > maximum) {
            return Err(wasmtime::Error::msg(format!(
                "test memory cannot grow from {} to {new_size} bytes",
                self.byte_size
            )));
        }
        if new_size == self.byte_size {
            return Ok(());
        }
        if new_size % TEST_MEMORY_PAGE_BYTES != 0 {
            return Err(wasmtime::Error::msg(format!(
                "test memory growth is not page-aligned: {new_size}"
            )));
        }

        let mut memories = self
            .memories
            .lock()
            .map_err(|_| wasmtime::Error::msg("test memory trace mutex poisoned"))?;
        let memory = memories
            .get_mut(self.memory_index)
            .ok_or_else(|| wasmtime::Error::msg("test memory record disappeared"))?;
        if new_size > self.byte_capacity {
            let (pointer, layout) = allocate_test_memory(new_size).map_err(wasmtime::Error::msg)?;
            let old_pointer = self.pointer;
            let old_layout = self.layout;
            unsafe {
                copy_nonoverlapping(old_pointer as *const u8, pointer as *mut u8, self.byte_size);
            }
            self.pointer = pointer;
            self.layout = layout;
            self.byte_capacity = new_size;
            self.byte_size = new_size;
            memory.byte_size = self.byte_size;
            memory.byte_capacity = self.byte_capacity;
            memory.pointer = self.pointer;
            unsafe {
                dealloc(old_pointer as *mut u8, old_layout);
            }
        } else {
            unsafe {
                write_bytes(
                    (self.pointer as *mut u8).add(self.byte_size),
                    0,
                    new_size - self.byte_size,
                );
            }
            self.byte_size = new_size;
            memory.byte_size = self.byte_size;
        }
        Ok(())
    }

    fn as_ptr(&self) -> *mut u8 {
        self.pointer as *mut u8
    }
}

impl Drop for TestLinearMemory {
    fn drop(&mut self) {
        if let Ok(mut memories) = self.memories.lock()
            && let Some(memory) = memories.get_mut(self.memory_index)
        {
            memory.byte_size = 0;
            memory.byte_capacity = 0;
            memory.pointer = 0;
        }
        unsafe {
            dealloc(self.pointer as *mut u8, self.layout);
        }
    }
}

#[derive(Default)]
struct ScalarStats {
    source_calls: u32,
    sink_calls: u32,
    received: Vec<u32>,
}

#[derive(Default)]
struct TupleListStats {
    source_calls: u32,
    sink_calls: u32,
    received: Vec<(u64, Vec<u32>)>,
}

struct Sink {
    stats: Arc<Mutex<Stats>>,
    pending_once: bool,
    error_before: bool,
    error_after: bool,
}

impl StreamConsumer<State> for Sink {
    type Item = Entry;

    fn poll_consume(
        mut self: Pin<&mut Self>,
        cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("recursive producer finish stats mutex poisoned")
                .cancel_calls += 1;
            return Poll::Ready(Ok(StreamResult::Cancelled));
        }
        if self.error_before {
            return Poll::Ready(Ok(StreamResult::Dropped));
        }
        if self.pending_once {
            self.pending_once = false;
            self.stats
                .lock()
                .expect("recursive producer pending stats mutex poisoned")
                .pending_polls += 1;
            cx.waker().wake_by_ref();
            return Poll::Pending;
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut entries = Vec::with_capacity(remaining);
        source.read(&mut store, &mut entries).map_err(|error| {
            wasmtime::Error::msg(format!("recursive producer source lift failed: {error:#}"))
        })?;
        for entry in entries {
            let ticket = Resource::<Ticket>::new_own(entry.ticket.rep());
            let seed = store.data().table.get(&ticket)?.seed;
            store.data_mut().table.delete(ticket)?;
            let mut pairs = entry
                .data
                .pairs
                .into_iter()
                .map(|(key, (value, list))| (key, value, list))
                .collect::<PairList>();
            pairs.sort_by_key(|(key, _, _)| *key);

            let mut stats = self
                .stats
                .lock()
                .expect("recursive producer resource stats mutex poisoned");
            stats.resource_drops += 1;
            stats.list_read_releases += 1;
            stats.received.push((pairs, seed));
        }

        let outcome = if self.error_after {
            StreamResult::Dropped
        } else {
            StreamResult::Completed
        };
        Poll::Ready(Ok(outcome))
    }
}

impl Drop for Sink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("recursive producer stream drop stats mutex poisoned")
            .stream_drops += 1;
    }
}

struct ScalarSink {
    stats: Arc<Mutex<ScalarStats>>,
}

impl StreamConsumer<State> for ScalarSink {
    type Item = u32;

    fn poll_consume(
        self: Pin<&mut Self>,
        _cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        if finish {
            return Poll::Ready(Ok(StreamResult::Completed));
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer scalar sink lift failed: {error:#}"
            ))
        })?;
        self.stats
            .lock()
            .expect("recursive producer scalar stats mutex poisoned")
            .received
            .extend(values);
        Poll::Ready(Ok(StreamResult::Completed))
    }
}

struct TupleListSink {
    stats: Arc<Mutex<TupleListStats>>,
}

impl StreamConsumer<State> for TupleListSink {
    type Item = (u64, Vec<u32>);

    fn poll_consume(
        self: Pin<&mut Self>,
        _cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        if finish {
            return Poll::Ready(Ok(StreamResult::Completed));
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer tuple/list sink lift failed: {error:#}"
            ))
        })?;
        self.stats
            .lock()
            .expect("recursive producer tuple/list stats mutex poisoned")
            .received
            .extend(values);
        Poll::Ready(Ok(StreamResult::Completed))
    }
}

struct VariantSink {
    stats: Arc<Mutex<Stats>>,
    case: VariantCase,
}

impl StreamConsumer<State> for VariantSink {
    type Item = ProducerEvent;

    fn poll_consume(
        self: Pin<&mut Self>,
        _cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer variant sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("recursive producer variant cancel stats mutex poisoned")
                .cancel_calls += 1;
            return Poll::Ready(Ok(StreamResult::Cancelled));
        }
        if self.case.is_sink_error_before() {
            return Poll::Ready(Ok(StreamResult::Dropped));
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut events = Vec::with_capacity(remaining);
        source.read(&mut store, &mut events).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer variant sink lift failed: {error:#}"
            ))
        })?;
        let mut received = Vec::with_capacity(events.len());
        for event in events {
            let observed = match event {
                ProducerEvent::Ticket(ticket) => {
                    let seed = store.data().table.get(&ticket)?.seed;
                    store.data_mut().table.delete(ticket)?;
                    ObservedVariant::Ticket(seed)
                }
                ProducerEvent::Idle => ObservedVariant::Idle,
                ProducerEvent::Value(value) => ObservedVariant::Value(value),
            };
            received.push(observed);
        }

        self.stats
            .lock()
            .expect("recursive producer variant receive stats mutex poisoned")
            .received_variants
            .extend(received);
        Poll::Ready(Ok(StreamResult::Completed))
    }
}

impl Drop for VariantSink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("recursive producer variant stream drop mutex poisoned")
            .stream_drops += 1;
    }
}

struct VariantListSink {
    stats: Arc<Mutex<Stats>>,
    case: VariantListCase,
}

impl StreamConsumer<State> for VariantListSink {
    type Item = ProducerVariantListEvent;

    fn poll_consume(
        self: Pin<&mut Self>,
        _cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer variant-list sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            return Poll::Ready(Ok(StreamResult::Cancelled));
        }
        if self.case == VariantListCase::SinkErrorBefore {
            return Poll::Ready(Ok(StreamResult::Dropped));
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut events = Vec::with_capacity(remaining);
        source.read(&mut store, &mut events).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer variant-list sink lift failed: {error:#}"
            ))
        })?;
        let mut received = Vec::with_capacity(events.len());
        for event in events {
            let observed = match event {
                ProducerVariantListEvent::Ticket(ticket) => {
                    let seed = store.data().table.get(&ticket)?.seed;
                    store.data_mut().table.delete(ticket)?;
                    ObservedVariant::Ticket(seed)
                }
                ProducerVariantListEvent::Idle => ObservedVariant::Idle,
                ProducerVariantListEvent::Values(values) => ObservedVariant::Values(values),
                ProducerVariantListEvent::Value(value) => ObservedVariant::Value(value),
            };
            received.push(observed);
        }

        self.stats
            .lock()
            .expect("recursive producer variant-list receive stats mutex poisoned")
            .received_variants
            .extend(received);
        Poll::Ready(Ok(StreamResult::Completed))
    }
}

type HostFutureOutput = wasmtime::Result<(std::result::Result<(), ErrorCode>,)>;

struct ObservedHostFuture<F> {
    inner: Pin<Box<F>>,
    stats: Arc<Mutex<Stats>>,
    completed: bool,
}

impl<F> ObservedHostFuture<F> {
    fn new(inner: Pin<Box<F>>, stats: Arc<Mutex<Stats>>) -> Self {
        Self {
            inner,
            stats,
            completed: false,
        }
    }
}

impl<F> Future for ObservedHostFuture<F>
where
    F: Future<Output = HostFutureOutput> + Send,
{
    type Output = HostFutureOutput;

    fn poll(mut self: Pin<&mut Self>, cx: &mut TaskContext<'_>) -> Poll<Self::Output> {
        let poll = self.inner.as_mut().poll(cx);
        if poll.is_ready() {
            self.completed = true;
        }
        let mut stats = self
            .stats
            .lock()
            .expect("recursive producer host future stats mutex poisoned");
        stats.future_polls += 1;
        if poll.is_ready() {
            stats.future_completions += 1;
        }
        poll
    }
}

impl<F> Drop for ObservedHostFuture<F> {
    fn drop(&mut self) {
        let mut stats = self
            .stats
            .lock()
            .expect("recursive producer host future drop stats mutex poisoned");
        stats.future_drops += 1;
        if !self.completed {
            stats.pending_future_drops += 1;
            stats.cancel_calls += 1;
        }
    }
}

fn map_wasmtime<T>(result: wasmtime::Result<T>) -> Result<T> {
    result.map_err(|error| anyhow::anyhow!("{error:#}"))
}

fn install_types(
    linker: &mut Linker<State>,
    instance_name: &str,
    stats: Arc<Mutex<Stats>>,
) -> wasmtime::Result<()> {
    let mut types = linker.instance(instance_name)?;
    types.resource(
        "ticket",
        ResourceType::host::<Ticket>(),
        move |mut store, rep| {
            store
                .data_mut()
                .table
                .delete(Resource::<Ticket>::new_own(rep))?;
            stats
                .lock()
                .expect("recursive producer guest resource drop mutex poisoned")
                .resource_drops += 1;
            Ok(())
        },
    )?;
    Ok(())
}

fn install_test_allocator_trace(
    linker: &mut Linker<State>,
    events: Arc<Mutex<Vec<TestAllocatorEvent>>>,
) -> wasmtime::Result<()> {
    let mut test_trace = linker.instance(TEST_TRACE_INSTANCE)?;
    test_trace.func_wrap("trace-event", move |_, (event, pointer): (u32, u32)| {
        let event = match event {
            3 if pointer == 0 => TestAllocatorEvent::SourceReturned,
            3 => {
                return Err(wasmtime::Error::msg(
                    "source-return trace event must use a zero pointer",
                ));
            }
            other => {
                return Err(wasmtime::Error::msg(format!(
                    "unknown test allocator trace event {other}"
                )));
            }
        };
        events
            .lock()
            .map_err(|_| wasmtime::Error::msg("test allocator trace mutex poisoned"))?
            .push(event);
        Ok(())
    })?;
    Ok(())
}

fn install_scalar_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<ScalarStats>>,
    case: ScalarCase,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(SCALAR_SOURCE_INSTANCE)?;
    source.func_wrap("make-value", move |_store, (seed,): (u32,)| {
        stats
            .lock()
            .expect("recursive producer scalar stats mutex poisoned")
            .source_calls += 1;
        if seed != case.input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected scalar seed {seed} for case {}",
                case.label()
            )));
        }
        Ok((case.expected(),))
    })?;
    Ok(())
}

fn install_scalar_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<ScalarStats>>,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(SCALAR_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<u32>,)| {
            host_stats
                .lock()
                .expect("recursive producer scalar stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| reader.pipe(&mut store, ScalarSink { stats }))?;
                Ok::<(std::result::Result<(), ErrorCode>,), wasmtime::Error>((Ok(()),))
            };
            Box::pin(future)
        },
    )?;
    Ok(())
}

fn install_tuple_list_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<TupleListStats>>,
    case: TupleListCase,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(TUPLE_LIST_SOURCE_INSTANCE)?;
    let value = case.expected();
    source.func_wrap("make-values", move |_store, (seed,): (u32,)| {
        stats
            .lock()
            .expect("recursive producer tuple/list stats mutex poisoned")
            .source_calls += 1;
        if seed != case.input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected tuple/list seed {seed} for case {}",
                case.label()
            )));
        }
        Ok((value.clone(),))
    })?;
    Ok(())
}

fn install_tuple_list_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<TupleListStats>>,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(TUPLE_LIST_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<(u64, Vec<u32>)>,)| {
            host_stats
                .lock()
                .expect("recursive producer tuple/list stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| reader.pipe(&mut store, TupleListSink { stats }))?;
                Ok::<(std::result::Result<(), ErrorCode>,), wasmtime::Error>((Ok(()),))
            };
            Box::pin(future)
        },
    )?;
    Ok(())
}

fn install_variant_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: VariantCase,
    host_drop_counter: Arc<AtomicUsize>,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(VARIANT_SOURCE_INSTANCE)?;
    source.func_wrap("make-event", move |mut store, (mode,): (u32,)| {
        stats
            .lock()
            .expect("recursive producer variant source stats mutex poisoned")
            .source_calls += 1;
        if mode != case.input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected variant mode {mode} for case {}",
                case.label()
            )));
        }

        let event = match case {
            VariantCase::Idle => ProducerEvent::Idle,
            VariantCase::Value => ProducerEvent::Value(3735928559),
            _ => {
                let ticket = store.data_mut().table.push(Ticket {
                    seed: 901,
                    host_drop_counter: Some(Arc::clone(&host_drop_counter)),
                })?;
                stats
                    .lock()
                    .expect("recursive producer variant ticket stats mutex poisoned")
                    .created += 1;
                ProducerEvent::Ticket(ticket)
            }
        };
        Ok((event,))
    })?;
    Ok(())
}

fn install_variant_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: VariantCase,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(VARIANT_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<ProducerEvent>,)| {
            host_stats
                .lock()
                .expect("recursive producer variant host sink stats mutex poisoned")
                .sink_calls += 1;
            let stream_stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        VariantSink {
                            stats: stream_stats,
                            case,
                        },
                    )
                })?;
                if case.should_hold_call() {
                    futures::future::pending::<()>().await;
                }
                let result = if case.is_sink_error_before() {
                    Err(ErrorCode::Pipe)
                } else {
                    Ok(())
                };
                Ok::<(std::result::Result<(), ErrorCode>,), wasmtime::Error>((result,))
            };
            Box::pin(ObservedHostFuture::new(Box::pin(future), future_stats))
        },
    )?;
    Ok(())
}

fn install_variant_list_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: VariantListCase,
    host_drop_counter: Arc<AtomicUsize>,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(VARIANT_LIST_SOURCE_INSTANCE)?;
    source.func_wrap("make-event", move |mut store, (mode,): (u32,)| {
        stats
            .lock()
            .expect("recursive producer variant-list source stats mutex poisoned")
            .source_calls += 1;
        if mode != case.input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected variant-list mode {mode} for case {}",
                case.label()
            )));
        }

        let event = match case {
            VariantListCase::Ticket => {
                let ticket = store.data_mut().table.push(Ticket {
                    seed: 901,
                    host_drop_counter: Some(Arc::clone(&host_drop_counter)),
                })?;
                stats
                    .lock()
                    .expect("recursive producer variant-list ticket mutex poisoned")
                    .created += 1;
                ProducerVariantListEvent::Ticket(ticket)
            }
            VariantListCase::Idle => ProducerVariantListEvent::Idle,
            VariantListCase::ValuesEmpty => ProducerVariantListEvent::Values(Vec::new()),
            VariantListCase::ValuesNonempty => ProducerVariantListEvent::Values(vec![10, 20, 30]),
            VariantListCase::Value => ProducerVariantListEvent::Value(3735928559),
            VariantListCase::OverCapacity => ProducerVariantListEvent::Values(vec![40, 50, 60, 70]),
            VariantListCase::SinkErrorBefore => ProducerVariantListEvent::Values(vec![70, 80, 90]),
            VariantListCase::Repeat => ProducerVariantListEvent::Values(vec![7, 8, 9]),
        };
        Ok((event,))
    })?;
    Ok(())
}

fn install_variant_list_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: VariantListCase,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(VARIANT_LIST_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<ProducerVariantListEvent>,)| {
            host_stats
                .lock()
                .expect("recursive producer variant-list host sink stats mutex poisoned")
                .sink_calls += 1;
            let stream_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        VariantListSink {
                            stats: stream_stats,
                            case,
                        },
                    )
                })?;
                let result = if case == VariantListCase::SinkErrorBefore {
                    Err(ErrorCode::Pipe)
                } else {
                    Ok(())
                };
                Ok::<(std::result::Result<(), ErrorCode>,), wasmtime::Error>((result,))
            };
            Box::pin(future)
        },
    )?;
    Ok(())
}

fn install_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: Case,
    host_drop_counter: Option<Arc<AtomicUsize>>,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(SOURCE_INSTANCE)?;
    source.func_wrap("make-entry", move |mut store, (mode,): (u32,)| {
        stats
            .lock()
            .expect("recursive producer source stats mutex poisoned")
            .source_calls += 1;
        if mode != case.input() || mode == 255 {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected mode {mode} for case {}",
                case.label()
            )));
        }

        let ticket = store.data_mut().table.push(Ticket {
            seed: match case {
                Case::Ready => 111,
                Case::EmptyMap => 112,
                Case::EmptyList => 113,
                Case::NestedListOverCapacity => 114,
                Case::MapOverCapacity => 115,
                Case::AllocatorFailure => 116,
                Case::Pending => 222,
                Case::SinkErrorBefore => 332,
                Case::SinkErrorAfter => 333,
                Case::CancelBeforeTransfer => 444,
                Case::CancelAfterTransfer => 555,
                Case::EarlyDropBeforeTransfer => 666,
                Case::EarlyDropAfterTransfer => 777,
                Case::Repeat => 888,
                Case::Invalid => 0,
            },
            host_drop_counter: host_drop_counter.clone(),
        })?;
        stats
            .lock()
            .expect("recursive producer source ticket mutex poisoned")
            .created += 1;
        Ok((Entry {
            data: Details {
                pairs: make_pairs(case),
            },
            ticket,
        },))
    })?;
    Ok(())
}

fn install_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: Case,
    host_gate_receivers: HostGateReceivers,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<Entry>,)| {
            let host_gate = if case.is_repeat() {
                host_gate_receivers
                    .lock()
                    .expect("recursive producer host gate mutex poisoned")
                    .pop_front()
            } else {
                None
            };
            host_stats
                .lock()
                .expect("recursive producer host sink stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        Sink {
                            stats: Arc::clone(&stats),
                            pending_once: case == Case::Pending,
                            error_before: case.is_sink_error_before(),
                            error_after: case.is_sink_error_after(),
                        },
                    )
                })?;
                if let Some(host_gate) = host_gate {
                    host_gate.await.map_err(|_| {
                        wasmtime::Error::msg("recursive producer host gate was dropped")
                    })?;
                } else if case.should_hold_call() {
                    futures::future::pending::<()>().await;
                }
                let result = if case.is_sink_error_before() || case.is_sink_error_after() {
                    Err(ErrorCode::Pipe)
                } else {
                    Ok(())
                };
                Ok::<(std::result::Result<(), ErrorCode>,), wasmtime::Error>((result,))
            };
            Box::pin(ObservedHostFuture::new(Box::pin(future), future_stats))
        },
    )?;
    Ok(())
}

fn release_host_gate(gates: &HostGateSenders, index: usize) -> wasmtime::Result<()> {
    let sender = gates
        .lock()
        .map_err(|_| wasmtime::Error::msg("recursive producer host gate mutex poisoned"))?
        .get_mut(index)
        .and_then(Option::take)
        .ok_or_else(|| wasmtime::Error::msg("recursive producer host gate is missing"))?;
    sender
        .send(())
        .map_err(|_| wasmtime::Error::msg("recursive producer host gate receiver was dropped"))
}

async fn call_overlapped_repeat(
    store: &mut Store<State>,
    produce: &wasmtime::component::TypedFunc<(u32,), (std::result::Result<(), ErrorCode>,)>,
    input: u32,
    host_gate_senders: HostGateSenders,
) -> Result<[(std::result::Result<(), ErrorCode>,); 4]> {
    let results = store
        .run_concurrent(async |accessor| {
            let mut first = Box::pin(produce.call_concurrent(&accessor, (input,)));
            let mut second = Box::pin(produce.call_concurrent(&accessor, (input,)));
            std::future::poll_fn(|context| {
                let first_poll = first.as_mut().poll(context);
                let second_poll = second.as_mut().poll(context);
                if first_poll.is_pending() && second_poll.is_pending() {
                    Poll::Ready(Ok(()))
                } else {
                    Poll::Ready(Err(wasmtime::Error::msg(
                        "recursive producer repeat calls did not both suspend",
                    )))
                }
            })
            .await?;

            release_host_gate(&host_gate_senders, 0)?;
            let first_result = first.await?;

            let mut third = Box::pin(produce.call_concurrent(&accessor, (input,)));
            let mut fourth = Box::pin(produce.call_concurrent(&accessor, (input,)));
            std::future::poll_fn(|context| {
                let third_poll = third.as_mut().poll(context);
                let fourth_poll = fourth.as_mut().poll(context);
                if third_poll.is_pending() && fourth_poll.is_pending() {
                    Poll::Ready(Ok(()))
                } else {
                    Poll::Ready(Err(wasmtime::Error::msg(
                        "recursive producer repeat calls did not both suspend",
                    )))
                }
            })
            .await?;

            release_host_gate(&host_gate_senders, 1)?;
            let second_result = second.await?;
            release_host_gate(&host_gate_senders, 2)?;
            let third_result = third.await?;
            release_host_gate(&host_gate_senders, 3)?;
            let fourth_result = fourth.await?;
            Ok([first_result, second_result, third_result, fourth_result])
        })
        .await;
    Ok(map_wasmtime(map_wasmtime(results)?)?)
}

async fn call_produce(
    store: &mut Store<State>,
    produce: &wasmtime::component::TypedFunc<(u32,), (std::result::Result<(), ErrorCode>,)>,
    input: u32,
) -> Result<(std::result::Result<(), ErrorCode>,)> {
    Ok(map_wasmtime(map_wasmtime(
        store
            .run_concurrent(async |accessor| produce.call_concurrent(&accessor, (input,)).await)
            .await,
    )?)?)
}

fn component_engine(memory_creator: Option<Arc<dyn MemoryCreator>>) -> Result<Engine> {
    let mut config = Config::new();
    config.wasm_component_model(true);
    config.wasm_component_model_map(true);
    config.wasm_component_model_async(true);
    config.wasm_component_model_more_async_builtins(true);
    config.concurrency_support(true);
    if let Some(memory_creator) = memory_creator {
        config.memory_reservation(0);
        config.memory_reservation_for_growth(0);
        config.memory_guard_size(0);
        config.memory_may_move(true);
        config.with_host_memory(memory_creator);
    }
    map_wasmtime(Engine::new(&config))
}

async fn run_scalar(component_path: &Path, case: ScalarCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(ScalarStats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_scalar_source(&mut linker, Arc::clone(&stats), case))?;
    map_wasmtime(install_scalar_sink(&mut linker, Arc::clone(&stats)))?;
    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let result = call_produce(&mut store, &produce, case.input()).await?;

    let snapshot = stats
        .lock()
        .expect("recursive producer scalar final stats mutex poisoned");
    let expected = [case.expected()];
    let value_match = snapshot.received.as_slice() == expected.as_slice();
    let table_empty = store.data().table.is_empty();
    if result.0 != Ok(())
        || snapshot.source_calls != 1
        || snapshot.sink_calls != 1
        || !value_match
        || !table_empty
    {
        bail!(
            "recursive producer scalar mismatch case={} result={:?} received={:?} expected={:?} source-calls={} sink-calls={} table-empty={}",
            case.label(),
            result.0,
            snapshot.received,
            expected,
            snapshot.source_calls,
            snapshot.sink_calls,
            table_empty,
        );
    }

    println!(
        "case={} received={:?} received-items={} value-match=true source-calls={} sink-calls={} result={:?} table-empty=true",
        case.label(),
        snapshot.received,
        snapshot.received.len(),
        snapshot.source_calls,
        snapshot.sink_calls,
        result.0,
    );
    Ok(())
}

async fn run_tuple_list(component_path: &Path, case: TupleListCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(TupleListStats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_tuple_list_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_tuple_list_sink(&mut linker, Arc::clone(&stats)))?;
    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let result = call_produce(&mut store, &produce, case.input()).await?;

    let snapshot = stats
        .lock()
        .expect("recursive producer tuple/list final stats mutex poisoned");
    let expected = [case.expected()];
    let value_match = snapshot.received.as_slice() == expected.as_slice();
    let table_empty = store.data().table.is_empty();
    if result.0 != Ok(())
        || snapshot.source_calls != 1
        || snapshot.sink_calls != 1
        || !value_match
        || !table_empty
    {
        bail!(
            "recursive producer tuple/list mismatch case={} result={:?} received={:?} expected={:?} source-calls={} sink-calls={} table-empty={}",
            case.label(),
            result.0,
            snapshot.received,
            expected,
            snapshot.source_calls,
            snapshot.sink_calls,
            table_empty,
        );
    }

    println!(
        "case={} received={:?} received-items={} value-match=true source-calls={} sink-calls={} result={:?} table-empty=true",
        case.label(),
        snapshot.received,
        snapshot.received.len(),
        snapshot.source_calls,
        snapshot.sink_calls,
        result.0,
    );
    Ok(())
}

async fn run_variant(component_path: &Path, case: VariantCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let host_drop_counter = Arc::new(AtomicUsize::new(0));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        VARIANT_TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_variant_source(
        &mut linker,
        Arc::clone(&stats),
        case,
        Arc::clone(&host_drop_counter),
    ))?;
    map_wasmtime(install_variant_sink(&mut linker, Arc::clone(&stats), case))?;

    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;

    let expected_invocations = case.expected_invocations();
    let mut results = Vec::with_capacity(expected_invocations as usize);
    for _ in 0..expected_invocations {
        results.push(call_produce(&mut store, &produce, case.input()).await?);
        if !store.data().table.is_empty() {
            bail!(
                "variant ResourceTable remained non-empty after {}",
                case.label()
            );
        }
    }

    let result = *results
        .last()
        .context("recursive producer variant results are empty")?;
    let expected_received = case.expected_received();
    let expected_created = if case.is_ticket() {
        expected_invocations
    } else {
        0
    };
    let expected_sink_calls = expected_invocations;
    let expected_pending_drops = if case.should_hold_call() {
        expected_invocations
    } else {
        0
    };
    let expected_host_drops = expected_created;
    let snapshot = stats
        .lock()
        .expect("recursive producer variant final stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    let host_rust_drops_before_store = host_drop_counter.load(Ordering::Relaxed);
    if result.0 != case.expected_result()
        || snapshot.source_calls != expected_invocations
        || snapshot.created != expected_created
        || snapshot.resource_drops != case.expected_resource_drops()
        || snapshot.received_variants != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.pending_future_drops != expected_pending_drops
        || host_rust_drops_before_store != expected_host_drops as usize
        || !table_empty
    {
        bail!(
            "recursive producer variant mismatch case={} result={:?} expected={:?} received={:?} expected-received={:?} source-calls={} resource-created={} guest-wit-destructor-calls={} sink-calls={} pending-future-drops={} host-rust-drops={} table-empty={}",
            case.label(),
            result.0,
            case.expected_result(),
            snapshot.received_variants,
            expected_received,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.pending_future_drops,
            host_rust_drops_before_store,
            table_empty,
        );
    }
    let received = snapshot.received_variants.clone();
    let source_calls = snapshot.source_calls;
    let resource_created = snapshot.created;
    let guest_drops = snapshot.resource_drops;
    let sink_calls = snapshot.sink_calls;
    let pending_future_drops = snapshot.pending_future_drops;
    drop(snapshot);
    drop(store);

    let host_rust_drops_after_store = host_drop_counter.load(Ordering::Relaxed);
    if host_rust_drops_after_store != expected_host_drops as usize {
        bail!(
            "recursive producer variant Store disposal mismatch case={} host-rust-drops={host_rust_drops_after_store} expected={expected_host_drops}",
            case.label(),
        );
    }

    println!(
        "case={} received={received:?} result={:?} source-calls={source_calls} resource-created={resource_created} guest-wit-destructor-calls={guest_drops} sink-calls={sink_calls} pending-future-drops={pending_future_drops} host-rust-drops={host_rust_drops_after_store} table-empty=true",
        case.label(),
        result.0,
    );
    Ok(())
}

async fn run_variant_list(component_path: &Path, case: VariantListCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let host_drop_counter = Arc::new(AtomicUsize::new(0));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        VARIANT_LIST_TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_variant_list_source(
        &mut linker,
        Arc::clone(&stats),
        case,
        Arc::clone(&host_drop_counter),
    ))?;
    map_wasmtime(install_variant_list_sink(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;

    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let allocation_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "allocation-count"))?;
    let release_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "release-count"))?;

    let expected_invocations = case.expected_invocations();
    let mut results = Vec::with_capacity(expected_invocations as usize);
    for _ in 0..expected_invocations {
        results.push(call_produce(&mut store, &produce, case.input()).await?);
        if !store.data().table.is_empty() {
            bail!(
                "variant-list ResourceTable remained non-empty after {}",
                case.label()
            );
        }
    }
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;

    let result = *results
        .last()
        .context("recursive producer variant-list results are empty")?;
    let expected_received = case.expected_received();
    let expected_created = case.expected_created();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_allocations = case.expected_allocations();
    let expected_releases = case.expected_releases();
    let expected_host_drops = case.expected_host_drops();
    let snapshot = stats
        .lock()
        .expect("recursive producer variant-list final stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    let host_rust_drops_before_store = host_drop_counter.load(Ordering::Relaxed);
    if results
        .iter()
        .any(|result| result.0 != case.expected_result())
        || snapshot.source_calls != expected_invocations
        || snapshot.created != expected_created
        || snapshot.resource_drops != 0
        || snapshot.received_variants != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || allocations != expected_allocations
        || releases != expected_releases
        || host_rust_drops_before_store != expected_host_drops as usize
        || !table_empty
    {
        bail!(
            "recursive producer variant-list mismatch case={} result={:?} expected={:?} received={:?} expected-received={:?} source-calls={} expected-source-calls={} resource-created={} expected-resource-created={} guest-wit-destructor-calls={} sink-calls={} expected-sink-calls={} allocations={} expected-allocations={} releases={} expected-releases={} host-rust-drops={} expected-host-rust-drops={} table-empty={}",
            case.label(),
            result.0,
            case.expected_result(),
            snapshot.received_variants,
            expected_received,
            snapshot.source_calls,
            expected_invocations,
            snapshot.created,
            expected_created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            expected_sink_calls,
            allocations,
            expected_allocations,
            releases,
            expected_releases,
            host_rust_drops_before_store,
            expected_host_drops,
            table_empty,
        );
    }
    let received = snapshot.received_variants.clone();
    let source_calls = snapshot.source_calls;
    let resource_created = snapshot.created;
    let guest_drops = snapshot.resource_drops;
    let sink_calls = snapshot.sink_calls;
    drop(snapshot);
    drop(store);

    let host_rust_drops_after_store = host_drop_counter.load(Ordering::Relaxed);
    if host_rust_drops_after_store != expected_host_drops as usize {
        bail!(
            "recursive producer variant-list Store disposal mismatch case={} host-rust-drops={host_rust_drops_after_store} expected={expected_host_drops}",
            case.label(),
        );
    }

    println!(
        "case={} received={received:?} result={:?} source-calls={source_calls} resource-created={resource_created} guest-wit-destructor-calls={guest_drops} sink-calls={sink_calls} allocations={allocations} releases={releases} host-rust-drops={host_rust_drops_after_store} table-empty=true",
        case.label(),
        result.0,
    );
    Ok(())
}

async fn run_variant_unknown_tag(component_path: &Path) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let host_drop_counter = Arc::new(AtomicUsize::new(0));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        VARIANT_TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_variant_source(
        &mut linker,
        Arc::clone(&stats),
        VariantCase::Ticket,
        Arc::clone(&host_drop_counter),
    ))?;
    map_wasmtime(install_variant_sink(
        &mut linker,
        Arc::clone(&stats),
        VariantCase::Ticket,
    ))?;

    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let (result,) = call_produce(&mut store, &produce, VariantCase::Ticket.input()).await?;

    let snapshot = stats
        .lock()
        .expect("recursive producer variant unknown-tag stats mutex poisoned");
    let table_empty_before_store_drop = store.data().table.is_empty();
    let host_rust_drops_before_store_drop = host_drop_counter.load(Ordering::Relaxed);
    if result != Err(ErrorCode::InvalidMode)
        || snapshot.source_calls != 1
        || snapshot.created != 1
        || snapshot.resource_drops != 0
        || snapshot.sink_calls != 0
        || !snapshot.received_variants.is_empty()
        || table_empty_before_store_drop
        || host_rust_drops_before_store_drop != 0
    {
        bail!(
            "recursive producer variant unknown-tag mismatch result={result:?} source-calls={} resource-created={} guest-wit-destructor-calls={} sink-calls={} received={:?} table-empty-before-store-drop={} host-rust-drops-before-store-drop={}",
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.received_variants,
            table_empty_before_store_drop,
            host_rust_drops_before_store_drop,
        );
    }

    let source_calls = snapshot.source_calls;
    let resource_created = snapshot.created;
    let guest_drops = snapshot.resource_drops;
    let sink_calls = snapshot.sink_calls;
    drop(snapshot);
    drop(store);

    let host_rust_drops_after_store_drop = host_drop_counter.load(Ordering::Relaxed);
    if host_rust_drops_after_store_drop != 1 {
        bail!(
            "recursive producer variant unknown-tag Store disposal mismatch host-rust-drops={host_rust_drops_after_store_drop} expected=1"
        );
    }

    println!(
        "case=variant-unknown-tag result={result:?} source-calls={source_calls} resource-created={resource_created} guest-wit-destructor-calls={guest_drops} sink-calls={sink_calls} table-empty-before-store-drop={table_empty_before_store_drop} host-rust-drops-before-store-drop={host_rust_drops_before_store_drop} host-rust-drops-after-store-drop={host_rust_drops_after_store_drop}"
    );
    Ok(())
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum AllocatorFailureSurface {
    PayloadSpanValidation,
    HostResultCanonicalLowering,
    HostResultAllocationFailure,
}

impl AllocatorFailureSurface {
    fn case(self) -> Case {
        match self {
            Self::PayloadSpanValidation => Case::AllocatorFailure,
            Self::HostResultCanonicalLowering | Self::HostResultAllocationFailure => Case::Ready,
        }
    }

    fn runner_label(self) -> &'static str {
        match self {
            Self::PayloadSpanValidation => "allocator-failure",
            Self::HostResultCanonicalLowering => "host-lowering-failure",
            Self::HostResultAllocationFailure => "host-result-allocation-failure",
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::PayloadSpanValidation => "payload-span-validation",
            Self::HostResultCanonicalLowering => "host-result-canonical-lowering",
            Self::HostResultAllocationFailure => "host-result-allocation-failure",
        }
    }

    fn expected_source_return_count(self) -> u32 {
        match self {
            Self::PayloadSpanValidation => 1,
            Self::HostResultCanonicalLowering | Self::HostResultAllocationFailure => 0,
        }
    }
}

async fn run_allocator_failure(
    component_path: &Path,
    surface: AllocatorFailureSurface,
) -> Result<()> {
    let uses_host_result_memory = matches!(
        surface,
        AllocatorFailureSurface::HostResultCanonicalLowering
            | AllocatorFailureSurface::HostResultAllocationFailure
    );
    let test_memory_creator = uses_host_result_memory.then(TestMemoryCreator::default);
    let memory_creator = test_memory_creator
        .as_ref()
        .map(|creator| Arc::new(creator.clone()) as Arc<dyn MemoryCreator>);
    let engine = component_engine(memory_creator)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let host_drop_counter = matches!(
        surface,
        AllocatorFailureSurface::HostResultCanonicalLowering
            | AllocatorFailureSurface::HostResultAllocationFailure
    )
    .then(|| Arc::new(AtomicUsize::new(0)));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_source(
        &mut linker,
        Arc::clone(&stats),
        surface.case(),
        host_drop_counter.clone(),
    ))?;
    map_wasmtime(install_sink(
        &mut linker,
        Arc::clone(&stats),
        surface.case(),
        Arc::new(Mutex::new(VecDeque::new())),
    ))?;
    let trace_events = Arc::new(Mutex::new(Vec::new()));
    if uses_host_result_memory {
        map_wasmtime(install_test_allocator_trace(
            &mut linker,
            Arc::clone(&trace_events),
        ))?;
    }
    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let allocation_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "allocation-count"))?;
    let release_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "release-count"))?;
    let frame_allocator_safe =
        map_wasmtime(instance.get_typed_func::<(), (bool,)>(&mut store, "frame-allocator-safe"))?;
    let test_realloc_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-realloc-count"))?;
    let test_release_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-release-count"))?;
    let test_release_order =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-release-order"))?;
    let source_return_count = map_wasmtime(
        instance.get_typed_func::<(), (u32,)>(&mut store, "test-source-return-count"),
    )?;

    let (frame_allocator_safe,) =
        map_wasmtime(frame_allocator_safe.call_async(&mut store, ()).await)?;
    if !frame_allocator_safe {
        bail!("allocator-failure Component frame allocator reused a live frame");
    }

    let invocation = store
        .run_concurrent(async |accessor| produce.call_concurrent(&accessor, (0,)).await)
        .await;
    let invocation_error = match &invocation {
        Err(error) => Some(format!("{error:#}")),
        Ok(Err(error)) => Some(format!("{error:#}")),
        Ok(Ok(_)) => None,
    };
    let host_error_matches = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => true,
        AllocatorFailureSurface::HostResultCanonicalLowering => invocation_error
            .as_deref()
            .is_some_and(|message| message.contains("beyond end of memory")),
        AllocatorFailureSurface::HostResultAllocationFailure => {
            invocation_error.as_deref().is_some_and(|message| {
                message.contains("cabi-realloc-original") && message.contains("unreachable")
            })
        }
    };
    let (result_label, host_error) = match (surface, invocation) {
        (
            AllocatorFailureSurface::PayloadSpanValidation,
            Ok(Ok((Err(ErrorCode::InvalidMode),))),
        ) => ("Err(InvalidMode)", None),
        (AllocatorFailureSurface::PayloadSpanValidation, Ok(Ok((result,)))) => {
            bail!("expected payload validation to return InvalidMode, got {result:?}")
        }
        (AllocatorFailureSurface::PayloadSpanValidation, Ok(Err(error))) => {
            bail!("payload-span validation trapped before returning cleanup status: {error:#}")
        }
        (AllocatorFailureSurface::HostResultCanonicalLowering, Err(_))
        | (AllocatorFailureSurface::HostResultCanonicalLowering, Ok(Err(_))) => (
            "Err(Wasmtime)",
            host_error_matches.then_some("realloc-return-beyond-end-of-memory"),
        ),
        (AllocatorFailureSurface::HostResultCanonicalLowering, Ok(Ok((result,)))) => {
            bail!("expected host-result canonical lowering to fail, got {result:?}")
        }
        (AllocatorFailureSurface::HostResultAllocationFailure, Err(_))
        | (AllocatorFailureSurface::HostResultAllocationFailure, Ok(Err(_))) => (
            "Err(Wasmtime)",
            host_error_matches.then_some("allocator-memory-growth-failed"),
        ),
        (AllocatorFailureSurface::HostResultAllocationFailure, Ok(Ok((result,)))) => {
            bail!("expected host-result allocation to fail inside cabi_realloc, got {result:?}")
        }
        (_, Err(error)) => bail!("{} invocation failed: {error:#}", surface.runner_label()),
    };

    let trace_events = trace_events
        .lock()
        .expect("test allocator trace mutex poisoned")
        .clone();
    let memory_trace = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => None,
        AllocatorFailureSurface::HostResultCanonicalLowering
        | AllocatorFailureSurface::HostResultAllocationFailure => Some(
            test_memory_creator
                .as_ref()
                .context("host-result failure has no test memory creator")?
                .read_allocator_trace()?,
        ),
    };
    let (
        producer_counts,
        allocator_requests,
        allocator_releases,
        release_order,
        source_return_count,
        failure_pointer,
        valid_failure_boundary,
        source_trace_matches_marker,
        valid_prior_spans_allocated,
        valid_prior_spans_released,
        seeded_block_reused,
    ) = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => {
            let (producer_allocations,) =
                map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
            let (producer_releases,) =
                map_wasmtime(release_count.call_async(&mut store, ()).await)?;
            let (allocator_requests,) =
                map_wasmtime(test_realloc_count.call_async(&mut store, ()).await)?;
            let (allocator_releases,) =
                map_wasmtime(test_release_count.call_async(&mut store, ()).await)?;
            let (release_order,) =
                map_wasmtime(test_release_order.call_async(&mut store, ()).await)?;
            let (source_return_count,) =
                map_wasmtime(source_return_count.call_async(&mut store, ()).await)?;
            let valid_prior_spans_released = allocator_requests == 3
                && allocator_releases == 2
                && release_order == 0x21
                && producer_allocations == 2
                && producer_releases == 2;
            let valid_prior_spans_allocated = allocator_requests == 3 && producer_allocations == 2;
            (
                Some((producer_allocations, producer_releases)),
                allocator_requests,
                allocator_releases,
                release_order,
                source_return_count,
                None,
                true,
                true,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
                false,
            )
        }
        AllocatorFailureSurface::HostResultCanonicalLowering => {
            let trace = memory_trace
                .as_ref()
                .context("host-result failure did not produce an allocator memory trace")?;
            let [first, second, oob_pointer] = trace.pointers;
            let expected_oob_pointer = u32::try_from(TEST_ALLOCATOR_MEMORY_BYTES + 4)
                .context("test allocator OOB pointer exceeds the Wasm32 address space")?;
            let host_source_return_count = u32::try_from(
                trace_events
                    .iter()
                    .filter(|event| **event == TestAllocatorEvent::SourceReturned)
                    .count(),
            )
            .context("test allocator source-return event count exceeds u32")?;
            let source_return_count = trace.source_return_count;
            let source_trace_matches_marker = trace_events
                .iter()
                .all(|event| *event == TestAllocatorEvent::SourceReturned)
                && host_source_return_count == source_return_count;
            let valid_failure_boundary =
                trace.allocation_count == 3 && oob_pointer == expected_oob_pointer;
            let valid_prior_spans_allocated =
                trace.allocation_count == 3 && first != 0 && second != 0 && first != second;
            let valid_prior_spans_released = valid_prior_spans_allocated
                && trace.release_count == 2
                && trace.release_order == 0x21;
            (
                None,
                trace.allocation_count,
                trace.release_count,
                trace.release_order,
                source_return_count,
                Some(oob_pointer),
                valid_failure_boundary,
                source_trace_matches_marker,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
                false,
            )
        }
        AllocatorFailureSurface::HostResultAllocationFailure => {
            let trace = memory_trace.as_ref().context(
                "host-result allocation failure did not produce an allocator memory trace",
            )?;
            let [first, second, seeded_block] = trace.pointers;
            let host_source_return_count = u32::try_from(
                trace_events
                    .iter()
                    .filter(|event| **event == TestAllocatorEvent::SourceReturned)
                    .count(),
            )
            .context("test allocator source-return event count exceeds u32")?;
            let source_return_count = trace.source_return_count;
            let source_trace_matches_marker = trace_events
                .iter()
                .all(|event| *event == TestAllocatorEvent::SourceReturned)
                && host_source_return_count == source_return_count;
            let seeded_block_reused = seeded_block != 0 && first == seeded_block;
            let valid_failure_boundary = trace.allocation_count == 3 && seeded_block_reused;
            let valid_prior_spans_allocated =
                valid_failure_boundary && second != 0 && first != second;
            let valid_prior_spans_released = valid_prior_spans_allocated
                && trace.release_count == 2
                && trace.release_order == 0x21;
            (
                None,
                trace.allocation_count,
                trace.release_count,
                trace.release_order,
                source_return_count,
                None,
                valid_failure_boundary,
                source_trace_matches_marker,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
                seeded_block_reused,
            )
        }
    };
    let cleanup_state_matches_observation = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => valid_prior_spans_released,
        AllocatorFailureSurface::HostResultCanonicalLowering => {
            valid_prior_spans_allocated && allocator_releases == 0 && release_order == 0
        }
        AllocatorFailureSurface::HostResultAllocationFailure => valid_prior_spans_released,
    };
    let (source_calls, created, resource_drops, sink_calls) = {
        let snapshot = stats
            .lock()
            .expect("recursive producer allocator-failure stats mutex poisoned");
        (
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
        )
    };
    let table_empty = store.data().table.is_empty();
    let source_return_count_matches = source_return_count == surface.expected_source_return_count();
    let resource_state_matches_observation = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => resource_drops == 1 && table_empty,
        AllocatorFailureSurface::HostResultCanonicalLowering
        | AllocatorFailureSurface::HostResultAllocationFailure => {
            resource_drops == 0 && !table_empty
        }
    };
    let host_rust_drop_count = match host_drop_counter {
        Some(counter) => {
            drop(store);
            Some(counter.load(Ordering::Relaxed))
        }
        None => None,
    };
    let guest_wit_destructor_after_store_drop =
        (surface == AllocatorFailureSurface::HostResultCanonicalLowering).then(|| {
            stats
                .lock()
                .expect("recursive producer post-disposal stats mutex poisoned")
                .resource_drops
        });
    let post_disposal_memory_lifecycle =
        if surface == AllocatorFailureSurface::HostResultCanonicalLowering {
            Some(
                test_memory_creator
                    .as_ref()
                    .context("host-lowering failure has no test memory creator")?
                    .read_memory_lifecycle()?,
            )
        } else {
            None
        };
    let linear_memory_dropped = post_disposal_memory_lifecycle.is_some_and(|memory| {
        memory.pointer == 0 && memory.byte_size == 0 && memory.byte_capacity == 0
    });
    let host_rust_drop_matches = match surface {
        AllocatorFailureSurface::HostResultCanonicalLowering => host_rust_drop_count == Some(1),
        AllocatorFailureSurface::PayloadSpanValidation
        | AllocatorFailureSurface::HostResultAllocationFailure => {
            matches!(host_rust_drop_count, None | Some(1))
        }
    };
    let post_disposal_observation_matches = guest_wit_destructor_after_store_drop
        .is_none_or(|count| count == 0)
        && (post_disposal_memory_lifecycle.is_none() || linear_memory_dropped);
    if source_calls != 1
        || created != 1
        || sink_calls != 0
        || !cleanup_state_matches_observation
        || !valid_failure_boundary
        || !host_error_matches
        || !source_return_count_matches
        || !source_trace_matches_marker
        || !resource_state_matches_observation
        || !host_rust_drop_matches
        || !post_disposal_observation_matches
    {
        bail!(
            "recursive producer allocator-failure mismatch surface={} result={} wasmtime-error={:?} source-calls={} resource-created={} resource-drops={} sink-calls={} source-return-count={} producer-counts={:?} allocator-requests={} allocator-releases={} release-order=0x{:x} failure-pointer={:?} valid-failure-boundary={} valid-prior-spans-allocated={} valid-prior-spans-released={} seeded-block-reused={} cleanup-state-matches-observation={} source-trace-matches-marker={} source-return-count-matches={} resource-state-matches-observation={} host-rust-drops={:?} guest-wit-destructor-after-store-drop={:?} linear-memory-dropped={} post-disposal-memory={:?} trace-events={:?} memory-trace={:?} table-empty={}",
            surface.label(),
            result_label,
            invocation_error,
            source_calls,
            created,
            resource_drops,
            sink_calls,
            source_return_count,
            producer_counts,
            allocator_requests,
            allocator_releases,
            release_order,
            failure_pointer,
            valid_failure_boundary,
            valid_prior_spans_allocated,
            valid_prior_spans_released,
            seeded_block_reused,
            cleanup_state_matches_observation,
            source_trace_matches_marker,
            source_return_count_matches,
            resource_state_matches_observation,
            host_rust_drop_count,
            guest_wit_destructor_after_store_drop,
            linear_memory_dropped,
            post_disposal_memory_lifecycle,
            trace_events,
            memory_trace,
            table_empty,
        );
    }

    let host_error_details = host_error
        .map(|error| format!(" host-error={error}"))
        .unwrap_or_default();
    let producer_count_details = producer_counts
        .map(|(allocations, releases)| {
            format!(" producer-allocations={allocations} producer-releases={releases}")
        })
        .unwrap_or_default();
    let failure_pointer_details = failure_pointer
        .map(|pointer| format!(" oob-pointer={pointer}"))
        .unwrap_or_default();
    let failure_boundary_details = match surface {
        AllocatorFailureSurface::PayloadSpanValidation
        | AllocatorFailureSurface::HostResultCanonicalLowering => {
            format!(" valid-oob-pointer={valid_failure_boundary}")
        }
        AllocatorFailureSurface::HostResultAllocationFailure => format!(
            " allocator-growth-failure={} reused-seeded-block={seeded_block_reused}",
            host_error_matches
        ),
    };
    let host_rust_drop_details = host_rust_drop_count
        .map(|count| format!(" host-rust-drops={count}"))
        .unwrap_or_default();
    let post_disposal_details = guest_wit_destructor_after_store_drop
        .map(|count| {
            format!(
                " guest-wit-destructor-after-store-drop={count} linear-memory-dropped={linear_memory_dropped}"
            )
        })
        .unwrap_or_default();
    println!(
        "case={} failure-surface={} result={}{} source-calls={} resource-created={} resource-drops={} guest-wit-destructor-calls={} sink-calls={}{} source-return-count={} allocator-requests={} allocator-releases={} release-order=0x{:x}{}{} valid-prior-spans-allocated={} valid-prior-spans-released={} table-empty={}{}{}",
        surface.runner_label(),
        surface.label(),
        result_label,
        host_error_details,
        source_calls,
        created,
        resource_drops,
        resource_drops,
        sink_calls,
        producer_count_details,
        source_return_count,
        allocator_requests,
        allocator_releases,
        release_order,
        failure_pointer_details,
        failure_boundary_details,
        valid_prior_spans_allocated,
        valid_prior_spans_released,
        table_empty,
        host_rust_drop_details,
        post_disposal_details,
    );
    Ok(())
}

async fn run(component_path: &Path, case: Case) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut gate_senders = Vec::new();
    let mut gate_receivers = VecDeque::new();
    if case.is_repeat() {
        for _ in 0..case.expected_invocations() {
            let (sender, receiver) = oneshot::channel();
            gate_senders.push(Some(sender));
            gate_receivers.push_back(receiver);
        }
    }
    let gate_senders = Arc::new(Mutex::new(gate_senders));
    let gate_receivers = Arc::new(Mutex::new(gate_receivers));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_source(&mut linker, Arc::clone(&stats), case, None))?;
    map_wasmtime(install_sink(
        &mut linker,
        Arc::clone(&stats),
        case,
        gate_receivers,
    ))?;
    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let produce = map_wasmtime(
        instance
            .get_typed_func::<(u32,), (std::result::Result<(), ErrorCode>,)>(&mut store, "produce"),
    )?;
    let allocation_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "allocation-count"))?;
    let release_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "release-count"))?;
    let frame_allocator_safe =
        map_wasmtime(instance.get_typed_func::<(), (bool,)>(&mut store, "frame-allocator-safe"))?;
    let (frame_allocator_safe,) =
        map_wasmtime(frame_allocator_safe.call_async(&mut store, ()).await)?;
    if !frame_allocator_safe {
        bail!("overlapped producer frame allocation reused a live frame");
    }

    let result = if case.is_repeat() {
        let results =
            call_overlapped_repeat(&mut store, &produce, case.input(), gate_senders).await?;
        if results.iter().any(|result| result.0 != Ok(())) {
            bail!("overlapped repeat invocations returned {results:?}");
        }
        *results
            .last()
            .expect("repeat invocation results are non-empty")
    } else {
        call_produce(&mut store, &produce, case.input()).await?
    };
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;

    let snapshot = stats
        .lock()
        .expect("recursive producer final stats mutex poisoned");
    let expected_result = case.expected_result();
    let expected_invocations = case.expected_invocations();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_received = case.expected_received();
    let expected_resource_drops = expected_invocations;
    let expected_stream_drops = case.expected_stream_drops();
    let expected_pending_future_drops = case.expected_pending_future_drops();
    let expected_allocations = case.expected_allocations_per_invocation() * expected_invocations;
    let table_empty = store.data().table.is_empty();
    if result.0 != expected_result
        || snapshot.source_calls != expected_invocations
        || snapshot.created != expected_invocations
        || snapshot.resource_drops != expected_resource_drops
        || snapshot.received != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != case.expected_poll_calls()
        || snapshot.stream_drops != expected_stream_drops
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_completions != case.expected_future_completions()
        || snapshot.pending_future_drops != expected_pending_future_drops
        || snapshot.pending_polls != case.expected_pending_polls()
        || snapshot.cancel_calls != expected_pending_future_drops
        || snapshot.list_read_releases != expected_received.len() as u32
        || allocations != expected_allocations
        || releases != expected_allocations
        || !table_empty
    {
        bail!(
            "recursive producer ABI mismatch case={} result={:?} expected={:?} received={:?} expected-received={:?} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} expected-stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} expected-allocations={} table-empty={}",
            case.label(),
            result.0,
            expected_result,
            snapshot.received,
            expected_received,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.poll_calls,
            case.expected_poll_calls(),
            snapshot.stream_drops,
            expected_stream_drops,
            snapshot.future_drops,
            snapshot.future_polls,
            snapshot.future_completions,
            snapshot.pending_future_drops,
            snapshot.pending_polls,
            snapshot.cancel_calls,
            snapshot.list_read_releases,
            allocations,
            releases,
            expected_allocations,
            table_empty,
        );
    }

    println!(
        "case={} received={:?} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} table-empty=true result={:?}",
        case.label(),
        snapshot.received,
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        snapshot.sink_calls,
        snapshot.poll_calls,
        snapshot.stream_drops,
        snapshot.future_drops,
        snapshot.future_polls,
        snapshot.future_completions,
        snapshot.pending_future_drops,
        snapshot.pending_polls,
        snapshot.cancel_calls,
        snapshot.list_read_releases,
        allocations,
        releases,
        result.0,
    );
    Ok(())
}

fn main() -> Result<()> {
    let component_path = std::env::args()
        .nth(1)
        .context("usage: recursive_producer_abi <component.wasm> <case>")?;
    if std::env::args().nth(3).is_some() {
        bail!("expected one component path and one case");
    }
    let case_name = std::env::args()
        .nth(2)
        .context("missing recursive producer case")?;
    futures::executor::block_on(async {
        match case_name.as_str() {
            "scalar-zero" => run_scalar(Path::new(&component_path), ScalarCase::Zero).await,
            "scalar-nonzero" => run_scalar(Path::new(&component_path), ScalarCase::Nonzero).await,
            "variant-unknown-tag" => run_variant_unknown_tag(Path::new(&component_path)).await,
            "variant-ticket"
            | "variant-idle"
            | "variant-value"
            | "variant-sink-error-before"
            | "variant-cancel-before-transfer"
            | "variant-cancel-after-transfer"
            | "variant-early-drop-before-transfer"
            | "variant-early-drop-after-transfer"
            | "variant-repeat" => {
                run_variant(Path::new(&component_path), VariantCase::parse(&case_name)?).await
            }
            "variant-list-ticket"
            | "variant-list-idle"
            | "variant-list-values-empty"
            | "variant-list-values-nonempty"
            | "variant-list-value"
            | "variant-list-over-capacity"
            | "variant-list-sink-error-before"
            | "variant-list-repeat" => {
                run_variant_list(
                    Path::new(&component_path),
                    VariantListCase::parse(&case_name)?,
                )
                .await
            }
            "tuple-list-empty" => {
                run_tuple_list(Path::new(&component_path), TupleListCase::Empty).await
            }
            "tuple-list-nonempty" => {
                run_tuple_list(Path::new(&component_path), TupleListCase::Nonempty).await
            }
            "allocator-failure" => {
                run_allocator_failure(
                    Path::new(&component_path),
                    AllocatorFailureSurface::PayloadSpanValidation,
                )
                .await
            }
            "host-lowering-failure" => {
                run_allocator_failure(
                    Path::new(&component_path),
                    AllocatorFailureSurface::HostResultCanonicalLowering,
                )
                .await
            }
            "host-result-allocation-failure" => {
                run_allocator_failure(
                    Path::new(&component_path),
                    AllocatorFailureSurface::HostResultAllocationFailure,
                )
                .await
            }
            _ => run(Path::new(&component_path), Case::parse(&case_name)?).await,
        }
    })
}
