use anyhow::{Context, Result, bail};
use futures::channel::oneshot;
use std::collections::{HashMap, VecDeque};
use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::task::{Context as TaskContext, Poll};
use wasmtime::component::{
    Component, Linker, Resource, ResourceTable, ResourceType, Source, StreamConsumer, StreamReader,
    StreamResult,
};
use wasmtime::{Config, Engine, MemoryCreator, Store, StoreContextMut};
use wit_parser::{Resolve, SizeAlign, Type, TypeDefKind};

#[path = "../test_memory.rs"]
mod test_memory;
use test_memory::{TEST_ALLOCATOR_MEMORY_BYTES, TestMemoryCreator};

const TYPES_INSTANCE: &str = "do:recursive-producer/types@0.1.0";
const SOURCE_INSTANCE: &str = "do:recursive-producer/source@0.1.0";
const SINK_INSTANCE: &str = "do:recursive-producer/sink@0.1.0";
const TEST_TRACE_INSTANCE: &str = "do:recursive-producer/test-trace@0.1.0";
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
const OPTION_SOURCE_INSTANCE: &str = "do:recursive-producer-option-u32/source@0.1.0";
const OPTION_SINK_INSTANCE: &str = "do:recursive-producer-option-u32/sink@0.1.0";
const OPTION_TEXT_SOURCE_INSTANCE: &str = "do:recursive-producer-option-text/source@0.1.0";
const OPTION_TEXT_SINK_INSTANCE: &str = "do:recursive-producer-option-text/sink@0.1.0";
const OPTION_LIST_SOURCE_INSTANCE: &str = "do:recursive-producer-option-list/source@0.1.0";
const OPTION_LIST_SINK_INSTANCE: &str = "do:recursive-producer-option-list/sink@0.1.0";
const OPTION_RESOURCE_TYPES_INSTANCE: &str = "do:recursive-producer-option-resource/types@0.1.0";
const OPTION_RESOURCE_SOURCE_INSTANCE: &str = "do:recursive-producer-option-resource/source@0.1.0";
const OPTION_RESOURCE_SINK_INSTANCE: &str = "do:recursive-producer-option-resource/sink@0.1.0";

type PairList = Vec<(u32, u32, Vec<u32>)>;
type ReceivedEntry = (PairList, u32);
type HostGateSenders = Arc<Mutex<Vec<Option<oneshot::Sender<()>>>>>;
type HostGateReceivers = Arc<Mutex<VecDeque<oneshot::Receiver<()>>>>;

pub struct Ticket {
    seed: u32,
    host_drop_probe: Option<Arc<AtomicUsize>>,
}

impl Drop for Ticket {
    fn drop(&mut self) {
        if let Some(probe) = &self.host_drop_probe {
            probe.fetch_add(1, Ordering::SeqCst);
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

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionCase {
    Ready,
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

impl OptionCase {
    fn parse(value: &str) -> Option<Self> {
        match value {
            "option-ready" => Some(Self::Ready),
            "option-pending" => Some(Self::Pending),
            "option-sink-error-before" => Some(Self::SinkErrorBefore),
            "option-sink-error-after" => Some(Self::SinkErrorAfter),
            "option-cancel-before-transfer" => Some(Self::CancelBeforeTransfer),
            "option-cancel-after-transfer" => Some(Self::CancelAfterTransfer),
            "option-early-drop-before-transfer" => Some(Self::EarlyDropBeforeTransfer),
            "option-early-drop-after-transfer" => Some(Self::EarlyDropAfterTransfer),
            "option-repeat" => Some(Self::Repeat),
            "option-invalid" => Some(Self::Invalid),
            _ => None,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ready => "option-ready",
            Self::Pending => "option-pending",
            Self::SinkErrorBefore => "option-sink-error-before",
            Self::SinkErrorAfter => "option-sink-error-after",
            Self::CancelBeforeTransfer => "option-cancel-before-transfer",
            Self::CancelAfterTransfer => "option-cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "option-early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "option-early-drop-after-transfer",
            Self::Repeat => "option-repeat",
            Self::Invalid => "option-invalid",
        }
    }

    fn lifecycle_case(self) -> Case {
        match self {
            Self::Ready => Case::Ready,
            Self::Pending => Case::Pending,
            Self::SinkErrorBefore => Case::SinkErrorBefore,
            Self::SinkErrorAfter => Case::SinkErrorAfter,
            Self::CancelBeforeTransfer => Case::CancelBeforeTransfer,
            Self::CancelAfterTransfer => Case::CancelAfterTransfer,
            Self::EarlyDropBeforeTransfer => Case::EarlyDropBeforeTransfer,
            Self::EarlyDropAfterTransfer => Case::EarlyDropAfterTransfer,
            Self::Repeat => Case::Repeat,
            Self::Invalid => Case::Invalid,
        }
    }

    fn input(self) -> u32 {
        self.lifecycle_case().input()
    }

    fn is_repeat(self) -> bool {
        self == Self::Repeat
    }

    fn is_sink_error_before(self) -> bool {
        self.lifecycle_case().is_sink_error_before()
    }

    fn is_sink_error_after(self) -> bool {
        self.lifecycle_case().is_sink_error_after()
    }

    fn should_hold_call(self) -> bool {
        self.lifecycle_case().should_hold_call()
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        self.lifecycle_case().expected_result()
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::Ready {
            2
        } else {
            self.lifecycle_case().expected_invocations()
        }
    }

    fn expected_sink_calls(self) -> u32 {
        if self == Self::Ready {
            2
        } else {
            self.lifecycle_case().expected_sink_calls()
        }
    }

    fn expected_poll_calls(self) -> u32 {
        if self == Self::Ready {
            2
        } else {
            self.lifecycle_case().expected_poll_calls()
        }
    }

    fn expected_future_completions(self) -> u32 {
        if self == Self::Ready {
            2
        } else {
            self.lifecycle_case().expected_future_completions()
        }
    }

    fn expected_pending_future_drops(self) -> u32 {
        self.lifecycle_case().expected_pending_future_drops()
    }

    fn expected_pending_polls(self) -> u32 {
        self.lifecycle_case().expected_pending_polls()
    }

    fn expected_received(self) -> Vec<Option<u32>> {
        match self {
            Self::Ready => vec![Some(41), None],
            Self::SinkErrorBefore
            | Self::CancelBeforeTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::Invalid => Vec::new(),
            Self::Repeat => vec![Some(41); self.expected_invocations() as usize],
            _ => vec![Some(41)],
        }
    }
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionResourceCase {
    Ready,
    Pending,
    SinkErrorBefore,
    SinkErrorAfter,
    CancelBeforeTransfer,
    CancelAfterTransfer,
    EarlyDropBeforeTransfer,
    EarlyDropAfterTransfer,
    Repeat,
    Invalid,
    NoneStale,
}

impl OptionResourceCase {
    fn parse(value: &str) -> Option<Self> {
        match value {
            "option-resource-ready" => Some(Self::Ready),
            "option-resource-pending" => Some(Self::Pending),
            "option-resource-sink-error-before" => Some(Self::SinkErrorBefore),
            "option-resource-sink-error-after" => Some(Self::SinkErrorAfter),
            "option-resource-cancel-before-transfer" => Some(Self::CancelBeforeTransfer),
            "option-resource-cancel-after-transfer" => Some(Self::CancelAfterTransfer),
            "option-resource-early-drop-before-transfer" => Some(Self::EarlyDropBeforeTransfer),
            "option-resource-early-drop-after-transfer" => Some(Self::EarlyDropAfterTransfer),
            "option-resource-repeat" => Some(Self::Repeat),
            "option-resource-invalid" => Some(Self::Invalid),
            _ => None,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ready => "option-resource-ready",
            Self::Pending => "option-resource-pending",
            Self::SinkErrorBefore => "option-resource-sink-error-before",
            Self::SinkErrorAfter => "option-resource-sink-error-after",
            Self::CancelBeforeTransfer => "option-resource-cancel-before-transfer",
            Self::CancelAfterTransfer => "option-resource-cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "option-resource-early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "option-resource-early-drop-after-transfer",
            Self::Repeat => "option-resource-repeat",
            Self::Invalid => "option-resource-invalid",
            Self::NoneStale => "option-resource-none-stale",
        }
    }

    fn option_case(self) -> OptionCase {
        match self {
            Self::Ready | Self::NoneStale => OptionCase::Ready,
            Self::Pending => OptionCase::Pending,
            Self::SinkErrorBefore => OptionCase::SinkErrorBefore,
            Self::SinkErrorAfter => OptionCase::SinkErrorAfter,
            Self::CancelBeforeTransfer => OptionCase::CancelBeforeTransfer,
            Self::CancelAfterTransfer => OptionCase::CancelAfterTransfer,
            Self::EarlyDropBeforeTransfer => OptionCase::EarlyDropBeforeTransfer,
            Self::EarlyDropAfterTransfer => OptionCase::EarlyDropAfterTransfer,
            Self::Repeat => OptionCase::Repeat,
            Self::Invalid => OptionCase::Invalid,
        }
    }

    fn input(self) -> u32 {
        self.option_case().input()
    }

    fn is_repeat(self) -> bool {
        self == Self::Repeat
    }

    fn is_sink_error_before(self) -> bool {
        self.option_case().is_sink_error_before()
    }

    fn is_sink_error_after(self) -> bool {
        self.option_case().is_sink_error_after()
    }

    fn should_hold_call(self) -> bool {
        self.option_case().should_hold_call()
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        if self == Self::NoneStale {
            Ok(())
        } else {
            self.option_case().expected_result()
        }
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::NoneStale {
            1
        } else {
            self.option_case().expected_invocations()
        }
    }

    fn expected_sink_calls(self) -> u32 {
        if self == Self::NoneStale {
            1
        } else {
            self.option_case().expected_sink_calls()
        }
    }

    fn expected_poll_calls(self) -> u32 {
        if self == Self::NoneStale {
            1
        } else {
            self.option_case().expected_poll_calls()
        }
    }

    fn expected_future_completions(self) -> u32 {
        if self == Self::NoneStale {
            1
        } else {
            self.option_case().expected_future_completions()
        }
    }

    fn expected_pending_future_drops(self) -> u32 {
        self.option_case().expected_pending_future_drops()
    }

    fn expected_pending_polls(self) -> u32 {
        self.option_case().expected_pending_polls()
    }

    fn expected_received(self) -> Vec<Option<u32>> {
        if self == Self::NoneStale {
            vec![None]
        } else {
            self.option_case().expected_received()
        }
    }

    fn expected_created(self) -> u32 {
        match self {
            Self::Ready => 1,
            Self::Invalid | Self::NoneStale => 0,
            _ => self.option_case().expected_invocations(),
        }
    }

    fn expected_guest_resource_drops(self) -> u32 {
        let transferred = self
            .expected_received()
            .iter()
            .filter(|value| value.is_some())
            .count() as u32;
        self.expected_created() - transferred
    }
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionTextCase {
    Ready,
    Pending,
    SinkErrorBefore,
    SinkErrorAfter,
    CancelBeforeTransfer,
    CancelAfterTransfer,
    EarlyDropBeforeTransfer,
    EarlyDropAfterTransfer,
    Repeat,
    Invalid,
    NoneStale,
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionListCase {
    Ready,
    Pending,
    SinkErrorBefore,
    SinkErrorAfter,
    CancelBeforeTransfer,
    CancelAfterTransfer,
    EarlyDropBeforeTransfer,
    EarlyDropAfterTransfer,
    Repeat,
    Invalid,
    OverCapacity,
    NoneStale,
}

impl OptionListCase {
    fn parse(value: &str) -> Option<Self> {
        match value {
            "option-list-ready" => Some(Self::Ready),
            "option-list-pending" => Some(Self::Pending),
            "option-list-sink-error-before" => Some(Self::SinkErrorBefore),
            "option-list-sink-error-after" => Some(Self::SinkErrorAfter),
            "option-list-cancel-before-transfer" => Some(Self::CancelBeforeTransfer),
            "option-list-cancel-after-transfer" => Some(Self::CancelAfterTransfer),
            "option-list-early-drop-before-transfer" => Some(Self::EarlyDropBeforeTransfer),
            "option-list-early-drop-after-transfer" => Some(Self::EarlyDropAfterTransfer),
            "option-list-repeat" => Some(Self::Repeat),
            "option-list-invalid" => Some(Self::Invalid),
            "option-list-over-capacity" => Some(Self::OverCapacity),
            "option-list-none-stale" => Some(Self::NoneStale),
            _ => None,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ready => "option-list-ready",
            Self::Pending => "option-list-pending",
            Self::SinkErrorBefore => "option-list-sink-error-before",
            Self::SinkErrorAfter => "option-list-sink-error-after",
            Self::CancelBeforeTransfer => "option-list-cancel-before-transfer",
            Self::CancelAfterTransfer => "option-list-cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "option-list-early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "option-list-early-drop-after-transfer",
            Self::Repeat => "option-list-repeat",
            Self::Invalid => "option-list-invalid",
            Self::OverCapacity => "option-list-over-capacity",
            Self::NoneStale => "option-list-none-stale",
        }
    }

    fn lifecycle_case(self) -> Case {
        match self {
            Self::Ready | Self::NoneStale => Case::Ready,
            Self::Pending => Case::Pending,
            Self::SinkErrorBefore => Case::SinkErrorBefore,
            Self::SinkErrorAfter => Case::SinkErrorAfter,
            Self::CancelBeforeTransfer => Case::CancelBeforeTransfer,
            Self::CancelAfterTransfer => Case::CancelAfterTransfer,
            Self::EarlyDropBeforeTransfer => Case::EarlyDropBeforeTransfer,
            Self::EarlyDropAfterTransfer => Case::EarlyDropAfterTransfer,
            Self::Repeat => Case::Repeat,
            Self::Invalid => Case::Invalid,
            Self::OverCapacity => Case::NestedListOverCapacity,
        }
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::Ready {
            4
        } else {
            self.lifecycle_case().expected_invocations()
        }
    }

    fn expected_sink_calls(self) -> u32 {
        if self == Self::Ready {
            4
        } else {
            self.lifecycle_case().expected_sink_calls()
        }
    }

    fn expected_poll_calls(self) -> u32 {
        if self == Self::Ready {
            4
        } else {
            self.lifecycle_case().expected_poll_calls()
        }
    }

    fn expected_future_completions(self) -> u32 {
        if self == Self::Ready {
            4
        } else {
            self.lifecycle_case().expected_future_completions()
        }
    }

    fn should_hold_call(self) -> bool {
        self.lifecycle_case().should_hold_call()
    }

    fn is_sink_error_before(self) -> bool {
        self.lifecycle_case().is_sink_error_before()
    }

    fn is_sink_error_after(self) -> bool {
        self.lifecycle_case().is_sink_error_after()
    }

    fn expected_result(self) -> std::result::Result<(), ErrorCode> {
        self.lifecycle_case().expected_result()
    }

    fn expected_received(self) -> Vec<Option<Vec<u32>>> {
        match self {
            Self::Ready => vec![
                Some(Vec::new()),
                Some(vec![10]),
                Some(vec![10, 20, 30]),
                None,
            ],
            Self::SinkErrorBefore
            | Self::CancelBeforeTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::Invalid
            | Self::OverCapacity => Vec::new(),
            Self::NoneStale => vec![None],
            Self::Repeat => vec![Some(vec![10]); self.expected_invocations() as usize],
            _ => vec![Some(vec![10])],
        }
    }

    fn expected_allocations(self) -> u32 {
        match self {
            Self::Ready => 2,
            Self::Invalid | Self::NoneStale => 0,
            Self::OverCapacity => 1,
            _ => self.expected_invocations(),
        }
    }
}

impl OptionTextCase {
    fn parse(value: &str) -> Option<Self> {
        match value {
            "option-text-ready" => Some(Self::Ready),
            "option-text-pending" => Some(Self::Pending),
            "option-text-sink-error-before" => Some(Self::SinkErrorBefore),
            "option-text-sink-error-after" => Some(Self::SinkErrorAfter),
            "option-text-cancel-before-transfer" => Some(Self::CancelBeforeTransfer),
            "option-text-cancel-after-transfer" => Some(Self::CancelAfterTransfer),
            "option-text-early-drop-before-transfer" => Some(Self::EarlyDropBeforeTransfer),
            "option-text-early-drop-after-transfer" => Some(Self::EarlyDropAfterTransfer),
            "option-text-repeat" => Some(Self::Repeat),
            "option-text-invalid" => Some(Self::Invalid),
            "option-text-none-stale" => Some(Self::NoneStale),
            _ => None,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Ready => "option-text-ready",
            Self::Pending => "option-text-pending",
            Self::SinkErrorBefore => "option-text-sink-error-before",
            Self::SinkErrorAfter => "option-text-sink-error-after",
            Self::CancelBeforeTransfer => "option-text-cancel-before-transfer",
            Self::CancelAfterTransfer => "option-text-cancel-after-transfer",
            Self::EarlyDropBeforeTransfer => "option-text-early-drop-before-transfer",
            Self::EarlyDropAfterTransfer => "option-text-early-drop-after-transfer",
            Self::Repeat => "option-text-repeat",
            Self::Invalid => "option-text-invalid",
            Self::NoneStale => "option-text-none-stale",
        }
    }

    fn lifecycle_case(self) -> Case {
        match self {
            Self::Ready => Case::Ready,
            Self::Pending => Case::Pending,
            Self::SinkErrorBefore => Case::SinkErrorBefore,
            Self::SinkErrorAfter => Case::SinkErrorAfter,
            Self::CancelBeforeTransfer => Case::CancelBeforeTransfer,
            Self::CancelAfterTransfer => Case::CancelAfterTransfer,
            Self::EarlyDropBeforeTransfer => Case::EarlyDropBeforeTransfer,
            Self::EarlyDropAfterTransfer => Case::EarlyDropAfterTransfer,
            Self::Repeat => Case::Repeat,
            Self::Invalid => Case::Invalid,
            Self::NoneStale => Case::Ready,
        }
    }

    fn expected_invocations(self) -> u32 {
        if self == Self::Ready {
            3
        } else {
            self.lifecycle_case().expected_invocations()
        }
    }

    fn expected_sink_calls(self) -> u32 {
        if self == Self::Ready {
            3
        } else {
            self.lifecycle_case().expected_sink_calls()
        }
    }

    fn expected_poll_calls(self) -> u32 {
        if self == Self::Ready {
            3
        } else {
            self.lifecycle_case().expected_poll_calls()
        }
    }

    fn expected_future_completions(self) -> u32 {
        if self == Self::Ready {
            3
        } else {
            self.lifecycle_case().expected_future_completions()
        }
    }

    fn expected_received(self) -> Vec<Option<String>> {
        match self {
            Self::Ready => vec![Some("hello".to_owned()), Some(String::new()), None],
            Self::SinkErrorBefore
            | Self::CancelBeforeTransfer
            | Self::EarlyDropBeforeTransfer
            | Self::Invalid => Vec::new(),
            Self::NoneStale => vec![None],
            Self::Repeat => vec![Some("hello".to_owned()); self.expected_invocations() as usize],
            _ => vec![Some("hello".to_owned())],
        }
    }

    fn expected_allocations(self) -> u32 {
        match self {
            Self::Ready => 1,
            Self::Invalid | Self::NoneStale => 0,
            _ => self.expected_invocations(),
        }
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
    received_options: Vec<Option<u32>>,
    received_text_options: Vec<Option<String>>,
    received_list_options: Vec<Option<Vec<u32>>>,
    received_resource_options: Vec<Option<u32>>,
    host_resource_drop_probe: Option<Arc<AtomicUsize>>,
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

#[derive(Default)]
struct OptionResourceAbiStats {
    source_calls: u32,
    resource_created: u32,
    resource_drops: u32,
}

struct State {
    table: ResourceTable,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum TestAllocatorEvent {
    SourceReturned,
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

struct OptionSink {
    stats: Arc<Mutex<Stats>>,
    pending_once: bool,
    error_before: bool,
    error_after: bool,
}

impl StreamConsumer<State> for OptionSink {
    type Item = Option<u32>;

    fn poll_consume(
        mut self: Pin<&mut Self>,
        cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer option sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("recursive producer option finish mutex poisoned")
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
                .expect("recursive producer option pending mutex poisoned")
                .pending_polls += 1;
            cx.waker().wake_by_ref();
            return Poll::Pending;
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer option sink lift failed: {error:#}"
            ))
        })?;
        self.stats
            .lock()
            .expect("recursive producer option received-values mutex poisoned")
            .received_options
            .extend(values);

        let outcome = if self.error_after {
            StreamResult::Dropped
        } else {
            StreamResult::Completed
        };
        Poll::Ready(Ok(outcome))
    }
}

impl Drop for OptionSink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("recursive producer option stream-drop mutex poisoned")
            .stream_drops += 1;
    }
}

struct OptionTextSink {
    stats: Arc<Mutex<Stats>>,
    pending_once: bool,
    error_before: bool,
    error_after: bool,
}

impl StreamConsumer<State> for OptionTextSink {
    type Item = Option<String>;

    fn poll_consume(
        mut self: Pin<&mut Self>,
        cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer option-text sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("recursive producer option-text finish mutex poisoned")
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
                .expect("recursive producer option-text pending mutex poisoned")
                .pending_polls += 1;
            cx.waker().wake_by_ref();
            return Poll::Pending;
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer option-text sink lift failed: {error:#}"
            ))
        })?;
        self.stats
            .lock()
            .expect("recursive producer option-text received-values mutex poisoned")
            .received_text_options
            .extend(values);
        let outcome = if self.error_after {
            StreamResult::Dropped
        } else {
            StreamResult::Completed
        };
        Poll::Ready(Ok(outcome))
    }
}

impl Drop for OptionTextSink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("recursive producer option-text stream-drop mutex poisoned")
            .stream_drops += 1;
    }
}

struct OptionListSink {
    stats: Arc<Mutex<Stats>>,
    pending_once: bool,
    error_before: bool,
    error_after: bool,
}

impl StreamConsumer<State> for OptionListSink {
    type Item = Option<Vec<u32>>;

    fn poll_consume(
        mut self: Pin<&mut Self>,
        cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("recursive producer option-list sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("recursive producer option-list finish mutex poisoned")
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
                .expect("recursive producer option-list pending mutex poisoned")
                .pending_polls += 1;
            cx.waker().wake_by_ref();
            return Poll::Pending;
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!(
                "recursive producer option-list sink lift failed: {error:#}"
            ))
        })?;
        self.stats
            .lock()
            .expect("recursive producer option-list received-values mutex poisoned")
            .received_list_options
            .extend(values);
        let outcome = if self.error_after {
            StreamResult::Dropped
        } else {
            StreamResult::Completed
        };
        Poll::Ready(Ok(outcome))
    }
}

impl Drop for OptionListSink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("recursive producer option-list stream-drop mutex poisoned")
            .stream_drops += 1;
    }
}

struct OptionResourceSink {
    stats: Arc<Mutex<Stats>>,
    pending_once: bool,
    error_before: bool,
    error_after: bool,
}

impl StreamConsumer<State> for OptionResourceSink {
    type Item = Option<Resource<Ticket>>;

    fn poll_consume(
        mut self: Pin<&mut Self>,
        cx: &mut TaskContext<'_>,
        mut store: StoreContextMut<'_, State>,
        mut source: Source<'_, Self::Item>,
        finish: bool,
    ) -> Poll<wasmtime::Result<StreamResult>> {
        self.stats
            .lock()
            .expect("option-resource sink stats mutex poisoned")
            .poll_calls += 1;
        if finish {
            self.stats
                .lock()
                .expect("option-resource sink finish mutex poisoned")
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
                .expect("option-resource pending mutex poisoned")
                .pending_polls += 1;
            cx.waker().wake_by_ref();
            return Poll::Pending;
        }

        let remaining = source.remaining(&mut store);
        if remaining == 0 {
            return Poll::Pending;
        }

        let mut values = Vec::with_capacity(remaining);
        source.read(&mut store, &mut values).map_err(|error| {
            wasmtime::Error::msg(format!("option-resource sink lift failed: {error:#}"))
        })?;
        let mut received = Vec::with_capacity(values.len());
        for value in values {
            let seed = match value {
                Some(ticket) => {
                    let ticket = Resource::<Ticket>::new_own(ticket.rep());
                    let seed = store.data().table.get(&ticket)?.seed;
                    store.data_mut().table.delete(ticket)?;
                    Some(seed)
                }
                None => None,
            };
            received.push(seed);
        }
        self.stats
            .lock()
            .expect("option-resource received-values mutex poisoned")
            .received_resource_options
            .extend(received);

        let outcome = if self.error_after {
            StreamResult::Dropped
        } else {
            StreamResult::Completed
        };
        Poll::Ready(Ok(outcome))
    }
}

impl Drop for OptionResourceSink {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("option-resource stream-drop mutex poisoned")
            .stream_drops += 1;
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

fn install_option_resource_abi_types(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<OptionResourceAbiStats>>,
) -> wasmtime::Result<()> {
    let mut types = linker.instance(OPTION_RESOURCE_TYPES_INSTANCE)?;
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
                .expect("option-resource ABI stats mutex poisoned")
                .resource_drops += 1;
            Ok(())
        },
    )?;
    Ok(())
}

fn install_option_resource_abi_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<OptionResourceAbiStats>>,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(OPTION_RESOURCE_SOURCE_INSTANCE)?;
    source.func_wrap("make-ticket", move |mut store, (seed,): (u32,)| {
        stats
            .lock()
            .expect("option-resource ABI stats mutex poisoned")
            .source_calls += 1;

        match seed {
            0 => Ok((None,)),
            1 => {
                let ticket = store.data_mut().table.push(Ticket {
                    seed,
                    host_drop_probe: None,
                })?;
                stats
                    .lock()
                    .expect("option-resource ABI stats mutex poisoned")
                    .resource_created += 1;
                Ok((Some(ticket),))
            }
            other => Err(wasmtime::Error::msg(format!(
                "option-resource ABI probe received unexpected seed {other}"
            ))),
        }
    })?;
    Ok(())
}

fn install_option_resource_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionResourceCase,
) -> wasmtime::Result<()> {
    let host_drop_probe = stats
        .lock()
        .expect("option-resource source stats mutex poisoned")
        .host_resource_drop_probe
        .clone()
        .ok_or_else(|| wasmtime::Error::msg("option-resource host drop probe is missing"))?;
    let mut source = linker.instance(OPTION_RESOURCE_SOURCE_INSTANCE)?;
    source.func_wrap("make-ticket", move |mut store, (seed,): (u32,)| {
        let source_call = {
            let mut stats = stats
                .lock()
                .expect("option-resource source stats mutex poisoned");
            stats.source_calls += 1;
            stats.source_calls
        };
        if seed != case.input() || source_call > case.expected_invocations() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected option-resource seed {seed} on source call {source_call} for case {}",
                case.label()
            )));
        }

        let value_seed = match case {
            OptionResourceCase::Ready if source_call == 2 => None,
            OptionResourceCase::NoneStale => None,
            OptionResourceCase::Invalid => {
                return Err(wasmtime::Error::msg(
                    "invalid option-resource mode reached make-ticket",
                ));
            }
            _ => Some(41),
        };
        let Some(value_seed) = value_seed else {
            return Ok((None,));
        };

        let ticket = store.data_mut().table.push(Ticket {
            seed: value_seed,
            host_drop_probe: Some(Arc::clone(&host_drop_probe)),
        })?;
        stats
            .lock()
            .expect("option-resource source stats mutex poisoned")
            .created += 1;
        Ok((Some(ticket),))
    })?;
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
                    host_drop_probe: Some(Arc::clone(&host_drop_counter)),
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
                    host_drop_probe: Some(Arc::clone(&host_drop_counter)),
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

fn install_option_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionCase,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(OPTION_SOURCE_INSTANCE)?;
    source.func_wrap("make-value", move |_store, (seed,): (u32,)| {
        let source_call = {
            let mut stats = stats
                .lock()
                .expect("recursive producer option source stats mutex poisoned");
            stats.source_calls += 1;
            stats.source_calls
        };
        if seed != case.input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected option seed {seed} for case {}",
                case.label()
            )));
        }
        let value = if case == OptionCase::Ready && source_call == 2 {
            None
        } else {
            Some(41u32)
        };
        Ok((value,))
    })?;
    Ok(())
}

fn install_option_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionCase,
    host_gate_receivers: HostGateReceivers,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(OPTION_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<Option<u32>>,)| {
            let host_gate = if case.is_repeat() {
                host_gate_receivers
                    .lock()
                    .expect("recursive producer option gate mutex poisoned")
                    .pop_front()
            } else {
                None
            };
            host_stats
                .lock()
                .expect("recursive producer option host sink stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        OptionSink {
                            stats: Arc::clone(&stats),
                            pending_once: case == OptionCase::Pending,
                            error_before: case.is_sink_error_before(),
                            error_after: case.is_sink_error_after(),
                        },
                    )
                })?;
                if let Some(host_gate) = host_gate {
                    host_gate.await.map_err(|_| {
                        wasmtime::Error::msg("recursive producer option host gate was dropped")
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

fn install_option_text_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionTextCase,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(OPTION_TEXT_SOURCE_INSTANCE)?;
    source.func_wrap("make-value", move |_store, (seed,): (u32,)| {
        let source_call = {
            let mut stats = stats
                .lock()
                .expect("recursive producer option-text source stats mutex poisoned");
            stats.source_calls += 1;
            stats.source_calls
        };
        if seed != case.lifecycle_case().input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected option-text seed {seed} for case {}",
                case.label()
            )));
        }
        if source_call > case.expected_invocations() {
            return Err(wasmtime::Error::msg(format!(
                "producer called option-text source unexpectedly {source_call} times for case {}",
                case.label()
            )));
        }
        let value = if case == OptionTextCase::Ready {
            match source_call {
                1 => Some("hello".to_owned()),
                2 => Some(String::new()),
                3 => None,
                _ => {
                    return Err(wasmtime::Error::msg(format!(
                        "producer called option-text ready source unexpectedly {source_call} times"
                    )));
                }
            }
        } else if case == OptionTextCase::NoneStale {
            None
        } else {
            Some("hello".to_owned())
        };
        Ok((value,))
    })?;
    Ok(())
}

fn install_option_text_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionTextCase,
    host_gate_receivers: HostGateReceivers,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(OPTION_TEXT_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<Option<String>>,)| {
            let host_gate = if case == OptionTextCase::Repeat {
                host_gate_receivers
                    .lock()
                    .expect("recursive producer option-text gate mutex poisoned")
                    .pop_front()
            } else {
                None
            };
            host_stats
                .lock()
                .expect("recursive producer option-text host sink stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        OptionTextSink {
                            stats: Arc::clone(&stats),
                            pending_once: case == OptionTextCase::Pending,
                            error_before: case == OptionTextCase::SinkErrorBefore,
                            error_after: case == OptionTextCase::SinkErrorAfter,
                        },
                    )
                })?;
                if let Some(host_gate) = host_gate {
                    host_gate.await.map_err(|_| {
                        wasmtime::Error::msg("recursive producer option-text host gate was dropped")
                    })?;
                } else if matches!(
                    case,
                    OptionTextCase::CancelBeforeTransfer
                        | OptionTextCase::CancelAfterTransfer
                        | OptionTextCase::EarlyDropBeforeTransfer
                        | OptionTextCase::EarlyDropAfterTransfer
                ) {
                    futures::future::pending::<()>().await;
                }
                let result = if case == OptionTextCase::SinkErrorBefore
                    || case == OptionTextCase::SinkErrorAfter
                {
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

fn install_option_list_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionListCase,
) -> wasmtime::Result<()> {
    let mut source = linker.instance(OPTION_LIST_SOURCE_INSTANCE)?;
    source.func_wrap("make-values", move |_store, (seed,): (u32,)| {
        let source_call = {
            let mut stats = stats
                .lock()
                .expect("recursive producer option-list source stats mutex poisoned");
            stats.source_calls += 1;
            stats.source_calls
        };
        if seed != case.lifecycle_case().input() {
            return Err(wasmtime::Error::msg(format!(
                "producer passed unexpected option-list seed {seed} for case {}",
                case.label()
            )));
        }
        if source_call > case.expected_invocations() {
            return Err(wasmtime::Error::msg(format!(
                "producer called option-list source unexpectedly {source_call} times for case {}",
                case.label()
            )));
        }
        let value: Option<Vec<u32>> = match case {
            OptionListCase::Ready => match source_call {
                1 => Some(Vec::new()),
                2 => Some(vec![10]),
                3 => Some(vec![10, 20, 30]),
                4 => None,
                _ => {
                    return Err(wasmtime::Error::msg(format!(
                        "producer called option-list ready source unexpectedly {source_call} times"
                    )));
                }
            },
            OptionListCase::NoneStale => None,
            OptionListCase::OverCapacity => Some(vec![10, 20, 30, 40]),
            _ => Some(vec![10]),
        };
        Ok((value,))
    })?;
    Ok(())
}

fn install_option_list_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionListCase,
    host_gate_receivers: HostGateReceivers,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(OPTION_LIST_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<Option<Vec<u32>>>,)| {
            let host_gate = if case == OptionListCase::Repeat {
                host_gate_receivers
                    .lock()
                    .expect("recursive producer option-list gate mutex poisoned")
                    .pop_front()
            } else {
                None
            };
            host_stats
                .lock()
                .expect("recursive producer option-list host sink stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        OptionListSink {
                            stats: Arc::clone(&stats),
                            pending_once: case == OptionListCase::Pending,
                            error_before: case.is_sink_error_before(),
                            error_after: case.is_sink_error_after(),
                        },
                    )
                })?;
                if let Some(host_gate) = host_gate {
                    host_gate.await.map_err(|_| {
                        wasmtime::Error::msg("recursive producer option-list host gate was dropped")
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

fn install_option_resource_sink(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: OptionResourceCase,
    host_gate_receivers: HostGateReceivers,
) -> wasmtime::Result<()> {
    let mut sink = linker.instance(OPTION_RESOURCE_SINK_INSTANCE)?;
    let host_stats = Arc::clone(&stats);
    sink.func_wrap_concurrent(
        "consume-via-stream",
        move |accessor, (reader,): (StreamReader<Option<Resource<Ticket>>>,)| {
            let host_gate = if case.is_repeat() {
                host_gate_receivers
                    .lock()
                    .expect("option-resource gate mutex poisoned")
                    .pop_front()
            } else {
                None
            };
            host_stats
                .lock()
                .expect("option-resource host sink stats mutex poisoned")
                .sink_calls += 1;
            let stats = Arc::clone(&host_stats);
            let future_stats = Arc::clone(&host_stats);
            let future = async move {
                accessor.with(|mut store| {
                    reader.pipe(
                        &mut store,
                        OptionResourceSink {
                            stats: Arc::clone(&stats),
                            pending_once: case == OptionResourceCase::Pending,
                            error_before: case.is_sink_error_before(),
                            error_after: case.is_sink_error_after(),
                        },
                    )
                })?;
                if let Some(host_gate) = host_gate {
                    host_gate.await.map_err(|_| {
                        wasmtime::Error::msg("option-resource host gate was dropped")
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

fn install_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: Case,
    host_drop_probe: Option<Arc<AtomicUsize>>,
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
            host_drop_probe: host_drop_probe.clone(),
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

fn measure_component_wit_result_layout(
    component_wit: &str,
    function_name: &str,
) -> Result<(usize, usize)> {
    let mut resolve = Resolve::default();
    resolve.push_source("component.wit", component_wit)?;

    let mut functions = resolve
        .interfaces
        .iter()
        .filter_map(|(_, interface)| interface.functions.get(function_name));
    let function = functions
        .next()
        .with_context(|| format!("component WIT has no {function_name} function"))?;
    if functions.next().is_some() {
        bail!("component WIT has multiple {function_name} functions");
    }

    let result = function
        .result
        .as_ref()
        .with_context(|| format!("component WIT function {function_name} has no result"))?;
    let Type::Id(result_type_id) = result else {
        bail!("component WIT function {function_name} result is not a named option type");
    };
    if !matches!(&resolve.types[*result_type_id].kind, TypeDefKind::Option(_)) {
        bail!("component WIT function {function_name} result is not an option type");
    }

    let mut size_align = SizeAlign::default();
    size_align.fill(&resolve)?;
    Ok((
        size_align.size(result).size_wasm32(),
        size_align.align(result).align_wasm32(),
    ))
}

async fn run_option_resource_abi_probe(
    component_path: &Path,
    component_wit_path: &Path,
) -> Result<()> {
    let component_wit = std::fs::read_to_string(component_wit_path)
        .with_context(|| format!("read component WIT {}", component_wit_path.display()))?;
    let (root_byte_size, root_alignment) =
        measure_component_wit_result_layout(&component_wit, "make-ticket")?;

    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(OptionResourceAbiStats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_resource_abi_types(
        &mut linker,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_option_resource_abi_source(
        &mut linker,
        Arc::clone(&stats),
    ))?;
    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let inspect = map_wasmtime(instance.get_typed_func::<(u32,), (u64,)>(&mut store, "inspect"))?;

    let (none_layout,) = map_wasmtime(inspect.call(&mut store, (0,)))?;
    let none_tag = none_layout as u32;
    let none_handle = (none_layout >> 32) as u32;
    let table_empty_after_none = store.data().table.is_empty();
    let after_none = {
        let snapshot = stats
            .lock()
            .expect("option-resource ABI stats mutex poisoned");
        (
            snapshot.source_calls,
            snapshot.resource_created,
            snapshot.resource_drops,
        )
    };
    if none_tag != 0 || after_none != (1, 0, 0) || !table_empty_after_none {
        bail!(
            "option-resource None ABI mismatch tag={none_tag} handle={none_handle} source-calls={} resource-created={} resource-drops={} table-empty={table_empty_after_none}",
            after_none.0,
            after_none.1,
            after_none.2,
        );
    }

    let (some_layout,) = map_wasmtime(inspect.call(&mut store, (1,)))?;
    let some_tag = some_layout as u32;
    let some_handle = (some_layout >> 32) as u32;
    let table_empty_after_some = store.data().table.is_empty();
    let after_some = {
        let snapshot = stats
            .lock()
            .expect("option-resource ABI stats mutex poisoned");
        (
            snapshot.source_calls,
            snapshot.resource_created,
            snapshot.resource_drops,
        )
    };
    if some_tag != 1 || after_some != (2, 1, 1) || !table_empty_after_some {
        bail!(
            "option-resource Some ABI mismatch tag={some_tag} handle={some_handle} source-calls={} resource-created={} resource-drops={} table-empty={table_empty_after_some}",
            after_some.0,
            after_some.1,
            after_some.2,
        );
    }

    println!(
        "case=option-resource-abi none-tag={none_tag} none-handle={none_handle} some-tag={some_tag} some-handle={some_handle} root-tag-offset=0 root-payload-offset=4 root-byte-size={root_byte_size} root-alignment={root_alignment} none-tag-value=0 some-tag-value=1 handle-type=i32 core-words=[i32, i32] source-core-signature=(i32, i32) -> [] resource-drop=[resource-drop]ticket source-calls={} resource-created={} resource-drops={} sink-calls=0 table-empty-after-none={table_empty_after_none} table-empty-after-some={table_empty_after_some}",
        after_some.0, after_some.1, after_some.2,
    );
    Ok(())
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

async fn run_option(component_path: &Path, case: OptionCase) -> Result<()> {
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
    map_wasmtime(install_option_source(&mut linker, Arc::clone(&stats), case))?;
    map_wasmtime(install_option_sink(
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
    let frame_free_head =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "frame-free-head"))?;

    let mut stale_frame_reused = false;
    let result = if case.is_repeat() {
        let results =
            call_overlapped_repeat(&mut store, &produce, case.input(), gate_senders).await?;
        if results.iter().any(|result| result.0 != Ok(())) {
            bail!("overlapped option producer calls returned {results:?}");
        }
        *results
            .last()
            .expect("option repeat invocation results are non-empty")
    } else if case == OptionCase::Ready {
        let first = call_produce(&mut store, &produce, case.input()).await?;
        let (first_free_frame,) = map_wasmtime(frame_free_head.call_async(&mut store, ()).await)?;
        let second = call_produce(&mut store, &produce, case.input()).await?;
        let (second_free_frame,) = map_wasmtime(frame_free_head.call_async(&mut store, ()).await)?;
        if first.0 != Ok(()) || second.0 != Ok(()) {
            bail!("option stale-payload calls returned {first:?} then {second:?}");
        }
        stale_frame_reused = first_free_frame != 0 && first_free_frame == second_free_frame;
        if !stale_frame_reused {
            bail!(
                "option stale-payload frame was not reused first={first_free_frame} second={second_free_frame}"
            );
        }
        second
    } else {
        call_produce(&mut store, &produce, case.input()).await?
    };
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;

    let snapshot = stats
        .lock()
        .expect("recursive producer option final stats mutex poisoned");
    let expected_result = case.expected_result();
    let expected_invocations = case.expected_invocations();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_received = case.expected_received();
    let expected_pending_future_drops = case.expected_pending_future_drops();
    let table_empty = store.data().table.is_empty();
    if result.0 != expected_result
        || snapshot.source_calls != expected_invocations
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.received_options != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != case.expected_poll_calls()
        || snapshot.stream_drops != expected_sink_calls
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_polls != expected_sink_calls
        || snapshot.future_completions != case.expected_future_completions()
        || snapshot.pending_future_drops != expected_pending_future_drops
        || snapshot.pending_polls != case.expected_pending_polls()
        || snapshot.cancel_calls != expected_pending_future_drops
        || snapshot.list_read_releases != 0
        || allocations != 0
        || releases != 0
        || !table_empty
    {
        bail!(
            "recursive producer option ABI mismatch case={} result={:?} expected={:?} received={:?} expected-received={:?} source-calls={} expected-source-calls={} resource-created={} resource-drops={} sink-calls={} expected-sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} table-empty={}",
            case.label(),
            result.0,
            expected_result,
            snapshot.received_options,
            expected_received,
            snapshot.source_calls,
            expected_invocations,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            expected_sink_calls,
            snapshot.poll_calls,
            case.expected_poll_calls(),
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
            table_empty,
        );
    }

    println!(
        "case={} received={:?} stale-frame-reused={} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} table-empty={} result={:?}",
        case.label(),
        snapshot.received_options,
        stale_frame_reused,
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
        table_empty,
        result.0,
    );
    Ok(())
}

async fn run_option_resource(component_path: &Path, case: OptionResourceCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let host_drop_probe = Arc::new(AtomicUsize::new(0));
    let stats = Arc::new(Mutex::new(Stats {
        host_resource_drop_probe: Some(Arc::clone(&host_drop_probe)),
        ..Stats::default()
    }));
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
        OPTION_RESOURCE_TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_option_resource_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_option_resource_sink(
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

    let result = if case.is_repeat() {
        let results =
            call_overlapped_repeat(&mut store, &produce, case.input(), gate_senders).await?;
        if results.iter().any(|result| result.0 != Ok(())) {
            bail!("overlapped option-resource producer calls returned {results:?}");
        }
        *results
            .last()
            .expect("option-resource repeat invocation results are non-empty")
    } else if case == OptionResourceCase::Ready {
        let first = call_produce(&mut store, &produce, case.input()).await?;
        let second = call_produce(&mut store, &produce, case.input()).await?;
        if first.0 != Ok(()) || second.0 != Ok(()) {
            bail!("option-resource ready calls returned {first:?} then {second:?}");
        }
        second
    } else {
        call_produce(&mut store, &produce, case.input()).await?
    };

    let snapshot = stats
        .lock()
        .expect("option-resource final stats mutex poisoned");
    let expected_received = case.expected_received();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_pending_future_drops = case.expected_pending_future_drops();
    let host_resource_drops = host_drop_probe.load(Ordering::SeqCst) as u32;
    let table_empty = store.data().table.is_empty();
    if result.0 != case.expected_result()
        || snapshot.source_calls != case.expected_invocations()
        || snapshot.created != case.expected_created()
        || snapshot.resource_drops != case.expected_guest_resource_drops()
        || host_resource_drops != case.expected_created()
        || snapshot.received_resource_options != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != case.expected_poll_calls()
        || snapshot.stream_drops != expected_sink_calls
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_polls != expected_sink_calls
        || snapshot.future_completions != case.expected_future_completions()
        || snapshot.pending_future_drops != expected_pending_future_drops
        || snapshot.pending_polls != case.expected_pending_polls()
        || snapshot.cancel_calls != expected_pending_future_drops
        || !table_empty
    {
        bail!(
            "recursive producer option-resource mismatch case={} result={:?} expected={:?} received={:?} expected-received={:?} source-calls={} expected-source-calls={} resource-created={} expected-created={} guest-resource-drops={} expected-guest-resource-drops={} host-resource-drops={} expected-host-resource-drops={} sink-calls={} expected-sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} table-empty={}",
            case.label(),
            result.0,
            case.expected_result(),
            snapshot.received_resource_options,
            expected_received,
            snapshot.source_calls,
            case.expected_invocations(),
            snapshot.created,
            case.expected_created(),
            snapshot.resource_drops,
            case.expected_guest_resource_drops(),
            host_resource_drops,
            case.expected_created(),
            snapshot.sink_calls,
            expected_sink_calls,
            snapshot.poll_calls,
            case.expected_poll_calls(),
            snapshot.stream_drops,
            snapshot.future_drops,
            snapshot.future_polls,
            snapshot.future_completions,
            snapshot.pending_future_drops,
            snapshot.pending_polls,
            snapshot.cancel_calls,
            table_empty,
        );
    }

    println!(
        "case={} received={:?} source-calls={} resource-created={} guest-resource-drops={} host-resource-drops={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} result={:?} table-empty=true",
        case.label(),
        snapshot.received_resource_options,
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        host_resource_drops,
        snapshot.sink_calls,
        snapshot.poll_calls,
        snapshot.stream_drops,
        snapshot.future_drops,
        snapshot.future_polls,
        snapshot.future_completions,
        snapshot.pending_future_drops,
        snapshot.pending_polls,
        snapshot.cancel_calls,
        result.0,
    );
    Ok(())
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionResourcePayloadFailure {
    InvalidTag,
    NoneStale,
}

impl OptionResourcePayloadFailure {
    fn label(self) -> &'static str {
        match self {
            Self::InvalidTag => "option-resource-invalid-tag",
            Self::NoneStale => "option-resource-none-stale",
        }
    }
}

async fn run_option_resource_payload_failure(
    component_path: &Path,
    failure: OptionResourcePayloadFailure,
) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let host_drop_probe = Arc::new(AtomicUsize::new(0));
    let stats = Arc::new(Mutex::new(Stats {
        host_resource_drop_probe: Some(Arc::clone(&host_drop_probe)),
        ..Stats::default()
    }));
    let case = OptionResourceCase::NoneStale;
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(
        &mut linker,
        OPTION_RESOURCE_TYPES_INSTANCE,
        Arc::clone(&stats),
    ))?;
    map_wasmtime(install_option_resource_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_option_resource_sink(
        &mut linker,
        Arc::clone(&stats),
        case,
        Arc::new(Mutex::new(VecDeque::new())),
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
    let produced = call_produce(&mut store, &produce, case.input()).await;
    let (failure_output, expected_sink_calls, expected_poll_calls, expected_received) =
        match failure {
            OptionResourcePayloadFailure::InvalidTag => {
                let host_error = match produced {
                    Err(error) => format!("{error:#}"),
                    Ok(result) => {
                        bail!("expected invalid option-resource tag trap, got {result:?}")
                    }
                };
                if !host_error.contains("wasm trap") || !host_error.contains("unreachable") {
                    bail!(
                        "expected Wasmtime unreachable trap for invalid option-resource tag, got {host_error}"
                    );
                }
                (
                    format!("failure=wasmtime-trap host-error={host_error}"),
                    0,
                    0,
                    Vec::new(),
                )
            }
            OptionResourcePayloadFailure::NoneStale => {
                let result = produced?;
                if result.0 != Ok(()) {
                    bail!(
                        "stale inactive option-resource handle returned {:?}",
                        result.0
                    );
                }
                (format!("result={:?}", result.0), 1, 1, vec![None])
            }
        };

    let snapshot = stats
        .lock()
        .expect("option-resource malformed-payload stats mutex poisoned");
    let host_resource_drops = host_drop_probe.load(Ordering::SeqCst) as u32;
    let table_empty = store.data().table.is_empty();
    if snapshot.source_calls != 1
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || host_resource_drops != 0
        || snapshot.received_resource_options != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != expected_poll_calls
        || snapshot.stream_drops != expected_sink_calls
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_polls != expected_sink_calls
        || snapshot.future_completions != expected_sink_calls
        || snapshot.pending_future_drops != 0
        || snapshot.pending_polls != 0
        || snapshot.cancel_calls != 0
        || !table_empty
    {
        bail!(
            "option-resource malformed-payload mismatch case={} output={} source-calls={} resource-created={} guest-resource-drops={} host-resource-drops={} received={:?} expected-received={:?} sink-calls={} expected-sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} table-empty={}",
            failure.label(),
            failure_output,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            host_resource_drops,
            snapshot.received_resource_options,
            expected_received,
            snapshot.sink_calls,
            expected_sink_calls,
            snapshot.poll_calls,
            expected_poll_calls,
            snapshot.stream_drops,
            snapshot.future_drops,
            snapshot.future_polls,
            snapshot.future_completions,
            table_empty,
        );
    }

    println!(
        "case={} {} source-calls={} resource-created={} guest-resource-drops={} host-resource-drops={} sink-calls={} received={:?} table-empty=true",
        failure.label(),
        failure_output,
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        host_resource_drops,
        snapshot.sink_calls,
        snapshot.received_resource_options,
    );
    Ok(())
}

async fn run_option_text(component_path: &Path, case: OptionTextCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut gate_senders = Vec::new();
    let mut gate_receivers = VecDeque::new();
    if case == OptionTextCase::Repeat {
        for _ in 0..case.expected_invocations() {
            let (sender, receiver) = oneshot::channel();
            gate_senders.push(Some(sender));
            gate_receivers.push_back(receiver);
        }
    }
    let gate_senders = Arc::new(Mutex::new(gate_senders));
    let gate_receivers = Arc::new(Mutex::new(gate_receivers));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_text_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_option_text_sink(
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
    let frame_free_head =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "frame-free-head"))?;

    let mut stale_frame_reused = false;
    let result = if case == OptionTextCase::Repeat {
        let results = call_overlapped_repeat(
            &mut store,
            &produce,
            case.lifecycle_case().input(),
            gate_senders,
        )
        .await?;
        if results.iter().any(|result| result.0 != Ok(())) {
            bail!("overlapped option-text producer calls returned {results:?}");
        }
        *results
            .last()
            .expect("option-text repeat invocation results are non-empty")
    } else if case == OptionTextCase::Ready {
        let first = call_produce(&mut store, &produce, case.lifecycle_case().input()).await?;
        let (first_free_frame,) = map_wasmtime(frame_free_head.call_async(&mut store, ()).await)?;
        let second = call_produce(&mut store, &produce, case.lifecycle_case().input()).await?;
        let (second_free_frame,) = map_wasmtime(frame_free_head.call_async(&mut store, ()).await)?;
        let third = call_produce(&mut store, &produce, case.lifecycle_case().input()).await?;
        if first.0 != Ok(()) || second.0 != Ok(()) || third.0 != Ok(()) {
            bail!("option-text ready calls returned {first:?}, {second:?}, then {third:?}");
        }
        stale_frame_reused = first_free_frame != 0 && first_free_frame == second_free_frame;
        if !stale_frame_reused {
            bail!(
                "option-text source result frame was not reused first={first_free_frame} second={second_free_frame}"
            );
        }
        third
    } else {
        call_produce(&mut store, &produce, case.lifecycle_case().input()).await?
    };
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;

    let snapshot = stats
        .lock()
        .expect("recursive producer option-text final stats mutex poisoned");
    let lifecycle_case = case.lifecycle_case();
    let expected_result = lifecycle_case.expected_result();
    let expected_invocations = case.expected_invocations();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_received = case.expected_received();
    let expected_pending_future_drops = lifecycle_case.expected_pending_future_drops();
    let expected_allocations = case.expected_allocations();
    let table_empty = store.data().table.is_empty();
    if result.0 != expected_result
        || snapshot.source_calls != expected_invocations
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.received_text_options != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != case.expected_poll_calls()
        || snapshot.stream_drops != expected_sink_calls
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_polls != expected_sink_calls
        || snapshot.future_completions != case.expected_future_completions()
        || snapshot.pending_future_drops != expected_pending_future_drops
        || snapshot.pending_polls != lifecycle_case.expected_pending_polls()
        || snapshot.cancel_calls != expected_pending_future_drops
        || snapshot.list_read_releases != 0
        || allocations != expected_allocations
        || releases != expected_allocations
        || !table_empty
    {
        bail!(
            "recursive producer option-text mismatch case={} result={:?} expected-result={:?} stale-frame-reused={} received={:?} expected-received={:?} source-calls={} expected-source-calls={} resource-created={} resource-drops={} sink-calls={} expected-sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} expected-allocations={} table-empty={}",
            case.label(),
            result.0,
            expected_result,
            stale_frame_reused,
            snapshot.received_text_options,
            expected_received,
            snapshot.source_calls,
            expected_invocations,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            expected_sink_calls,
            snapshot.poll_calls,
            case.expected_poll_calls(),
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
            expected_allocations,
            table_empty,
        );
    }

    println!(
        "case={} received={:?} stale-frame-reused={} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} table-empty={} result={:?}",
        case.label(),
        snapshot.received_text_options,
        stale_frame_reused,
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
        table_empty,
        result.0,
    );
    Ok(())
}

async fn run_option_list(component_path: &Path, case: OptionListCase) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut gate_senders = Vec::new();
    let mut gate_receivers = VecDeque::new();
    if case == OptionListCase::Repeat {
        for _ in 0..case.expected_invocations() {
            let (sender, receiver) = oneshot::channel();
            gate_senders.push(Some(sender));
            gate_receivers.push_back(receiver);
        }
    }
    let gate_senders = Arc::new(Mutex::new(gate_senders));
    let gate_receivers = Arc::new(Mutex::new(gate_receivers));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_list_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_option_list_sink(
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

    let expected_result = case.expected_result();
    let result = if case == OptionListCase::Repeat {
        let results = call_overlapped_repeat(
            &mut store,
            &produce,
            case.lifecycle_case().input(),
            gate_senders,
        )
        .await?;
        if results.iter().any(|result| result.0 != expected_result) {
            bail!("overlapped option-list producer calls returned {results:?}");
        }
        *results
            .last()
            .expect("option-list repeat invocation results are non-empty")
    } else if case == OptionListCase::Ready {
        let mut result = None;
        for _ in 0..case.expected_invocations() {
            let invocation =
                call_produce(&mut store, &produce, case.lifecycle_case().input()).await?;
            if invocation.0 != expected_result {
                bail!("option-list ready producer returned {:?}", invocation.0);
            }
            result = Some(invocation);
        }
        result.expect("option-list ready sequence has four producer calls")
    } else {
        call_produce(&mut store, &produce, case.lifecycle_case().input()).await?
    };
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;
    let snapshot = stats
        .lock()
        .expect("recursive producer option-list final stats mutex poisoned");
    let expected_invocations = case.expected_invocations();
    let expected_sink_calls = case.expected_sink_calls();
    let expected_received = case.expected_received();
    let expected_allocations = case.expected_allocations();
    let expected_pending_future_drops = case.lifecycle_case().expected_pending_future_drops();
    let table_empty = store.data().table.is_empty();
    if result.0 != expected_result
        || snapshot.source_calls != expected_invocations
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.received_list_options != expected_received
        || snapshot.sink_calls != expected_sink_calls
        || snapshot.poll_calls != case.expected_poll_calls()
        || snapshot.stream_drops != expected_sink_calls
        || snapshot.future_drops != expected_sink_calls
        || snapshot.future_polls != expected_sink_calls
        || snapshot.future_completions != case.expected_future_completions()
        || snapshot.pending_future_drops != expected_pending_future_drops
        || snapshot.pending_polls != case.lifecycle_case().expected_pending_polls()
        || snapshot.cancel_calls != expected_pending_future_drops
        || snapshot.list_read_releases != 0
        || allocations != expected_allocations
        || releases != expected_allocations
        || !table_empty
    {
        bail!(
            "recursive producer option-list mismatch case={} result={:?} expected-result={:?} received={:?} expected-received={:?} source-calls={} expected-source-calls={} resource-created={} resource-drops={} sink-calls={} expected-sink-calls={} poll-calls={} expected-poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} expected-future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} list-read-releases={} allocations={} releases={} expected-allocations={} table-empty={}",
            case.label(),
            result.0,
            expected_result,
            snapshot.received_list_options,
            expected_received,
            snapshot.source_calls,
            expected_invocations,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            expected_sink_calls,
            snapshot.poll_calls,
            case.expected_poll_calls(),
            snapshot.stream_drops,
            snapshot.future_drops,
            snapshot.future_polls,
            snapshot.future_completions,
            case.expected_future_completions(),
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
        "case={} received={:?} source-calls={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} pending-future-drops={} pending-polls={} cancel-calls={} allocations={} releases={} table-empty={} result={:?}",
        case.label(),
        snapshot.received_list_options,
        snapshot.source_calls,
        snapshot.sink_calls,
        snapshot.poll_calls,
        snapshot.stream_drops,
        snapshot.future_drops,
        snapshot.future_polls,
        snapshot.future_completions,
        snapshot.pending_future_drops,
        snapshot.pending_polls,
        snapshot.cancel_calls,
        allocations,
        releases,
        table_empty,
        result.0,
    );
    Ok(())
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum OptionListPayloadFailure {
    InvalidTag,
    InvalidSpan,
}

impl OptionListPayloadFailure {
    fn label(self) -> &'static str {
        match self {
            Self::InvalidTag => "option-list-invalid-tag",
            Self::InvalidSpan => "option-list-invalid-span",
        }
    }
}

async fn run_option_list_payload_failure(
    component_path: &Path,
    failure: OptionListPayloadFailure,
) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let case = OptionListCase::Pending;
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_list_source(
        &mut linker,
        Arc::clone(&stats),
        case,
    ))?;
    map_wasmtime(install_option_list_sink(
        &mut linker,
        Arc::clone(&stats),
        case,
        Arc::new(Mutex::new(VecDeque::new())),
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
    let result = call_produce(&mut store, &produce, case.lifecycle_case().input()).await;
    let failure_description = match failure {
        OptionListPayloadFailure::InvalidTag => {
            let host_error = match result {
                Err(error) => format!("{error:#}"),
                Ok(result) => bail!("expected invalid option-list tag trap, got {result:?}"),
            };
            if !host_error.contains("wasm trap") || !host_error.contains("unreachable") {
                bail!(
                    "expected Wasmtime unreachable trap for invalid option-list tag, got {host_error}"
                );
            }
            "failure=wasmtime-trap".to_owned()
        }
        OptionListPayloadFailure::InvalidSpan => {
            let result = result?;
            if result.0 != Err(ErrorCode::InvalidMode) {
                bail!(
                    "expected invalid option-list payload span, got {:?}",
                    result.0
                );
            }
            "failure=payload-span-validation result=Err(InvalidMode)".to_owned()
        }
    };
    let mut allocator_counts = None;
    if failure == OptionListPayloadFailure::InvalidSpan {
        let allocation_count =
            map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "allocation-count"))?;
        let release_count =
            map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "release-count"))?;
        let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
        let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;
        if allocations != 1 || releases != 0 {
            bail!(
                "option-list invalid-span allocator mismatch allocations={allocations} releases={releases}"
            );
        }
        allocator_counts = Some((allocations, releases));
    }

    let snapshot = stats
        .lock()
        .expect("recursive producer option-list malformed-payload stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    if snapshot.source_calls != 1
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.sink_calls != 0
        || snapshot.poll_calls != 0
        || snapshot.stream_drops != 0
        || snapshot.future_drops != 0
        || snapshot.future_polls != 0
        || snapshot.future_completions != 0
        || !table_empty
    {
        bail!(
            "recursive producer option-list malformed-payload mismatch case={} {} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} stream-drops={} future-drops={} future-polls={} future-completions={} table-empty={}",
            failure.label(),
            failure_description,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.poll_calls,
            snapshot.stream_drops,
            snapshot.future_drops,
            snapshot.future_polls,
            snapshot.future_completions,
            table_empty,
        );
    }

    let allocator_output = match allocator_counts {
        Some((allocations, releases)) => {
            format!(" allocations={allocations} releases={releases}")
        }
        None => String::new(),
    };
    println!(
        "case={} {} source-calls={} sink-calls={} resource-created={} resource-drops={}{} table-empty={}",
        failure.label(),
        failure_description,
        snapshot.source_calls,
        snapshot.sink_calls,
        snapshot.created,
        snapshot.resource_drops,
        allocator_output,
        table_empty,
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

async fn run_option_invalid_tag(component_path: &Path) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_source(
        &mut linker,
        Arc::clone(&stats),
        OptionCase::Ready,
    ))?;
    map_wasmtime(install_option_sink(
        &mut linker,
        Arc::clone(&stats),
        OptionCase::Ready,
        Arc::new(Mutex::new(VecDeque::new())),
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
    let host_error = match call_produce(&mut store, &produce, 0).await {
        Err(error) => format!("{error:#}"),
        Ok(result) => bail!("expected invalid option tag trap, got {result:?}"),
    };
    if !host_error.contains("wasm trap") || !host_error.contains("unreachable") {
        bail!("expected Wasmtime unreachable trap for invalid option tag, got {host_error}");
    }

    let snapshot = stats
        .lock()
        .expect("recursive producer invalid-tag stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    if snapshot.source_calls != 1
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.sink_calls != 0
        || snapshot.poll_calls != 0
        || !table_empty
    {
        bail!(
            "recursive producer invalid-tag mismatch host-error={} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} table-empty={}",
            host_error,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.poll_calls,
            table_empty,
        );
    }

    println!(
        "case=option-invalid-tag failure=wasmtime-trap host-error={} source-calls={} resource-created={} resource-drops={} sink-calls={} table-empty={}",
        host_error,
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        snapshot.sink_calls,
        table_empty,
    );
    Ok(())
}

async fn run_option_text_invalid_tag(component_path: &Path) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_text_source(
        &mut linker,
        Arc::clone(&stats),
        OptionTextCase::Ready,
    ))?;
    map_wasmtime(install_option_text_sink(
        &mut linker,
        Arc::clone(&stats),
        OptionTextCase::Ready,
        Arc::new(Mutex::new(VecDeque::new())),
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
    let host_error = match call_produce(&mut store, &produce, 0).await {
        Err(error) => format!("{error:#}"),
        Ok(result) => bail!("expected invalid option-text tag trap, got {result:?}"),
    };
    if !host_error.contains("wasm trap") || !host_error.contains("unreachable") {
        bail!("expected Wasmtime unreachable trap for invalid option-text tag, got {host_error}");
    }

    let snapshot = stats
        .lock()
        .expect("recursive producer option-text invalid-tag stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    if snapshot.source_calls != 1
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.sink_calls != 0
        || snapshot.poll_calls != 0
        || !table_empty
    {
        bail!(
            "recursive producer option-text invalid-tag mismatch host-error={} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} table-empty={}",
            host_error,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.poll_calls,
            table_empty,
        );
    }

    println!(
        "case=option-text-invalid-tag failure=wasmtime-trap host-error={} source-calls={} resource-created={} resource-drops={} sink-calls={} table-empty={}",
        host_error,
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        snapshot.sink_calls,
        table_empty,
    );
    Ok(())
}

async fn run_option_text_invalid_span(component_path: &Path) -> Result<()> {
    let engine = component_engine(None)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_option_text_source(
        &mut linker,
        Arc::clone(&stats),
        OptionTextCase::Ready,
    ))?;
    map_wasmtime(install_option_text_sink(
        &mut linker,
        Arc::clone(&stats),
        OptionTextCase::Ready,
        Arc::new(Mutex::new(VecDeque::new())),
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
    let result = call_produce(&mut store, &produce, 0).await?;
    let (allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;
    let (releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;

    let snapshot = stats
        .lock()
        .expect("recursive producer option-text invalid-span stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    if result.0 != Err(ErrorCode::InvalidMode)
        || snapshot.source_calls != 1
        || snapshot.created != 0
        || snapshot.resource_drops != 0
        || snapshot.sink_calls != 0
        || snapshot.poll_calls != 0
        || allocations != 1
        || releases != 0
        || !table_empty
    {
        bail!(
            "recursive producer option-text invalid-span mismatch result={:?} source-calls={} resource-created={} resource-drops={} sink-calls={} poll-calls={} allocations={} releases={} table-empty={}",
            result.0,
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            snapshot.poll_calls,
            allocations,
            releases,
            table_empty,
        );
    }

    println!(
        "case=option-text-invalid-span failure=payload-span-validation result={:?} source-calls={} sink-calls={} allocations={} releases={} resource-created={} resource-drops={} table-empty={}",
        result.0,
        snapshot.source_calls,
        snapshot.sink_calls,
        allocations,
        releases,
        snapshot.created,
        snapshot.resource_drops,
        table_empty,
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
            Self::HostResultAllocationFailure => "host-result-allocation",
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
    let has_test_memory = matches!(
        surface,
        AllocatorFailureSurface::HostResultCanonicalLowering
            | AllocatorFailureSurface::HostResultAllocationFailure
    );
    let test_memory_creator = has_test_memory.then(TestMemoryCreator::default);
    let memory_creator = test_memory_creator
        .as_ref()
        .map(|creator| Arc::new(creator.clone()) as Arc<dyn MemoryCreator>);
    let engine = component_engine(memory_creator)?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let host_drop_probe = matches!(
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
        host_drop_probe.clone(),
    ))?;
    map_wasmtime(install_sink(
        &mut linker,
        Arc::clone(&stats),
        surface.case(),
        Arc::new(Mutex::new(VecDeque::new())),
    ))?;
    let trace_events = Arc::new(Mutex::new(Vec::new()));
    if has_test_memory {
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

    if surface == AllocatorFailureSurface::HostResultAllocationFailure {
        let seed_free_block =
            map_wasmtime(instance.get_typed_func::<(), ()>(&mut store, "test-seed-free-block"))?;
        map_wasmtime(seed_free_block.call_async(&mut store, ()).await)?;
    }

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
        AllocatorFailureSurface::HostResultAllocationFailure => invocation_error
            .as_deref()
            .is_some_and(|message| message.contains("unreachable")),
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
            host_error_matches.then_some("allocator-memory-grow-failure"),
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
    let expected_oob_pointer = u32::try_from(TEST_ALLOCATOR_MEMORY_BYTES + 4)
        .context("test allocator OOB pointer exceeds the Wasm32 address space")?;
    let (
        producer_counts,
        allocator_requests,
        allocator_releases,
        release_order,
        source_return_count,
        oob_pointer,
        valid_oob_pointer,
        source_trace_matches_marker,
        seed_block_reused,
        valid_prior_spans_allocated,
        valid_prior_spans_released,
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
                Some(true),
                true,
                false,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
            )
        }
        AllocatorFailureSurface::HostResultCanonicalLowering => {
            let trace = memory_trace
                .as_ref()
                .context("host-result failure did not produce an allocator memory trace")?;
            let [first, second, oob_pointer] = trace.pointers;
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
            let valid_oob_pointer =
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
                Some(valid_oob_pointer),
                source_trace_matches_marker,
                false,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
            )
        }
        AllocatorFailureSurface::HostResultAllocationFailure => {
            let trace = memory_trace
                .as_ref()
                .context("host-result allocation failure did not produce an allocator trace")?;
            let [first, second, _failed_pointer] = trace.pointers;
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
            let seed_block_reused = trace.seed_pointer != 0 && first == trace.seed_pointer;
            let valid_prior_spans_allocated =
                trace.allocation_count == 3 && seed_block_reused && second != 0 && second != first;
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
                None,
                source_trace_matches_marker,
                seed_block_reused,
                valid_prior_spans_allocated,
                valid_prior_spans_released,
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
    let snapshot = stats
        .lock()
        .expect("recursive producer allocator-failure stats mutex poisoned");
    let source_calls = snapshot.source_calls;
    let resource_created = snapshot.created;
    let resource_drops = snapshot.resource_drops;
    let sink_calls = snapshot.sink_calls;
    let table_empty = store.data().table.is_empty();
    drop(snapshot);
    drop(store);
    let host_drop_count = host_drop_probe.map(|probe| probe.load(Ordering::SeqCst));
    let host_drop_count_matches = !matches!(
        surface,
        AllocatorFailureSurface::HostResultCanonicalLowering
            | AllocatorFailureSurface::HostResultAllocationFailure
    ) || host_drop_count == Some(1);
    let source_return_count_matches = source_return_count == surface.expected_source_return_count();
    let resource_state_matches_observation = match surface {
        AllocatorFailureSurface::PayloadSpanValidation => resource_drops == 1 && table_empty,
        AllocatorFailureSurface::HostResultCanonicalLowering => resource_drops == 0 && !table_empty,
        AllocatorFailureSurface::HostResultAllocationFailure => resource_drops == 0 && !table_empty,
    };
    let valid_oob_pointer_matches = valid_oob_pointer.unwrap_or(true);
    if source_calls != 1
        || resource_created != 1
        || sink_calls != 0
        || !cleanup_state_matches_observation
        || !valid_oob_pointer_matches
        || !host_error_matches
        || !source_return_count_matches
        || !source_trace_matches_marker
        || !resource_state_matches_observation
        || !host_drop_count_matches
    {
        bail!(
            "recursive producer allocator-failure mismatch surface={} result={} wasmtime-error={:?} source-calls={} resource-created={} resource-drops={} sink-calls={} source-return-count={} producer-counts={:?} allocator-requests={} allocator-releases={} release-order=0x{:x} oob-pointer={:?} valid-oob-pointer={:?} valid-prior-spans-allocated={} valid-prior-spans-released={} seed-block-reused={} cleanup-state-matches-observation={} source-trace-matches-marker={} source-return-count-matches={} resource-state-matches-observation={} host-drop-count={:?} host-drop-count-matches={} trace-events={:?} memory-trace={:?} table-empty={}",
            surface.label(),
            result_label,
            invocation_error,
            source_calls,
            resource_created,
            resource_drops,
            sink_calls,
            source_return_count,
            producer_counts,
            allocator_requests,
            allocator_releases,
            release_order,
            oob_pointer,
            valid_oob_pointer,
            valid_prior_spans_allocated,
            valid_prior_spans_released,
            seed_block_reused,
            cleanup_state_matches_observation,
            source_trace_matches_marker,
            source_return_count_matches,
            resource_state_matches_observation,
            host_drop_count,
            host_drop_count_matches,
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
    let oob_pointer_details = oob_pointer
        .map(|pointer| format!(" oob-pointer={pointer}"))
        .unwrap_or_default();
    let valid_oob_pointer_details = valid_oob_pointer
        .map(|valid| format!(" valid-oob-pointer={valid}"))
        .unwrap_or_default();
    let seed_block_reused_details = (surface
        == AllocatorFailureSurface::HostResultAllocationFailure)
        .then(|| format!(" seed-block-reused={seed_block_reused}"))
        .unwrap_or_default();
    let host_drop_count_details = host_drop_count
        .map(|count| format!(" host-drop-count={count}"))
        .unwrap_or_default();
    println!(
        "case={} failure-surface={} result={}{} source-calls={} resource-created={} resource-drops={} sink-calls={}{} source-return-count={} allocator-requests={} allocator-releases={} release-order=0x{:x}{}{} valid-prior-spans-allocated={} valid-prior-spans-released={}{} table-empty={}{}",
        surface.runner_label(),
        surface.label(),
        result_label,
        host_error_details,
        source_calls,
        resource_created,
        resource_drops,
        sink_calls,
        producer_count_details,
        source_return_count,
        allocator_requests,
        allocator_releases,
        release_order,
        oob_pointer_details,
        valid_oob_pointer_details,
        valid_prior_spans_allocated,
        valid_prior_spans_released,
        seed_block_reused_details,
        table_empty,
        host_drop_count_details,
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
    let mut arguments = std::env::args().skip(1);
    let component_path = arguments
        .next()
        .context("usage: recursive_producer_abi <component.wasm> <case> [component-wit]")?;
    let case_name = arguments
        .next()
        .context("missing recursive producer case")?;
    let component_wit_path = if case_name == "option-resource-abi" {
        Some(
            arguments
                .next()
                .context("option-resource-abi requires a component WIT path")?,
        )
    } else {
        None
    };
    if arguments.next().is_some() {
        bail!("unexpected recursive producer argument");
    }
    futures::executor::block_on(async {
        match case_name.as_str() {
            "option-resource-abi" => {
                let component_wit_path = component_wit_path
                    .as_deref()
                    .context("option-resource-abi requires a component WIT path")?;
                run_option_resource_abi_probe(
                    Path::new(&component_path),
                    Path::new(component_wit_path),
                )
                .await
            }
            "option-resource-invalid-tag" => {
                run_option_resource_payload_failure(
                    Path::new(&component_path),
                    OptionResourcePayloadFailure::InvalidTag,
                )
                .await
            }
            "option-resource-none-stale" => {
                run_option_resource_payload_failure(
                    Path::new(&component_path),
                    OptionResourcePayloadFailure::NoneStale,
                )
                .await
            }
            "option-list-invalid-tag" => {
                run_option_list_payload_failure(
                    Path::new(&component_path),
                    OptionListPayloadFailure::InvalidTag,
                )
                .await
            }
            "option-list-invalid-span" => {
                run_option_list_payload_failure(
                    Path::new(&component_path),
                    OptionListPayloadFailure::InvalidSpan,
                )
                .await
            }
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
            "option-invalid-tag" => run_option_invalid_tag(Path::new(&component_path)).await,
            "option-text-invalid-tag" => {
                run_option_text_invalid_tag(Path::new(&component_path)).await
            }
            "option-text-invalid-span" => {
                run_option_text_invalid_span(Path::new(&component_path)).await
            }
            _ => match OptionResourceCase::parse(&case_name) {
                Some(option_resource_case) => {
                    run_option_resource(Path::new(&component_path), option_resource_case).await
                }
                None => match OptionListCase::parse(&case_name) {
                    Some(option_list_case) => {
                        run_option_list(Path::new(&component_path), option_list_case).await
                    }
                    None => match OptionTextCase::parse(&case_name) {
                        Some(option_text_case) => {
                            run_option_text(Path::new(&component_path), option_text_case).await
                        }
                        None => match OptionCase::parse(&case_name) {
                            Some(option_case) => {
                                run_option(Path::new(&component_path), option_case).await
                            }
                            None => run(Path::new(&component_path), Case::parse(&case_name)?).await,
                        },
                    },
                },
            },
        }
    })
}

#[cfg(test)]
mod option_resource_abi_tests {
    use super::measure_component_wit_result_layout;

    const OPTION_RESOURCE_WIT: &str =
        include_str!("../../../../../src/build/recursive_producer_option_resource.wit");

    #[test]
    fn component_wit_result_layout_is_measured_from_the_type() {
        let option_resource_layout =
            measure_component_wit_result_layout(OPTION_RESOURCE_WIT, "make-ticket").unwrap();
        assert_eq!(option_resource_layout, (8, 4));

        let widened_wit = OPTION_RESOURCE_WIT.replace(
            "make-ticket: func(seed: u32) -> option<own<ticket>>;",
            "make-ticket: func(seed: u32) -> option<u64>;",
        );
        assert_ne!(widened_wit, OPTION_RESOURCE_WIT);

        let widened_layout =
            measure_component_wit_result_layout(&widened_wit, "make-ticket").unwrap();
        assert_eq!(widened_layout, (16, 8));
    }
}
