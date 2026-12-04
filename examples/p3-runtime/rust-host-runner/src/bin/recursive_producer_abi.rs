use anyhow::{Context, Result, bail};
use futures::channel::oneshot;
use std::collections::{HashMap, VecDeque};
use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context as TaskContext, Poll};
use wasmtime::component::{
    Component, Linker, Resource, ResourceTable, ResourceType, Source, StreamConsumer, StreamReader,
    StreamResult,
};
use wasmtime::{Config, Engine, Store, StoreContextMut};

const TYPES_INSTANCE: &str = "do:recursive-producer/types@0.1.0";
const SOURCE_INSTANCE: &str = "do:recursive-producer/source@0.1.0";
const SINK_INSTANCE: &str = "do:recursive-producer/sink@0.1.0";
const SCALAR_SOURCE_INSTANCE: &str = "do:recursive-producer-scalar/source@0.1.0";
const SCALAR_SINK_INSTANCE: &str = "do:recursive-producer-scalar/sink@0.1.0";
const TUPLE_LIST_SOURCE_INSTANCE: &str = "do:recursive-producer-tuple-list/source@0.1.0";
const TUPLE_LIST_SINK_INSTANCE: &str = "do:recursive-producer-tuple-list/sink@0.1.0";

type PairList = Vec<(u32, u32, Vec<u32>)>;
type ReceivedEntry = (PairList, u32);
type HostGateSenders = Arc<Mutex<Vec<Option<oneshot::Sender<()>>>>>;
type HostGateReceivers = Arc<Mutex<VecDeque<oneshot::Receiver<()>>>>;

pub struct Ticket {
    seed: u32,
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

fn install_types(linker: &mut Linker<State>, stats: Arc<Mutex<Stats>>) -> wasmtime::Result<()> {
    let mut types = linker.instance(TYPES_INSTANCE)?;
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

fn install_source(
    linker: &mut Linker<State>,
    stats: Arc<Mutex<Stats>>,
    case: Case,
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

fn component_engine() -> Result<Engine> {
    let mut config = Config::new();
    config.wasm_component_model(true);
    config.wasm_component_model_map(true);
    config.wasm_component_model_async(true);
    config.wasm_component_model_more_async_builtins(true);
    config.concurrency_support(true);
    map_wasmtime(Engine::new(&config))
}

async fn run_scalar(component_path: &Path, case: ScalarCase) -> Result<()> {
    let engine = component_engine()?;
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
    let engine = component_engine()?;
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

async fn run_allocator_failure(component_path: &Path) -> Result<()> {
    let engine = component_engine()?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let stats = Arc::new(Mutex::new(Stats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    map_wasmtime(install_types(&mut linker, Arc::clone(&stats)))?;
    map_wasmtime(install_source(
        &mut linker,
        Arc::clone(&stats),
        Case::AllocatorFailure,
    ))?;
    map_wasmtime(install_sink(
        &mut linker,
        Arc::clone(&stats),
        Case::AllocatorFailure,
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
    let frame_allocator_safe =
        map_wasmtime(instance.get_typed_func::<(), (bool,)>(&mut store, "frame-allocator-safe"))?;
    let test_realloc_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-realloc-count"))?;
    let test_release_count =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-release-count"))?;
    let test_release_order =
        map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "test-release-order"))?;

    let (frame_allocator_safe,) =
        map_wasmtime(frame_allocator_safe.call_async(&mut store, ()).await)?;
    if !frame_allocator_safe {
        bail!("allocator-failure Component frame allocator reused a live frame");
    }

    let invocation = store
        .run_concurrent(async |accessor| produce.call_concurrent(&accessor, (0,)).await)
        .await;
    match invocation {
        Ok(Ok((Err(ErrorCode::InvalidMode),))) => {}
        Ok(Ok((result,))) => {
            let (requests,) = map_wasmtime(test_realloc_count.call_async(&mut store, ()).await)?;
            let (releases,) = map_wasmtime(test_release_count.call_async(&mut store, ()).await)?;
            let (release_order,) =
                map_wasmtime(test_release_order.call_async(&mut store, ()).await)?;
            bail!(
                "expected producer payload validation to reject the allocator span, got {result:?}; allocator-requests={requests} allocator-releases={releases} release-order=0x{release_order:x}"
            );
        }
        Ok(Err(error)) => bail!(
            "allocator-failure trapped before the producer returned its cleanup result: {error:#}"
        ),
        Err(error) => bail!("allocator-failure invocation failed: {error:#}"),
    }

    let (producer_allocations,) = map_wasmtime(allocation_count.call_async(&mut store, ()).await)?;

    let (producer_releases,) = map_wasmtime(release_count.call_async(&mut store, ()).await)?;
    let (allocator_requests,) = map_wasmtime(test_realloc_count.call_async(&mut store, ()).await)?;
    let (allocator_releases,) = map_wasmtime(test_release_count.call_async(&mut store, ()).await)?;
    let (release_order,) = map_wasmtime(test_release_order.call_async(&mut store, ()).await)?;
    let snapshot = stats
        .lock()
        .expect("recursive producer allocator-failure stats mutex poisoned");
    let table_empty = store.data().table.is_empty();
    let valid_prior_spans_released = allocator_requests == 3
        && allocator_releases == 2
        && release_order == 0x21
        && producer_allocations == 2
        && producer_releases == 2;
    if snapshot.source_calls != 1
        || snapshot.created != 1
        || snapshot.resource_drops != 1
        || snapshot.sink_calls != 0
        || !valid_prior_spans_released
        || !table_empty
    {
        bail!(
            "recursive producer allocator-failure mismatch source-calls={} resource-created={} resource-drops={} sink-calls={} producer-allocations={} producer-releases={} allocator-requests={} allocator-releases={} release-order=0x{:x} table-empty={}",
            snapshot.source_calls,
            snapshot.created,
            snapshot.resource_drops,
            snapshot.sink_calls,
            producer_allocations,
            producer_releases,
            allocator_requests,
            allocator_releases,
            release_order,
            table_empty,
        );
    }

    println!(
        "case=allocator-failure failure-surface=payload-span-validation result=Err(InvalidMode) source-calls={} resource-created={} resource-drops={} sink-calls={} producer-allocations={} producer-releases={} allocator-requests={} allocator-releases={} release-order=0x{:x} valid-prior-spans-released=true table-empty=true",
        snapshot.source_calls,
        snapshot.created,
        snapshot.resource_drops,
        snapshot.sink_calls,
        producer_allocations,
        producer_releases,
        allocator_requests,
        allocator_releases,
        release_order,
    );
    Ok(())
}

async fn run(component_path: &Path, case: Case) -> Result<()> {
    let engine = component_engine()?;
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
    map_wasmtime(install_types(&mut linker, Arc::clone(&stats)))?;
    map_wasmtime(install_source(&mut linker, Arc::clone(&stats), case))?;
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
            "tuple-list-empty" => {
                run_tuple_list(Path::new(&component_path), TupleListCase::Empty).await
            }
            "tuple-list-nonempty" => {
                run_tuple_list(Path::new(&component_path), TupleListCase::Nonempty).await
            }
            "allocator-failure" => run_allocator_failure(Path::new(&component_path)).await,
            _ => run(Path::new(&component_path), Case::parse(&case_name)?).await,
        }
    })
}
