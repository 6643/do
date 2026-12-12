probe_read = @host_func("do:record-resource-stream-nested-deep@0.1.0", "read-via-stream", () -> Tuple<Stream<ResourceEntry>, Future<Result<nil, ProbeError>>>)
Ticket = @wasi_resource("do:record-resource-stream-nested-deep/source/ticket", { .id i64 })

Level63Entry {
    .ticket Ticket
}

Level62Entry {
    .level63 Level63Entry
}

Level61Entry {
    .level62 Level62Entry
}

Level60Entry {
    .level61 Level61Entry
}

Level59Entry {
    .level60 Level60Entry
}

Level58Entry {
    .level59 Level59Entry
}

Level57Entry {
    .level58 Level58Entry
}

Level56Entry {
    .level57 Level57Entry
}

Level55Entry {
    .level56 Level56Entry
}

Level54Entry {
    .level55 Level55Entry
}

Level53Entry {
    .level54 Level54Entry
}

Level52Entry {
    .level53 Level53Entry
}

Level51Entry {
    .level52 Level52Entry
}

Level50Entry {
    .level51 Level51Entry
}

Level49Entry {
    .level50 Level50Entry
}

Level48Entry {
    .level49 Level49Entry
}

Level47Entry {
    .level48 Level48Entry
}

Level46Entry {
    .level47 Level47Entry
}

Level45Entry {
    .level46 Level46Entry
}

Level44Entry {
    .level45 Level45Entry
}

Level43Entry {
    .level44 Level44Entry
}

Level42Entry {
    .level43 Level43Entry
}

Level41Entry {
    .level42 Level42Entry
}

Level40Entry {
    .level41 Level41Entry
}

Level39Entry {
    .level40 Level40Entry
}

Level38Entry {
    .level39 Level39Entry
}

Level37Entry {
    .level38 Level38Entry
}

Level36Entry {
    .level37 Level37Entry
}

Level35Entry {
    .level36 Level36Entry
}

Level34Entry {
    .level35 Level35Entry
}

Level33Entry {
    .level34 Level34Entry
}

Level32Entry {
    .level33 Level33Entry
}

Level31Entry {
    .level32 Level32Entry
}

Level30Entry {
    .level31 Level31Entry
}

Level29Entry {
    .level30 Level30Entry
}

Level28Entry {
    .level29 Level29Entry
}

Level27Entry {
    .level28 Level28Entry
}

Level26Entry {
    .level27 Level27Entry
}

Level25Entry {
    .level26 Level26Entry
}

Level24Entry {
    .level25 Level25Entry
}

Level23Entry {
    .level24 Level24Entry
}

Level22Entry {
    .level23 Level23Entry
}

Level21Entry {
    .level22 Level22Entry
}

Level20Entry {
    .level21 Level21Entry
}

Level19Entry {
    .level20 Level20Entry
}

Level18Entry {
    .level19 Level19Entry
}

Level17Entry {
    .level18 Level18Entry
}

Level16Entry {
    .level17 Level17Entry
}

Level15Entry {
    .level16 Level16Entry
}

Level14Entry {
    .level15 Level15Entry
}

Level13Entry {
    .level14 Level14Entry
}

Level12Entry {
    .level13 Level13Entry
}

Level11Entry {
    .level12 Level12Entry
}

Level10Entry {
    .level11 Level11Entry
}

Level9Entry {
    .level10 Level10Entry
}

Level8Entry {
    .level9 Level9Entry
}

Level7Entry {
    .level8 Level8Entry
}

Level6Entry {
    .level7 Level7Entry
}

Level5Entry {
    .level6 Level6Entry
}

Level4Entry {
    .level5 Level5Entry
}

Level3Entry {
    .level4 Level4Entry
}

Level2Entry {
    .level3 Level3Entry
}

Level1Entry {
    .level2 Level2Entry
}

InnerEntry {
    .level1 Level1Entry
}

ResourceEntry {
    .inner InnerEntry
}

ProbeError error = Io | NoEntry

run() -> Result<nil, ProbeError> {
    handles Tuple<Stream<ResourceEntry>, Future<Result<nil, ProbeError>>> = probe_read()
    reader Stream<ResourceEntry> = @get(handles, 0)
    completion Future<Result<nil, ProbeError>> = @get(handles, 1)
    loop {
        pending Future<Result<ResourceEntry, nil>> = @next(reader)
        item Result<ResourceEntry, nil> = @await(pending)
        if @is(item, Ok) {
            entry ResourceEntry = item
            _ = entry
        } else {
            break
        }
    }
    completed Result<nil, ProbeError> = @await(completion)
    if @is(completed, Err) return completed
    return Ok()
}

start() {}
