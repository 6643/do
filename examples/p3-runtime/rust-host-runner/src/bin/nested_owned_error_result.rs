use anyhow::{Context, Result, bail};
use futures::channel::oneshot;
use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context as TaskContext, Poll};
use wasmtime::component::{AccessorTask, Component, Linker, Resource, ResourceTable, ResourceType};
use wasmtime::{Config, Engine, Store};

const HTTP_INSTANCE: &str = "do:resource-probe-owned-error-nested/http@0.1.0";

pub struct Request;
pub struct Response;
pub struct ErrorResource;

wasmtime::component::bindgen!({
    inline: r#"
        package probe:owned-error-nested-types@0.1.0;

        interface http {
          resource request {}
          resource response {}
          resource error-resource {}

          record response-envelope {
            values: list<u32>,
            response: own<response>,
          }

          send: async func(request: request) -> result<response-envelope, own<error-resource>>;
        }

        world owned-error-nested-result-types {
          import http;
        }
    "#,
    world: "owned-error-nested-result-types",
    imports: { default: async | trappable },
    exports: { default: async },
    with: {
        "probe:owned-error-nested-types/http.request": Request,
        "probe:owned-error-nested-types/http.response": Response,
        "probe:owned-error-nested-types/http.error-resource": ErrorResource,
    },
});

#[derive(Default)]
struct Stats {
    request_consumed: u32,
    response_created: u32,
    response_dropped: u32,
    error_created: u32,
    error_dropped: u32,
}

#[derive(Default)]
struct TaskStats {
    pending_polls: u32,
    external_wakes: u32,
    completions: u32,
    pending_drops: u32,
}

struct State {
    table: ResourceTable,
    stats: Stats,
}

struct PendingSend {
    stats: Arc<Mutex<TaskStats>>,
    completion: oneshot::Receiver<()>,
    pending_recorded: bool,
    completed: bool,
}

impl Future for PendingSend {
    type Output = wasmtime::Result<()>;

    fn poll(mut self: Pin<&mut Self>, cx: &mut TaskContext<'_>) -> Poll<Self::Output> {
        match Pin::new(&mut self.completion).poll(cx) {
            Poll::Pending => {
                if !self.pending_recorded {
                    self.pending_recorded = true;
                    self.stats
                        .lock()
                        .expect("nested resource task stats mutex poisoned")
                        .pending_polls += 1;
                }
                Poll::Pending
            }
            Poll::Ready(Ok(())) => {
                self.stats
                    .lock()
                    .expect("nested resource task stats mutex poisoned")
                    .completions += 1;
                self.completed = true;
                Poll::Ready(Ok(()))
            }
            Poll::Ready(Err(_)) => Poll::Ready(Err(wasmtime::Error::msg(
                "nested resource host wake dropped",
            ))),
        }
    }
}

impl Drop for PendingSend {
    fn drop(&mut self) {
        if !self.pending_recorded || self.completed {
            return;
        }
        self.stats
            .lock()
            .expect("nested resource task stats mutex poisoned")
            .pending_drops += 1;
    }
}

struct PendingForever {
    stats: Arc<Mutex<TaskStats>>,
}

impl Future for PendingForever {
    type Output = wasmtime::Result<()>;

    fn poll(self: Pin<&mut Self>, _cx: &mut TaskContext<'_>) -> Poll<Self::Output> {
        self.stats
            .lock()
            .expect("nested resource task stats mutex poisoned")
            .pending_polls += 1;
        Poll::Pending
    }
}

impl Drop for PendingForever {
    fn drop(&mut self) {
        self.stats
            .lock()
            .expect("nested resource task stats mutex poisoned")
            .pending_drops += 1;
    }
}

struct WaitForPending {
    stats: Arc<Mutex<TaskStats>>,
}

impl Future for WaitForPending {
    type Output = ();

    fn poll(self: Pin<&mut Self>, cx: &mut TaskContext<'_>) -> Poll<Self::Output> {
        if self
            .stats
            .lock()
            .expect("nested resource task stats mutex poisoned")
            .pending_polls
            != 0
        {
            return Poll::Ready(());
        }
        cx.waker().wake_by_ref();
        Poll::Pending
    }
}

struct HostWake {
    stats: Arc<Mutex<TaskStats>>,
    completion: oneshot::Sender<()>,
}

impl HostWake {
    fn task(self) -> impl for<'a> AccessorTask<'a, State> {
        async move |_accessor| {
            self.stats
                .lock()
                .expect("nested resource task stats mutex poisoned")
                .external_wakes += 1;
            let _ = self.completion.send(());
            Ok(())
        }
    }
}

fn map_wasmtime<T>(result: wasmtime::Result<T>) -> Result<T> {
    result.map_err(|error| anyhow::anyhow!("{error}"))
}

fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let component_path = args
        .next()
        .context("usage: do-p3-nested-owned-error-result-host-runner <component.wasm>")?;
    let mode = args.next().unwrap_or_else(|| "pending".into());
    futures::executor::block_on(run(Path::new(&component_path), mode))
}

async fn run(component_path: &Path, mode: String) -> Result<()> {
    if mode != "ready"
        && mode != "pending"
        && mode != "error"
        && mode != "empty"
        && mode != "early-drop"
        && mode != "repeat"
    {
        bail!("unsupported nested resource mode {mode}");
    }
    let error_mode = mode == "error";
    let repeat_mode = mode == "repeat";
    let ready_mode = mode == "ready" || mode == "empty" || repeat_mode;
    let early_drop_mode = mode == "early-drop";
    let empty_values = mode == "empty";
    let expected_values = if empty_values {
        Vec::new()
    } else {
        vec![7, 11, 13]
    };
    let mut config = Config::new();
    config.wasm_component_model(true);
    config.wasm_component_model_async(true);
    config.wasm_component_model_more_async_builtins(true);
    config.wasm_gc(true);
    config.concurrency_support(true);

    let engine = map_wasmtime(Engine::new(&config))?;
    let component = map_wasmtime(Component::from_file(&engine, component_path))
        .with_context(|| format!("load component {}", component_path.display()))?;
    let task_stats = Arc::new(Mutex::new(TaskStats::default()));
    let mut linker: Linker<State> = Linker::new(&engine);
    let mut http = map_wasmtime(linker.instance(HTTP_INSTANCE))?;
    map_wasmtime(http.resource(
        "request",
        ResourceType::host::<Request>(),
        |mut store, rep| {
            let state = store.data_mut();
            let _ = state.table.delete(Resource::<Request>::new_own(rep))?;
            Ok(())
        },
    ))?;
    map_wasmtime(http.resource(
        "response",
        ResourceType::host::<Response>(),
        |mut store, rep| {
            let state = store.data_mut();
            let _ = state.table.delete(Resource::<Response>::new_own(rep))?;
            state.stats.response_dropped += 1;
            Ok(())
        },
    ))?;
    map_wasmtime(http.resource(
        "error-resource",
        ResourceType::host::<ErrorResource>(),
        |mut store, rep| {
            let state = store.data_mut();
            let _ = state
                .table
                .delete(Resource::<ErrorResource>::new_own(rep))?;
            state.stats.error_dropped += 1;
            Ok(())
        },
    ))?;

    let send_task_stats = Arc::clone(&task_stats);
    map_wasmtime(http.func_wrap_concurrent(
        "send",
        move |accessor, (request,): (Resource<Request>,)| {
            let consumed = accessor.with(|mut access| {
                let state = access.data_mut();
                let _ = state.table.delete(request)?;
                state.stats.request_consumed += 1;
                Ok::<(), wasmtime::Error>(())
            });
            if let Err(error) = consumed {
                return Box::pin(async move { Err(error) });
            }
            if error_mode {
                return Box::pin(async move {
                    let error = accessor.with(|mut access| {
                        let state = access.data_mut();
                        let error = state.table.push(ErrorResource)?;
                        state.stats.error_created += 1;
                        Ok::<Resource<ErrorResource>, wasmtime::Error>(error)
                    })?;
                    Ok::<
                        (
                            std::result::Result<
                                probe::owned_error_nested_types::http::ResponseEnvelope,
                                Resource<ErrorResource>,
                            >,
                        ),
                        wasmtime::Error,
                    >((Err(error),))
                });
            }
            if ready_mode {
                return Box::pin(async move {
                    let response = accessor.with(|mut access| {
                        let state = access.data_mut();
                        let response = state.table.push(Response)?;
                        state.stats.response_created += 1;
                        Ok::<Resource<Response>, wasmtime::Error>(response)
                    })?;
                    let values = if empty_values {
                        Vec::new()
                    } else {
                        vec![7, 11, 13]
                    };
                    Ok::<
                        (
                            std::result::Result<
                                probe::owned_error_nested_types::http::ResponseEnvelope,
                                Resource<ErrorResource>,
                            >,
                        ),
                        wasmtime::Error,
                    >((Ok(
                        probe::owned_error_nested_types::http::ResponseEnvelope {
                            values,
                            response,
                        },
                    ),))
                });
            }
            if early_drop_mode {
                let pending = PendingForever {
                    stats: Arc::clone(&send_task_stats),
                };
                return Box::pin(async move {
                    pending.await?;
                    Err(wasmtime::Error::msg(
                        "pending nested host operation unexpectedly completed",
                    ))
                });
            }

            let (sender, completion) = oneshot::channel();
            let host_event = accessor.spawn(
                HostWake {
                    stats: Arc::clone(&send_task_stats),
                    completion: sender,
                }
                .task(),
            );
            let pending = PendingSend {
                stats: Arc::clone(&send_task_stats),
                completion,
                pending_recorded: false,
                completed: false,
            };
            Box::pin(async move {
                host_event?;
                pending.await?;
                let response = accessor.with(|mut access| {
                    let state = access.data_mut();
                    let response = state.table.push(Response)?;
                    state.stats.response_created += 1;
                    Ok::<Resource<Response>, wasmtime::Error>(response)
                })?;
                Ok::<
                    (
                        std::result::Result<
                            probe::owned_error_nested_types::http::ResponseEnvelope,
                            Resource<ErrorResource>,
                        >,
                    ),
                    wasmtime::Error,
                >((Ok(
                    probe::owned_error_nested_types::http::ResponseEnvelope {
                        values: if empty_values {
                            Vec::new()
                        } else {
                            vec![7, 11, 13]
                        },
                        response,
                    },
                ),))
            })
        },
    ))?;

    let mut store = Store::new(
        &engine,
        State {
            table: ResourceTable::new(),
            stats: Stats::default(),
        },
    );
    let instance = map_wasmtime(linker.instantiate_async(&mut store, &component).await)?;
    let run = map_wasmtime(instance.get_typed_func::<(Resource<Request>,), (
        std::result::Result<
            probe::owned_error_nested_types::http::ResponseEnvelope,
            Resource<ErrorResource>,
        >,
    )>(&mut store, "run"))?;

    if early_drop_mode {
        let request = store.data_mut().table.push(Request)?;
        let call =
            store.run_concurrent(async |accessor| run.call_concurrent(accessor, (request,)).await);
        match futures::future::select(
            Box::pin(call),
            Box::pin(WaitForPending {
                stats: Arc::clone(&task_stats),
            }),
        )
        .await
        {
            futures::future::Either::Left((_result, _wait)) => {
                bail!("early-drop mode completed before the pending host call was dropped");
            }
            futures::future::Either::Right((_ready, pending_call)) => drop(pending_call),
        }

        let stats = &store.data().stats;
        let request_consumed = stats.request_consumed;
        let response_created = stats.response_created;
        let response_dropped = stats.response_dropped;
        let error_created = stats.error_created;
        let error_dropped = stats.error_dropped;
        let table_empty = store.data().table.is_empty();
        drop(store);
        let task_stats = task_stats
            .lock()
            .expect("nested resource task stats mutex poisoned");
        if request_consumed != 1
            || response_created != 0
            || response_dropped != 0
            || error_created != 0
            || error_dropped != 0
            || task_stats.pending_drops != 1
            || task_stats.completions != 0
            || !table_empty
        {
            bail!(
                "unexpected early-drop counters: request-consumed={} response-created={} response-dropped={} error-created={} error-dropped={} pending-future-drops={} completions={} table-empty={}",
                request_consumed,
                response_created,
                response_dropped,
                error_created,
                error_dropped,
                task_stats.pending_drops,
                task_stats.completions,
                table_empty,
            );
        }
        println!("Rust P3 nested owned-error Result early-drop adapter passed");
        println!("request consumed=1");
        println!("pending future drops=1");
        println!("response create=0");
        println!("error-resource create=0");
        println!("table-empty=true");
        return Ok(());
    }

    let call_count = if repeat_mode { 2 } else { 1 };
    for call_index in 0..call_count {
        let request = store.data_mut().table.push(Request)?;
        let (result,) = map_wasmtime(map_wasmtime(
            store
                .run_concurrent(async |accessor| run.call_concurrent(accessor, (request,)).await)
                .await,
        )?)?;

        if error_mode {
            let error = match result {
                Ok(_) => bail!("expected Err(error-resource), got Ok(response-envelope)"),
                Err(error) => error,
            };
            let _ = store.data_mut().table.delete(error)?;
            store.data_mut().stats.error_dropped += 1;
        } else {
            let envelope = match result {
                Ok(envelope) => envelope,
                Err(_) => bail!("expected Ok(response-envelope), got Err(error-resource)"),
            };
            if envelope.values != expected_values {
                bail!(
                    "unexpected nested values {:?}, expected {:?}",
                    envelope.values,
                    expected_values
                );
            }
            let _ = store.data_mut().table.delete(envelope.response)?;
            store.data_mut().stats.response_dropped += 1;
        }

        if !store.data().table.is_empty() {
            bail!("nested resource call {call_index} left ResourceTable entries");
        }
    }

    let stats = &store.data().stats;
    let expected_response_count = if error_mode { 0 } else { call_count };
    let expected_error_count = if error_mode { call_count } else { 0 };
    if stats.request_consumed != call_count
        || stats.response_created != expected_response_count
        || stats.response_dropped != expected_response_count
        || stats.error_created != expected_error_count
        || stats.error_dropped != expected_error_count
        || !store.data().table.is_empty()
    {
        bail!(
            "unexpected nested resource counters: request-consumed={} response-created={} response-dropped={} error-created={} error-dropped={} table-empty={}",
            stats.request_consumed,
            stats.response_created,
            stats.response_dropped,
            stats.error_created,
            stats.error_dropped,
            store.data().table.is_empty(),
        );
    }

    let task_stats = task_stats
        .lock()
        .expect("nested resource task stats mutex poisoned");
    let expected_tasks = if mode == "pending" {
        (1, 1, 1)
    } else {
        (0, 0, 0)
    };
    if (
        task_stats.pending_polls,
        task_stats.external_wakes,
        task_stats.completions,
    ) != expected_tasks
    {
        bail!(
            "expected nested task stats {:?}, got ({}, {}, {})",
            expected_tasks,
            task_stats.pending_polls,
            task_stats.external_wakes,
            task_stats.completions,
        );
    }

    println!("Rust P3 nested owned-error Result {mode} adapter passed");
    println!("request consumed={}", stats.request_consumed);
    println!("response create={}", stats.response_created);
    println!("response drop={}", stats.response_dropped);
    println!("error-resource create={}", stats.error_created);
    println!("error-resource drop={}", stats.error_dropped);
    println!(
        "nested values={}",
        if empty_values { "empty" } else { "7,11,13" }
    );
    println!("table-empty=true");
    Ok(())
}
