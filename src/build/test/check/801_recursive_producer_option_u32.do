make_value = @host_func("do:recursive-producer-option-u32/source@0.1.0", "make-value", (u32) -> u32 | nil)
consume = @host_async_func("do:recursive-producer-option-u32@0.1.0", "consume-via-stream", (StreamWriter<u32 | nil>) -> Result<nil, ProducerError>)
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value u32 | nil = make_value(mode)
    return Ok()
}
start() {}
