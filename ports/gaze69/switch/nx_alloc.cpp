// A size-class allocator with per-thread caches in front of newlib's malloc (--wrap), for the
// Switch build only. Profiling the 3D scenes showed the GX and GL threads spending over half of
// their running time in _malloc_r, _free_r and the one lock newlib takes around them: the
// renderer allocates and frees a few objects per draw, on different threads, about a thousand
// draws a frame. Here a block of up to 256 KiB comes from the calling thread's own free list
// (no lock; lists trade batches with a per-class central list), carved from one arena reserved at
// start. Larger blocks, and everything before the arena exists, go to newlib as before.
#include <switch.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <malloc.h>
#include <reent.h>

extern "C" {
void* __real__malloc_r(struct _reent*, size_t);
void __real__free_r(struct _reent*, void*);
void* __real__calloc_r(struct _reent*, size_t, size_t);
void* __real__realloc_r(struct _reent*, void*, size_t);
void* __real__memalign_r(struct _reent*, size_t, size_t);
}

namespace {
constexpr std::size_t kArena = 512u << 20, kPage = 64u << 10, kPages = kArena / kPage;
constexpr unsigned kClasses = 56;
constexpr std::size_t kLargest = 256u << 10;

struct Central {
    Mutex lock;
    void* head;          // free blocks, linked through their first word
    char* bump;          // the rest of the class's newest span
    char* bump_end;
};
std::size_t class_size[kClasses];
unsigned class_batch[kClasses];
Central central[kClasses];
std::uint8_t page_class[kPages];   // class + 1 of the span a page belongs to
char* arena = nullptr;
std::atomic<std::size_t> arena_used{0};
std::atomic<bool> ready{false};
std::atomic<std::uint64_t> large_calls{0};

struct Cache {
    struct List { void* head; unsigned count; };
    List lists[kClasses];
    int in_real;   // inside newlib's allocator: its own calls back into malloc and free are its own
};
thread_local Cache cache;

inline unsigned class_of(std::size_t n) {
    if (n <= 256) return n ? unsigned((n + 15) / 16 - 1) : 0;
    const std::size_t m = n - 1;
    const unsigned high = 63 - unsigned(__builtin_clzll(m));
    return 16 + (high - 8) * 4 + unsigned((m >> (high - 2)) & 3);
}
inline bool ours(const void* p) {
    return std::size_t(static_cast<const char*>(p) - arena) < kArena && arena;
}
struct Real {
    Real() { ++cache.in_real; }
    ~Real() { --cache.in_real; }
};

// Blocks for a thread's empty list: from the central list, else carved from the class's span.
void* refill(unsigned c) {
    Central& shared = central[c];
    const std::size_t size = class_size[c];
    Cache::List& list = cache.lists[c];
    void* first = nullptr;
    unsigned got = 0;
    mutexLock(&shared.lock);
    while (got < class_batch[c] && shared.head) {
        void* block = shared.head;
        shared.head = *static_cast<void**>(block);
        *static_cast<void**>(block) = first;
        first = block;
        ++got;
    }
    while (got < class_batch[c]) {
        if (shared.bump == shared.bump_end) {
            const std::size_t span = size <= 16384 ? kPage : (size * 4 + kPage - 1) / kPage * kPage;
            const std::size_t at = arena_used.fetch_add(span);
            if (at + span > kArena) {
                arena_used.fetch_sub(span);
                break;
            }
            for (std::size_t page = at / kPage; page < (at + span) / kPage; ++page) page_class[page] = std::uint8_t(c + 1);
            shared.bump = arena + at;
            shared.bump_end = shared.bump + span / size * size;
        }
        void* block = shared.bump;
        shared.bump += size;
        *static_cast<void**>(block) = first;
        first = block;
        ++got;
    }
    mutexUnlock(&shared.lock);
    if (!first) return nullptr;
    list.head = *static_cast<void**>(first);
    list.count = got - 1;
    return first;
}

void* allocate(std::size_t n) {
    if (n <= kLargest) {
        const unsigned c = class_of(n);
        Cache::List& list = cache.lists[c];
        if (void* block = list.head) {
            list.head = *static_cast<void**>(block);
            --list.count;
            return block;
        }
        if (void* block = refill(c)) return block;
    }
    large_calls.fetch_add(1, std::memory_order_relaxed);
    Real real;
    return __real__malloc_r(_REENT, n);
}

void release(void* p) {
    const unsigned c = page_class[std::size_t(static_cast<char*>(p) - arena) / kPage] - 1u;
    Cache::List& list = cache.lists[c];
    *static_cast<void**>(p) = list.head;
    list.head = p;
    if (++list.count < class_batch[c] * 2) return;
    // Half of a full list goes back for the other threads: blocks are often freed by another
    // thread than the one that allocates them (GX records a draw, GL drops it).
    void* first = list.head;
    void* last = first;
    for (unsigned i = 1; i < class_batch[c]; ++i) last = *static_cast<void**>(last);
    list.head = *static_cast<void**>(last);
    list.count -= class_batch[c];
    Central& shared = central[c];
    mutexLock(&shared.lock);
    *static_cast<void**>(last) = shared.head;
    shared.head = first;
    mutexUnlock(&shared.lock);
}

void* aligned(std::size_t alignment, std::size_t n) {
    if (alignment <= 16) return allocate(n);
    // A power-of-two class is aligned to its size, up to a page.
    std::size_t size = 32;
    while (size < n || size < alignment) size <<= 1;
    if (alignment <= kPage && size <= kLargest && !(alignment & (alignment - 1))) {
        void* block = allocate(size);
        if (!(reinterpret_cast<std::uintptr_t>(block) & (alignment - 1))) return block;
        if (ours(block)) release(block);
        else { Real real; __real__free_r(_REENT, block); }
    }
    large_calls.fetch_add(1, std::memory_order_relaxed);
    Real real;
    return __real__memalign_r(_REENT, alignment, n);
}

void* resize(void* p, std::size_t n) {
    if (!p) return allocate(n);
    if (!ours(p)) {
        Real real;
        return __real__realloc_r(_REENT, p, n ? n : 1);
    }
    const std::size_t old = class_size[page_class[std::size_t(static_cast<char*>(p) - arena) / kPage] - 1u];
    if (n <= old && n * 2 > old) return p;
    void* q = allocate(n);
    if (!q) return nullptr;
    std::memcpy(q, p, n < old ? n : old);
    release(p);
    return q;
}

// After the thread pointer is set (nx_posix.cpp, priority 101): thread_local works from here on.
__attribute__((constructor(103))) void start_allocator() {
    for (unsigned c = 0; c < kClasses; ++c) {
        class_size[c] = c < 16 ? (c + 1) * 16 : std::size_t(5 + (c - 16) % 4) << (6 + (c - 16) / 4);
        const std::size_t batch = (64u << 10) / class_size[c];
        class_batch[c] = batch > 64 ? 64 : batch < 2 ? 2 : unsigned(batch);
    }
    arena = static_cast<char*>(__real__memalign_r(_REENT, kPage, kArena));
    if (arena) ready = true;
}
// Not inlined: next to the test of ready the compiler reads the thread-local first, and before the
// thread pointer is set (libnx's own start-up allocates) that read faults.
__attribute__((noinline)) bool inside_newlib() { return cache.in_real != 0; }
inline bool passthrough() {
    if (!ready.load(std::memory_order_acquire)) return true;
    return inside_newlib();
}
} // namespace

extern "C" {
void* __wrap__malloc_r(struct _reent* r, size_t n) { return passthrough() ? __real__malloc_r(r, n) : allocate(n); }
void __wrap__free_r(struct _reent* r, void* p) {
    if (!p) return;
    if (ours(p)) release(p);
    else __real__free_r(r, p);
}
void* __wrap__calloc_r(struct _reent* r, size_t count, size_t size) {
    if (passthrough()) return __real__calloc_r(r, count, size);
    std::size_t n = 0;
    if (__builtin_mul_overflow(count, size, &n)) return nullptr;
    void* p = allocate(n);
    if (p) std::memset(p, 0, n);
    return p;
}
void* __wrap__realloc_r(struct _reent* r, void* p, size_t n) { return passthrough() ? __real__realloc_r(r, p, n) : resize(p, n); }
void* __wrap__memalign_r(struct _reent* r, size_t alignment, size_t n) {
    return passthrough() ? __real__memalign_r(r, alignment, n) : aligned(alignment, n);
}
void* __wrap_malloc(size_t n) { return __wrap__malloc_r(_REENT, n); }
void __wrap_free(void* p) { __wrap__free_r(_REENT, p); }
void* __wrap_calloc(size_t count, size_t size) { return __wrap__calloc_r(_REENT, count, size); }
void* __wrap_realloc(void* p, size_t n) { return __wrap__realloc_r(_REENT, p, n); }
void* __wrap_memalign(size_t alignment, size_t n) { return __wrap__memalign_r(_REENT, alignment, n); }
void* __wrap_aligned_alloc(size_t alignment, size_t n) { return __wrap__memalign_r(_REENT, alignment, n); }

// For the log's 10 s report: the arena handed out so far and the calls that went to newlib.
void nx_alloc_report() {
    static std::uint64_t last = 0;
    const std::uint64_t now = large_calls.load(std::memory_order_relaxed);
    std::printf("alloc: %zu of %zu MiB of the arena in spans, %lu calls to newlib in the last 10 s\n", arena_used.load() >> 20,
                kArena >> 20, static_cast<unsigned long>(now - last));
    last = now;
}
}
