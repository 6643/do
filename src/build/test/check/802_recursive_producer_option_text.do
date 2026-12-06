make_value = @host_func("do:recursive-producer-option-text/source@0.1.0", "make-value", (u32) -> text | nil)
consume = @host_async_func("do:recursive-producer-option-text@0.1.0", "consume-via-stream", (StreamWriter<text | nil>) -> Result<nil, ProducerError>)
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value text | nil = make_value(mode)
    return Ok()
}
start() {}
