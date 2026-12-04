send = @host_async_func("do:resource-probe-owned-error-nested/http@0.1.0", "send", (HttpRequest) -> Result<ResponseEnvelope, HttpErrorResource>)

HttpRequest = @wasi_resource("do:resource-probe-owned-error-nested/http/request", { .id i64 })
HttpResponse = @wasi_resource("do:resource-probe-owned-error-nested/http/response", { .id i64 })
HttpErrorResource = @wasi_resource("do:resource-probe-owned-error-nested/http/error-resource", { .id i64 })

ResponseEnvelope {
    values [u32]
    response HttpResponse
}

run(request HttpRequest) -> Result<ResponseEnvelope, HttpErrorResource> {
    pending Future<Result<ResponseEnvelope, HttpErrorResource>> = send(request)
    return @await(pending)
}

start() {}
