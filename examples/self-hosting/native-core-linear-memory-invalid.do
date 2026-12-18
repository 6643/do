start() {
    initial_pages usize = @linear_memory_size_pages()
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(1)
    if grew {
        _ = @linear_memory_load_u8(65536)
    }
}
