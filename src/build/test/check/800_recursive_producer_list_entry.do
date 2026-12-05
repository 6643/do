make_entry = @host_func("do:recursive-producer-list-entry/source@0.1.0", "make-entry", (u32) -> ListEntry)
consume = @host_async_func("do:recursive-producer-list-entry@0.1.0", "consume-via-stream", (StreamWriter<ListEntry>) -> Result<nil, ProducerError>)
Ticket = @wasi_resource("do:recursive-producer-list-entry/source/ticket", { .id i64 })
ListEntry {
    .values [u32]
    .ticket Ticket
}
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    entry ListEntry = make_entry(mode)
    return Ok()
}
start() {}
