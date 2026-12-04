make_value = @host_func("do:recursive-producer-scalar/source@0.1.0", "make-value", (u32) -> u32)
consume = @host_async_func("do:recursive-producer-scalar@0.1.0", "consume-via-stream", (StreamWriter<u32>) -> Result<nil, ProducerError>)
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value u32 = make_value(mode)
    return Ok()
}
start() {}
