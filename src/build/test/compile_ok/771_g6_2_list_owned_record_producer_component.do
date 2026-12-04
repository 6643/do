make_entry = @host_func("do:g6-2-owned-record-list-producer/source@0.1.0", "make-entry", (u32) -> ListEntry)
consume = @host_async_func("do:g6-2-owned-record-list-producer@0.1.0", "consume-via-stream", (StreamWriter<ListEntry>) -> Result<nil, ProducerError>)
Ticket = @wasi_resource("do:g6-2-owned-record-list-producer/source/ticket", { .id i64 })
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
