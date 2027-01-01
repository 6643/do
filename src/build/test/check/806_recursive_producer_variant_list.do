make_event = @host_func("do:recursive-producer-variant-list/source@0.1.0", "make-event", (u32) -> Ticket | nil | [u32] | u32)
consume = @host_async_func("do:recursive-producer-variant-list@0.1.0", "consume-via-stream", (StreamWriter<Ticket | nil | [u32] | u32>) -> Result<nil, ProducerError>)
Ticket = @wasi_resource("do:recursive-producer-variant-list/source/ticket", { .id i64 })
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    event Ticket | nil | [u32] | u32 = make_event(mode)
    return Ok()
}
start() {}
