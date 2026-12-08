make_values = @host_func("do:recursive-producer-option-list/source@0.1.0", "make-values", (u32) -> [u32] | nil)
consume = @host_async_func("do:recursive-producer-option-list@0.1.0", "consume-via-stream", (StreamWriter<[u32] | nil>) -> Result<nil, ProducerError>)
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value [u32] | nil = make_values(mode)
    return Ok()
}
start() {}
