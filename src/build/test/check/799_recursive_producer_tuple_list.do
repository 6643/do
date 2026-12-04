make_values = @host_func("do:recursive-producer-tuple-list/source@0.1.0", "make-values", (u32) -> Tuple<u64, [u32]>)
consume = @host_async_func("do:recursive-producer-tuple-list@0.1.0", "consume-via-stream", (StreamWriter<Tuple<u64, [u32]>>) -> Result<nil, ProducerError>)
ProducerError error = Io | Pipe | InvalidMode
produce(mode u32) -> Result<nil, ProducerError> {
    value Tuple<u64, [u32]> = make_values(mode)
    return Ok()
}
start() {}
