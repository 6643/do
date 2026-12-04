use anyhow::{Context, Result, bail};
use std::sync::{
    Arc,
    atomic::{AtomicU32, Ordering},
};
use wasmtime::component::{Component, Linker, Val};
use wasmtime::{Config, Engine, Store};

#[derive(Default)]
struct State;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Scenario {
    ExistingHostValues,
    EmptySpan,
    OutOfBoundsSpan,
}

fn map_wasmtime<T>(result: wasmtime::Result<T>) -> Result<T> {
    result.map_err(|error| anyhow::anyhow!("{error:#}"))
}

fn list_values(fields: &[(String, Val)], name: &str) -> Result<Vec<u32>> {
    let value = fields
        .iter()
        .find(|(field_name, _)| field_name == name)
        .map(|(_, value)| value)
        .with_context(|| format!("mixed text/two-u32-list lower field {name} is missing"))?;
    let values = match value {
        Val::List(values) => values,
        other => bail!("mixed text/two-u32-list lower field {name} was not a list: {other:?}"),
    };
    values
        .iter()
        .map(|value| match value {
            Val::U32(value) => Ok(*value),
            other => {
                bail!("mixed text/two-u32-list lower field {name} element was not u32: {other:?}")
            }
        })
        .collect()
}

fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let component_path = args.next().context(
        "usage: do-p3-gc-marshal-record-mixed-text-two-u32-lists-lower-host-runner <component> [empty-span|out-of-bounds-span]",
    )?;
    let scenario = match args.next().as_deref() {
        None => Scenario::ExistingHostValues,
        Some("empty-span") => Scenario::EmptySpan,
        Some("out-of-bounds-span") => Scenario::OutOfBoundsSpan,
        Some(other) => bail!("unknown runtime span scenario {other}"),
    };
    if args.next().is_some() {
        bail!("expected one component path");
    }

    let (expected_label, expected_first, expected_second): (&str, &[u32], &[u32]) = match scenario {
        Scenario::EmptySpan => ("", &[], &[]),
        Scenario::ExistingHostValues | Scenario::OutOfBoundsSpan => {
            ("hello", &[10, 20, 5], &[3, 4])
        }
    };

    let mut config = Config::new();
    config.wasm_component_model(true);
    config.wasm_gc(true);
    let engine = map_wasmtime(Engine::new(&config))?;
    let component = map_wasmtime(Component::from_file(&engine, &component_path))
        .with_context(|| format!("load component {component_path}"))?;
    let mut linker: Linker<State> = Linker::new(&engine);
    let mut api = map_wasmtime(
        linker.instance("demo:marshal-record-mixed-text-two-u32-lists-lower/api@1.0.0"),
    )?;
    let calls = Arc::new(AtomicU32::new(0));
    let callback_calls = Arc::clone(&calls);
    map_wasmtime(api.func_new("write", move |_store, _ty, params, results| {
        callback_calls.fetch_add(1, Ordering::SeqCst);
        if params.len() != 1 || !results.is_empty() {
            return Err(wasmtime::Error::msg(format!(
                "unexpected mixed text/two-u32-list lower signature params={params:?} results={results:?}"
            )));
        }
        let fields = match &params[0] {
            Val::Record(fields) => fields,
            other => return Err(wasmtime::Error::msg(format!(
                "mixed text/two-u32-list lower parameter was not a record: {other:?}"
            ))),
        };
        if fields.len() != 4 {
            return Err(wasmtime::Error::msg(format!(
                "expected four mixed text/two-u32-list lower fields, got {fields:?}"
            )));
        }
        let code = match fields.iter().find(|(name, _)| name == "code") {
            Some((_, Val::U32(value))) => *value,
            _ => return Err(wasmtime::Error::msg("mixed text/two-u32-list lower code was not u32")),
        };
        let label = match fields.iter().find(|(name, _)| name == "label") {
            Some((_, Val::String(value))) => value,
            _ => return Err(wasmtime::Error::msg(
                "mixed text/two-u32-list lower label was not string",
            )),
        };
        let first = list_values(fields, "first")
            .map_err(|error| wasmtime::Error::msg(error.to_string()))?;
        let second = list_values(fields, "second")
            .map_err(|error| wasmtime::Error::msg(error.to_string()))?;
        if code != 7
            || label != expected_label
            || first.as_slice() != expected_first
            || second.as_slice() != expected_second
        {
            return Err(wasmtime::Error::msg(format!(
                "unexpected mixed text/two-u32-list lower values code={code} label={label:?} first={first:?} second={second:?}"
            )));
        }
        Ok(())
    }))?;

    let mut store = Store::new(&engine, State);
    let instance = map_wasmtime(linker.instantiate(&mut store, &component))?;
    let run = map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "run"))?;
    let run_result = run.call(&mut store, ());
    let callback_count = calls.load(Ordering::SeqCst);

    match scenario {
        Scenario::ExistingHostValues => {
            let (cleanup,) = map_wasmtime(run_result)?;
            if cleanup != 51 || callback_count != 1 {
                bail!(
                    "expected cleanup=51 (alloc=3 free=3) and write-calls=1, got cleanup={cleanup} write-calls={callback_count}"
                );
            }
            println!(
                "GC mixed text/two-u32-list record lower host adapter passed code=7 label=hello first=[10, 20, 5] second=[3, 4] write-calls={callback_count} allocations=3 frees=3"
            );
        }
        Scenario::EmptySpan => {
            let (run_code,) = map_wasmtime(run_result)?;
            let stats = map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "stats"))?;
            let (encoded_stats,) = map_wasmtime(stats.call(&mut store, ()))?;
            if run_code != 0 || encoded_stats != 0 || callback_count != 1 {
                bail!(
                    "empty null span mismatch: run={run_code} stats={encoded_stats:#010x} write-calls={callback_count}"
                );
            }
            println!(
                "GC empty span null pointer/zero length host execution passed write-calls={callback_count} allocations=0 frees=0 memory-pages=0"
            );
        }
        Scenario::OutOfBoundsSpan => {
            let (run_stats,) = match run_result {
                Ok(stats) => stats,
                Err(error) => {
                    bail!(
                        "non-empty out-of-bounds span accessed memory before cleanup trace was returned: {error:#}"
                    );
                }
            };
            let stats = map_wasmtime(instance.get_typed_func::<(), (u32,)>(&mut store, "stats"))?;
            let (encoded_stats,) = map_wasmtime(stats.call(&mut store, ()))?;
            let allocation_requests = (encoded_stats >> 24) & 0x7f;
            let frees = (encoded_stats >> 16) & 0xff;
            let free_mask = (encoded_stats >> 12) & 0x0f;
            let free_order = encoded_stats & 0xff;
            let cleanup_guard_tripped = encoded_stats & 0x8000_0000 != 0;
            if run_stats != encoded_stats
                || !cleanup_guard_tripped
                || allocation_requests != 3
                || frees != 3
                || free_mask != 0b111
                || free_order != 0x39
                || callback_count != 0
            {
                bail!(
                    "out-of-bounds span cleanup mismatch: run-stats={run_stats:#010x} stats={encoded_stats:#010x} cleanup-guard={cleanup_guard_tripped} alloc-requests={allocation_requests} frees={frees} free-mask={free_mask:#x} free-order={free_order:#x} host-calls={callback_count}"
                );
            }
            println!(
                "GC out-of-bounds span cleanup passed alloc-requests={allocation_requests} frees={frees} free-order=[3, 2, 1] host-calls={callback_count} guard=tripped post-cleanup-trap=suppressed"
            );
        }
    }
    Ok(())
}
