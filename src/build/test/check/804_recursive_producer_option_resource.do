make_ticket = @host_func("do:recursive-producer-option-resource/source@0.1.0", "make-ticket", (u32) -> Ticket | nil)
consume = @host_async_func("do:recursive-producer-option-resource@0.1.0", "consume-via-stream", (StreamWriter<Ticket | nil>) -> Result<nil, ProducerError>)
Ticket = @wasi_resource("do:recursive-producer-option-resource/source/ticket", { .id i64 })
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value Ticket | nil = make_ticket(mode)
    return Ok()
}
start() {}
