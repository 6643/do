use anyhow::{Context, Result, bail};
use std::alloc::{Layout, alloc_zeroed, dealloc};
use std::mem::size_of;
use std::ptr::{copy_nonoverlapping, write_bytes};
use std::sync::{Arc, Mutex};
use wasmtime::{LinearMemory, MemoryCreator, MemoryType};

pub(crate) const TEST_ALLOCATOR_MEMORY_BYTES: usize = 3 * 65_536;
pub(crate) const TEST_MEMORY_PAGE_BYTES: usize = 65_536;
const TEST_TRACE_WORD_COUNT: usize = 9;
const TEST_TRACE_BYTES: usize = TEST_TRACE_WORD_COUNT * size_of::<u32>();
const TEST_TRACE_MAGIC: u32 = 0x5250_5244;

#[derive(Clone, Copy, Debug)]
struct TrackedMemory {
    initial_size: usize,
    byte_size: usize,
    byte_capacity: usize,
    pointer: usize,
}

#[derive(Clone)]
pub(crate) struct TestMemoryCreator {
    memories: Arc<Mutex<Vec<TrackedMemory>>>,
}

struct TestLinearMemory {
    memories: Arc<Mutex<Vec<TrackedMemory>>>,
    memory_index: usize,
    byte_size: usize,
    byte_capacity: usize,
    maximum: Option<usize>,
    pointer: usize,
    layout: Layout,
}

#[derive(Debug)]
pub(crate) struct TestAllocatorMemoryTrace {
    pub(crate) allocation_count: u32,
    pub(crate) release_count: u32,
    pub(crate) release_order: u32,
    pub(crate) pointers: [u32; 3],
    pub(crate) source_return_count: u32,
    pub(crate) seed_pointer: u32,
}

impl Default for TestMemoryCreator {
    fn default() -> Self {
        Self {
            memories: Arc::new(Mutex::new(Vec::new())),
        }
    }
}

impl TestMemoryCreator {
    pub(crate) fn read_allocator_trace(&self) -> Result<TestAllocatorMemoryTrace> {
        let memories = self
            .memories
            .lock()
            .map_err(|_| anyhow::anyhow!("test memory trace mutex poisoned"))?;
        let matching_memories = memories
            .iter()
            .filter(|memory| memory.initial_size == TEST_ALLOCATOR_MEMORY_BYTES)
            .copied()
            .collect::<Vec<_>>();
        if matching_memories.len() != 1 {
            bail!(
                "expected one three-page test memory, found {} memories={memories:?}",
                matching_memories.len()
            );
        }
        let memory = matching_memories[0];
        if memory.pointer == 0
            || memory.byte_size < TEST_TRACE_BYTES
            || memory.byte_capacity < memory.byte_size
            || memory.byte_size > isize::MAX as usize
            || memory.pointer % TEST_MEMORY_PAGE_BYTES != 0
        {
            bail!("test memory trace area is unavailable: {memory:?}");
        }

        let trace_start = memory.byte_size - TEST_TRACE_BYTES;
        // SAFETY: the Store owns this memory and the invocation has returned. Holding the memory
        // record lock prevents growth or drop while the trace bytes are read. No guest task can
        // mutate the memory after the invocation returns.
        let bytes =
            unsafe { std::slice::from_raw_parts(memory.pointer as *const u8, memory.byte_size) };
        let allocation_count = read_memory_word(bytes, trace_start)?;
        let release_count = read_memory_word(bytes, trace_start + size_of::<u32>())?;
        let release_order = read_memory_word(bytes, trace_start + 2 * size_of::<u32>())?;
        let pointers = [
            read_memory_word(bytes, trace_start + 3 * size_of::<u32>())?,
            read_memory_word(bytes, trace_start + 4 * size_of::<u32>())?,
            read_memory_word(bytes, trace_start + 5 * size_of::<u32>())?,
        ];
        let source_return_count = read_memory_word(bytes, trace_start + 6 * size_of::<u32>())?;
        let seed_pointer = read_memory_word(bytes, trace_start + 7 * size_of::<u32>())?;
        let trace_magic = read_memory_word(bytes, trace_start + 8 * size_of::<u32>())?;
        if trace_magic != TEST_TRACE_MAGIC {
            bail!(
                "test allocator memory trace marker mismatch expected=0x{TEST_TRACE_MAGIC:x} actual=0x{trace_magic:x} memory={memory:?}"
            );
        }
        if allocation_count > 3 || release_count > 3 {
            bail!(
                "test allocator memory trace count is out of range allocations={allocation_count} releases={release_count}"
            );
        }
        drop(memories);

        Ok(TestAllocatorMemoryTrace {
            allocation_count,
            release_count,
            release_order,
            pointers,
            source_return_count,
            seed_pointer,
        })
    }

    fn record_memory(&self, memory: TrackedMemory) -> std::result::Result<usize, String> {
        let mut memories = self
            .memories
            .lock()
            .map_err(|_| "test memory trace mutex poisoned".to_owned())?;
        let index = memories.len();
        memories.push(memory);
        Ok(index)
    }
}

fn read_memory_word(bytes: &[u8], offset: usize) -> Result<u32> {
    let end = offset
        .checked_add(size_of::<u32>())
        .context("test memory trace offset overflowed")?;
    let word = bytes
        .get(offset..end)
        .context("test memory trace word is outside the accessible memory")?;
    let word: [u8; 4] = word
        .try_into()
        .map_err(|_| anyhow::anyhow!("test memory trace word has an invalid size"))?;
    Ok(u32::from_le_bytes(word))
}

fn allocate_test_memory(byte_size: usize) -> std::result::Result<(usize, Layout), String> {
    if byte_size % TEST_MEMORY_PAGE_BYTES != 0 {
        return Err(format!(
            "test linear memory size is not page-aligned: {byte_size}"
        ));
    }
    let allocation_size = byte_size.max(TEST_MEMORY_PAGE_BYTES);
    let layout = Layout::from_size_align(allocation_size, TEST_MEMORY_PAGE_BYTES)
        .map_err(|error| format!("invalid test memory layout: {error}"))?;
    let pointer = unsafe { alloc_zeroed(layout) };
    if pointer.is_null() {
        return Err(format!(
            "unable to allocate {allocation_size} bytes for test memory"
        ));
    }
    Ok((pointer as usize, layout))
}

// SAFETY: this creator accepts only unshared wasm32 memories with 64-KiB pages. Allocations are
// zeroed, page-aligned, and paired with an Engine that requests no guard region, so Wasmtime
// retains explicit bounds checks. Growth zero-fills new bytes and may relocate because the Engine
// enables memory movement.
unsafe impl MemoryCreator for TestMemoryCreator {
    fn new_memory(
        &self,
        ty: MemoryType,
        minimum: usize,
        maximum: Option<usize>,
        reserved_size_in_bytes: Option<usize>,
        guard_size_in_bytes: usize,
    ) -> std::result::Result<Box<dyn LinearMemory>, String> {
        if ty.is_shared() || ty.is_64() || ty.page_size() != TEST_MEMORY_PAGE_BYTES as u64 {
            return Err(
                "test memory creator only supports unshared wasm32 memories with 64-KiB pages"
                    .to_owned(),
            );
        }
        if guard_size_in_bytes != 0 {
            return Err(format!(
                "test memory creator requires a zero guard region, got {guard_size_in_bytes}"
            ));
        }
        if minimum % TEST_MEMORY_PAGE_BYTES != 0 {
            return Err(format!(
                "test linear memory minimum is not page-aligned: {minimum}"
            ));
        }
        if maximum.is_some_and(|maximum| minimum > maximum) {
            return Err("test memory minimum exceeds its maximum".to_owned());
        }
        if reserved_size_in_bytes.is_some() && maximum.is_none() {
            return Err("test memory reservation requires a finite maximum".to_owned());
        }
        let byte_capacity = reserved_size_in_bytes.unwrap_or(minimum).max(minimum);
        if maximum.is_some_and(|maximum| byte_capacity > maximum) {
            return Err("test memory reservation exceeds its maximum".to_owned());
        }
        if reserved_size_in_bytes.is_some()
            && maximum.is_some_and(|maximum| byte_capacity < maximum)
        {
            return Err("test memory reservation cannot hold its maximum".to_owned());
        }
        let (pointer, layout) = allocate_test_memory(byte_capacity)?;
        let memory = TrackedMemory {
            initial_size: minimum,
            byte_size: minimum,
            byte_capacity,
            pointer,
        };
        let memory_index = match self.record_memory(memory) {
            Ok(memory_index) => memory_index,
            Err(error) => {
                unsafe {
                    dealloc(pointer as *mut u8, layout);
                }
                return Err(error);
            }
        };
        Ok(Box::new(TestLinearMemory {
            memories: Arc::clone(&self.memories),
            memory_index,
            byte_size: minimum,
            byte_capacity,
            maximum,
            pointer,
            layout,
        }))
    }
}

// SAFETY: the allocation remains valid until this object is dropped. It is zero-initialized,
// page-aligned, and only grows through `grow_to`, which updates its tracked base pointer.
unsafe impl LinearMemory for TestLinearMemory {
    fn byte_size(&self) -> usize {
        self.byte_size
    }

    fn byte_capacity(&self) -> usize {
        self.byte_capacity
    }

    fn grow_to(&mut self, new_size: usize) -> wasmtime::Result<()> {
        if new_size < self.byte_size || self.maximum.is_some_and(|maximum| new_size > maximum) {
            return Err(wasmtime::Error::msg(format!(
                "test memory cannot grow from {} to {new_size} bytes",
                self.byte_size
            )));
        }
        if new_size == self.byte_size {
            return Ok(());
        }
        if new_size % TEST_MEMORY_PAGE_BYTES != 0 {
            return Err(wasmtime::Error::msg(format!(
                "test memory growth is not page-aligned: {new_size}"
            )));
        }

        let mut memories = self
            .memories
            .lock()
            .map_err(|_| wasmtime::Error::msg("test memory trace mutex poisoned"))?;
        let memory = memories
            .get_mut(self.memory_index)
            .ok_or_else(|| wasmtime::Error::msg("test memory record disappeared"))?;
        if new_size > self.byte_capacity {
            let (pointer, layout) = allocate_test_memory(new_size).map_err(wasmtime::Error::msg)?;
            let old_pointer = self.pointer;
            let old_layout = self.layout;
            unsafe {
                copy_nonoverlapping(old_pointer as *const u8, pointer as *mut u8, self.byte_size);
            }
            self.pointer = pointer;
            self.layout = layout;
            self.byte_capacity = new_size;
            self.byte_size = new_size;
            memory.byte_size = self.byte_size;
            memory.byte_capacity = self.byte_capacity;
            memory.pointer = self.pointer;
            unsafe {
                dealloc(old_pointer as *mut u8, old_layout);
            }
        } else {
            unsafe {
                write_bytes(
                    (self.pointer as *mut u8).add(self.byte_size),
                    0,
                    new_size - self.byte_size,
                );
            }
            self.byte_size = new_size;
            memory.byte_size = self.byte_size;
        }
        Ok(())
    }

    fn as_ptr(&self) -> *mut u8 {
        self.pointer as *mut u8
    }
}

impl Drop for TestLinearMemory {
    fn drop(&mut self) {
        if let Ok(mut memories) = self.memories.lock()
            && let Some(memory) = memories.get_mut(self.memory_index)
        {
            memory.byte_size = 0;
            memory.byte_capacity = 0;
            memory.pointer = 0;
        }
        unsafe {
            dealloc(self.pointer as *mut u8, self.layout);
        }
    }
}
