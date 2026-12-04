make_entry = @host_func("do:recursive-producer/source@0.1.0", "make-entry", (u32) -> Entry)
consume = @host_async_func("do:recursive-producer@0.1.0", "consume-via-stream", (StreamWriter<Entry>) -> Result<nil, ProducerError>)
Ticket = @wasi_resource("do:recursive-producer/source/ticket", { .id i64 })
Details {
    .pairs HashMap<u32, Tuple<u32, [u32]>>
}
Entry {
    .data Details
    .ticket Ticket
}
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    entry Entry = make_entry(mode)
    return Ok()
}
start() {}
