start() {
    initial_pages usize = @linear_memory_size_pages()
    failed_growth_old_pages usize = 0
    failed_growth_succeeded bool = true
    failed_growth_old_pages, failed_growth_succeeded = @linear_memory_grow(65537)
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(1)
    current_pages usize = @linear_memory_size_pages()

    @linear_memory_store_u8(65535, 173)
    @linear_memory_store_u32(64, 305419896)
    byte u8 = @linear_memory_load_u8(65535)
    word u32 = @linear_memory_load_u32(64)

    ok bool = @eq(initial_pages, 0)
    ok = @and(ok, @not(failed_growth_succeeded))
    ok = @and(ok, @eq(old_pages, 0))
    ok = @and(ok, grew)
    ok = @and(ok, @eq(current_pages, 1))
    ok = @and(ok, @eq(byte, 173))
    ok = @and(ok, @eq(word, 305419896))

    if @not(ok) {
        bad [i32] = .{}
        _ = @get(bad, 0)
    }
}
