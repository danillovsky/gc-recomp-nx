// POSIX pieces the runtime expects and Horizon lacks (see include/sys/mman.h and include/dlfcn.h).
#include <dlfcn.h>
#include <sys/mman.h>

#include <cerrno>
#include <glob.h>
#include <pthread.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <atomic>
#include <cstdio>
#include <string>
#include <algorithm>
#include <ctime>
#include <mutex>
#include <unordered_map>

namespace {
std::mutex lock;
std::unordered_map<void*, std::size_t>& blocks() {
    static std::unordered_map<void*, std::size_t> map;
    return map;
}
} // namespace

extern "C" void* mmap(void* address, size_t length, int, int flags, int fd, off_t) {
    // Only anonymous private memory anywhere: fixed or file mappings have no Horizon equivalent here.
    if ((flags & MAP_FIXED) || fd != -1 || !(flags & MAP_ANON) || address) return MAP_FAILED;
    const std::size_t size = (length + 0xFFF) & ~std::size_t{0xFFF};
    void* p = std::aligned_alloc(0x1000, size);
    if (!p) return MAP_FAILED;
    std::memset(p, 0, size);
    std::lock_guard<std::mutex> guard(lock);
    blocks()[p] = size;
    return p;
}

extern "C" int munmap(void* address, size_t) {
    std::lock_guard<std::mutex> guard(lock);
    auto it = blocks().find(address);
    if (it == blocks().end()) return -1;
    blocks().erase(it);
    std::free(address);
    return 0;
}

extern "C" int mprotect(void*, size_t, int) { return 0; }

// The runtime's replacements of guest functions, by the names translated code imports them with.
#define GAZE69_SYMBOLS(X) \
    X(hle_AuxFxEnter) X(hle_DrawPass) X(hle_FindEntryByKey) X(hle_MapCapture) X(hle_NameHashFind) \
    X(hle_NameParamGet) X(hle_Nop) X(hle_OSLoadContext) X(hle_OSNotifyLink) X(hle_OSNotifyUnlink) \
    X(hle_OSSaveContext) X(hle_PSMTXConcat) X(hle_PSVECAdd) X(hle_PSVECCrossProduct) X(hle_PSVECMag) \
    X(hle_PSVECNormalize) X(hle_PSVECScale) X(hle_PSVECSquareMag) X(hle_PSVECSubtract) X(hle_ReverbHiExp) \
    X(hle_ReverbJoin) X(hle_VecNormalizeSafe) X(hle_WriteMTXPS3x3from3x4) X(hle_WriteMTXPS4x3) X(hle_cosf) \
    X(hle_gclongjmp) X(hle_gcsetjmp) X(hle_sinf) X(wrap_CheckYay0) X(wrap_HeapAlloc) X(wrap_HeapCheck) \
    X(wrap_HeapFree) X(wrap_TraceAlloc)

#define GAZE69_DECLARE(name) extern "C" void name();
GAZE69_SYMBOLS(GAZE69_DECLARE)

namespace {
struct Symbol {
    const char* name;
    void (*address)();
};
#define GAZE69_ENTRY(name) {#name, &name},
const Symbol kSymbols[] = {GAZE69_SYMBOLS(GAZE69_ENTRY)};
} // namespace

extern "C" void* dlopen(const char*, int) { return nullptr; }
extern "C" int dlclose(void*) { return 0; }
extern "C" int dladdr(const void*, Dl_info*) { return 0; }
extern "C" void* dlsym(void* handle, const char* name) {
    if (handle != RTLD_DEFAULT || !name) return nullptr;
    for (const auto& s : kSymbols)
        if (!std::strcmp(s.name, name)) return reinterpret_cast<void*>(s.address);
    return nullptr;
}

// Positioned reads and writes: newlib on Horizon has lseek but no pread or pwrite. One lock
// serialises seek and transfer; the runtime's callers (disc image, memory card) read through
// these alone.
namespace {
std::mutex io_lock;
} // namespace
extern "C" ssize_t pread(int fd, void* buffer, size_t count, off_t offset) {
    std::lock_guard<std::mutex> guard(io_lock);
    if (lseek(fd, offset, SEEK_SET) < 0) return -1;
    return read(fd, buffer, count);
}
extern "C" ssize_t pwrite(int fd, const void* buffer, size_t count, off_t offset) {
    std::lock_guard<std::mutex> guard(io_lock);
    if (lseek(fd, offset, SEEK_SET) < 0) return -1;
    return write(fd, buffer, count);
}

// No POSIX signals on Horizon: handlers are accepted and never run.
extern "C" int sigaction(int, const struct sigaction*, struct sigaction* old) {
    if (old) *old = {};
    return 0;
}

// The calling thread's role (nx_place_thread), which names it in Starlet's wait statistics.
thread_local const char* thread_role_name = nullptr;
extern "C" int pthread_getname_np(pthread_t, char* name, size_t size) {
    if (name && size) std::snprintf(name, size, "%s", thread_role_name ? thread_role_name : "other");
    return 0;
}

// Only Linux sound diagnostics glob; on Horizon nothing matches.
extern "C" int glob(const char*, int, int (*)(const char*, int), glob_t* found) {
    if (found) *found = {};
    return GLOB_NOMATCH;
}
extern "C" void globfree(glob_t*) {}

// Thread pointer. Clang has no software thread pointer on AArch64: its code reads TPIDR_EL0 for
// every thread_local, while libnx and devkitA64's libstdc++ (GCC, -mtp=soft) keep the thread
// pointer behind __aarch64_read_tp and leave TPIDR_EL0 unset. Each thread copies the libnx
// value into TPIDR_EL0 (user-writable, and saved per thread by the kernel): the main thread
// before the program's constructors, every other thread at its start (threadCreate is wrapped:
// pthreads, SDL and mesa all create threads through it).
#include <switch.h>
extern "C" void* __aarch64_read_tp(void);
namespace {
inline void copy_thread_pointer() {
    void* tp = __aarch64_read_tp();
    __asm__ volatile("msr tpidr_el0, %0" ::"r"(tp));
}
__attribute__((constructor(101))) void main_thread_pointer() { copy_thread_pointer(); }
struct ThreadStart {
    ThreadFunc entry;
    void* argument;
};
void start_thread(void* p) {
    // First: delete reaches nx_alloc.cpp's per-thread cache, a thread_local.
    copy_thread_pointer();
    const ThreadStart start = *static_cast<ThreadStart*>(p);
    delete static_cast<ThreadStart*>(p);
    start.entry(start.argument);
}
// Cores. An application may run threads on cores 0 to 2 (core 3 belongs to the system), and a
// thread created with cpuid -2 lands on the process's default core, 0. libnx creates every
// pthread that way, at the lowest priority, so the GX and GL threads, mesa's and SDL's audio
// thread all shared core 0 with the main thread, which runs the game's code at a higher priority
// and rarely waits: they only ran in its gaps (slow frames, audio underruns). The main thread
// keeps core 0; every other thread may run on cores 1 and 2, starting on them in turn, and the
// kernel moves it to whichever is free.
std::atomic<unsigned> next_core{0};
std::atomic<bool> spread_threads{true};
constexpr u32 kWorkerCores = (1u << 1) | (1u << 2);
// Threads created so far: handles for the process CPU clock and the thread report below.
struct ThreadRecord {
    Handle handle;
    int core, priority;
    u64 ticks;   // at the last report
    const char* role = nullptr;   // from nx_place_thread
};
std::mutex threads_lock;
ThreadRecord threads[64];
unsigned thread_count = 0;

// Return addresses into the program's code on the calling thread's stack (each follows a bl or
// blr), as offsets from the module start: who created a thread, for the log.
extern "C" void _start(void);
unsigned stack_calls(u64 sp, u64 depth, u64* out, unsigned max) {
    const u64 base = reinterpret_cast<u64>(&_start);
    sp &= ~7ull;
    MemoryInfo text{}, stack{};
    u32 page = 0;
    if (R_FAILED(svcQueryMemory(&text, &page, base)) || R_FAILED(svcQueryMemory(&stack, &page, sp))) return 0;
    if (!(stack.perm & Perm_R)) return 0;
    const u64 text_end = text.addr + text.size, stack_end = std::min<u64>(sp + depth, stack.addr + stack.size);
    unsigned n = 0;
    for (u64 at = sp; at + 8 <= stack_end && n < max; at += 8) {
        const u64 v = *reinterpret_cast<const u64*>(at);
        if (v < base + 4 || v >= text_end || (v & 3)) continue;
        const u32 call = *reinterpret_cast<const u32*>(v - 4);
        if ((call & 0xFC000000u) == 0x94000000u || (call & 0xFFFFFC1Fu) == 0xD63F0000u) out[n++] = v - base;
    }
    return n;
}
unsigned creator(u64* out, unsigned max) {
    return stack_calls(reinterpret_cast<u64>(__builtin_frame_address(0)), 0x4000, out, max);
}
} // namespace
extern "C" void nx_spread_threads(bool on) { spread_threads = on; }
extern "C" Result __real_threadCreate(Thread* t, ThreadFunc entry, void* arg, void* stack_mem, size_t stack_sz, int prio, int cpuid);
extern "C" Result __wrap_threadCreate(Thread* t, ThreadFunc entry, void* arg, void* stack_mem, size_t stack_sz, int prio, int cpuid) {
    auto* start = new ThreadStart{entry, arg};
    const bool any_core = cpuid == -2 && spread_threads;
    if (any_core) cpuid = 1 + int(next_core++ % 2);
    const Result r = __real_threadCreate(t, start_thread, start, stack_mem, stack_sz, prio, cpuid);
    if (R_FAILED(r)) {
        delete start;
        return r;
    }
    if (any_core) svcSetThreadCoreMask(t->handle, cpuid, kWorkerCores);
    u64 from[8];
    const unsigned found = creator(from, 8);
    std::lock_guard<std::mutex> hold(threads_lock);
    const unsigned index = thread_count;
    if (thread_count < sizeof threads / sizeof *threads) threads[thread_count++] = {t->handle, cpuid, prio, 0};
    std::printf("thread %u: core %d%s prio 0x%x stack 0x%zx, from", index + 1, cpuid, any_core ? " (cores 1-2)" : "", prio, stack_sz);
    for (unsigned i = 0; i < found; ++i) std::printf(" %lx", static_cast<unsigned long>(from[i]));
    std::printf("\n");
    return r;
}

// Roles (starlet::ThreadRole, reported by each long-lived thread as it starts). The game's code
// keeps core 0 to itself at priority 0x2C; the GX thread (decoding the game's draws) and the GL
// thread (submitting them to Mesa) each get a core of their own, at the same priority, since
// together they fill more than one; the guest timer and the audio callback run little but must
// run on time, so they sit above the thread they share a core with; shader builders take the
// lowest priority on any core, so they only fill time the others leave.
extern "C" void nx_place_thread(int role) {
    struct Place { const char* name; int core; u32 mask; int priority; };
    static const Place places[] = {
        {"guest timer", 0, 1u << 0, 0x28},
        {"GX", 1, 1u << 1, 0x2C},
        {"GL", 2, 1u << 2, 0x2C},
        {"audio", 1, 1u << 1, 0x28},
        {"shader builder", 0, 0b111, 0x3B},
    };
    if (role < 1 || role > int(sizeof places / sizeof *places)) return;
    const Place& place = places[role - 1];
    thread_role_name = place.name;
    if (!spread_threads) {
        const Handle self = threadGetCurHandle();
        std::lock_guard<std::mutex> hold(threads_lock);
        for (unsigned i = 0; i < thread_count; ++i)
            if (threads[i].handle == self) threads[i].role = place.name;
        return;
    }
    const Result mask = svcSetThreadCoreMask(CUR_THREAD_HANDLE, place.core, place.mask);
    const Result priority = svcSetThreadPriority(CUR_THREAD_HANDLE, place.priority);
    const Handle self = threadGetCurHandle();
    std::lock_guard<std::mutex> hold(threads_lock);
    unsigned index = 0;
    while (index < thread_count && threads[index].handle != self) ++index;
    if (index < thread_count) threads[index].core = place.core, threads[index].priority = place.priority, threads[index].role = place.name;
    std::printf("thread %u: %s, core %d%s prio 0x%x%s\n", index + 1, place.name, place.core, place.mask == 0b111 ? " (any core)" : "",
                place.priority, R_FAILED(mask) || R_FAILED(priority) ? " (refused)" : "");
}

// CPU clocks. libnx answers CLOCK_MONOTONIC and CLOCK_REALTIME only, so the frontend's per-frame
// CPU times read whatever was on the stack. A thread's CPU time is its tick count from the kernel
// (InfoType_ThreadTickCount, any thread of this process); pthread_getcpuclockid for the calling
// thread returns a clock that names its handle; the process clock sums the main thread and the
// threads created since that are still alive.
namespace {
constexpr clockid_t kThreadClockTag = clockid_t(1) << 40;
bool thread_ticks(Handle handle, u64& ticks) {
    if (R_SUCCEEDED(svcGetInfo(&ticks, InfoType_ThreadTickCount, handle, ~0ull))) return true;
    return R_SUCCEEDED(svcGetInfo(&ticks, InfoType_ThreadTickCountDeprecated, handle, ~0ull));
}
void set_ns(timespec* t, u64 ns) {
    t->tv_sec = time_t(ns / 1000000000ull);
    t->tv_nsec = long(ns % 1000000000ull);
}
Handle main_thread_handle = INVALID_HANDLE;
__attribute__((constructor(102))) void remember_main_thread() { main_thread_handle = threadGetCurHandle(); }
} // namespace
extern "C" int __real_clock_gettime(clockid_t clock, timespec* t);
extern "C" int __wrap_clock_gettime(clockid_t clock, timespec* t) {
    u64 ticks = 0;
    if (clock == CLOCK_THREAD_CPUTIME_ID || (clock & kThreadClockTag)) {
        const Handle handle = clock == CLOCK_THREAD_CPUTIME_ID ? Handle(CUR_THREAD_HANDLE) : Handle(clock & 0xffffffffu);
        if (!thread_ticks(handle, ticks)) {
            errno = EINVAL;
            return -1;
        }
        set_ns(t, armTicksToNs(ticks));
        return 0;
    }
    if (clock == CLOCK_PROCESS_CPUTIME_ID) {
        u64 total = 0;
        if (thread_ticks(main_thread_handle, ticks)) total += ticks;
        std::lock_guard<std::mutex> hold(threads_lock);
        for (unsigned i = 0; i < thread_count; ++i)
            if (thread_ticks(threads[i].handle, ticks)) total += ticks;
        set_ns(t, armTicksToNs(total));
        return 0;
    }
    return __real_clock_gettime(clock, t);
}

// Watchdog and thread report. Every 10 s the log gets each thread's CPU time in that interval
// (main = the game's code). The game counts retraces through nx_note_retrace; after 15 s without
// one the log gets where every thread stands (nx_dump_threads), and after 30 s the process ends.
namespace {
std::atomic<u64> retraces{0};
std::atomic<bool> booted{false};
// Where a thread stands: pc and lr, then the return addresses on its stack (each follows a call;
// some are stale). Offsets from the module start; "@" marks an address outside it (translated
// code, the kernel's wait). The thread is paused only while its registers and stack are read, and
// nothing is printed meanwhile: it may hold the log's lock.
void dump_thread(const char* name, unsigned number, Handle handle) {
    const u64 base = reinterpret_cast<u64>(&_start);
    MemoryInfo text{};
    u32 page = 0;
    svcQueryMemory(&text, &page, base);
    ThreadContext context{};
    u64 calls[28];
    unsigned found = 0;
    if (R_FAILED(svcSetThreadActivity(handle, ThreadActivity_Paused))) return;
    const Result got = svcGetThreadContext3(&context, handle);
    if (R_SUCCEEDED(got)) found = stack_calls(context.sp, 0x10000, calls, sizeof calls / sizeof *calls);
    svcSetThreadActivity(handle, ThreadActivity_Runnable);
    if (R_FAILED(got)) return;
    const auto show = [&](const char* label, u64 address) {
        if (address >= base && address < text.addr + text.size) std::printf(" %s %lx", label, static_cast<unsigned long>(address - base));
        else std::printf(" %s @%lx", label, static_cast<unsigned long>(address));
    };
    if (number) std::printf("stack %u:", number);
    else std::printf("stack %s:", name);
    show("pc", context.pc.x);
    show("lr", context.lr);
    std::printf(" calls");
    for (unsigned i = 0; i < found; ++i) std::printf(" %lx", static_cast<unsigned long>(calls[i]));
    std::printf("\n");
}
void dump_threads() {
    Handle handles[64];
    unsigned count = 0;
    {
        std::lock_guard<std::mutex> hold(threads_lock);
        for (; count < thread_count; ++count) handles[count] = threads[count].handle;
    }
    const Handle self = threadGetCurHandle();
    dump_thread("main", 0, main_thread_handle);
    for (unsigned i = 0; i < count; ++i)
        if (handles[i] != self) dump_thread("", i + 1, handles[i]);
    std::fflush(stdout);
}
u64 main_ticks_last = 0;
void report_threads(u64 seconds) {
    u64 ticks = 0;
    std::printf("threads (CPU ms in the last %lu s): main", static_cast<unsigned long>(seconds));
    if (thread_ticks(main_thread_handle, ticks)) {
        std::printf(" %lu", static_cast<unsigned long>(armTicksToNs(ticks - main_ticks_last) / 1000000));
        main_ticks_last = ticks;
    }
    std::lock_guard<std::mutex> hold(threads_lock);
    for (unsigned i = 0; i < thread_count; ++i) {
        if (!thread_ticks(threads[i].handle, ticks)) continue;   // ended
        std::printf(", %u: %lu", i + 1, static_cast<unsigned long>(armTicksToNs(ticks - threads[i].ticks) / 1000000));
        threads[i].ticks = ticks;
    }
    std::printf(" (retraces %lu)\n", static_cast<unsigned long>(retraces.load()));
}
extern "C" void nx_alloc_report();
void watchdog(void*) {
    u64 last = 0, still = 0, tick = 0;
    for (;;) {
        svcSleepThread(1000000000ll);
        ++tick;
        const u64 now = retraces.load();
        still = booted && now == last ? still + 1 : 0;
        last = now;
        if (tick % 10 == 0) {
            report_threads(10);
            nx_alloc_report();
        }
        if (still == 15 || still == 20) {
            report_threads(tick % 10);
            std::printf("watchdog: no retrace for %lu s; where each thread stands:\n", static_cast<unsigned long>(still));
            dump_threads();
        }
        if (still == 30) {
            std::printf("watchdog: no retrace for 30 s, closing\n");
            std::fflush(stdout);
            svcExitProcess();
        }
    }
}
Thread watchdog_thread;

// Profiler ("profile = 1" in settings.ini): every 5 ms the game, GX and GL threads are paused for
// the instant it takes to read their registers and copy the top of their stacks. Every 10 s the
// log gets, per thread, the most sampled pcs and the most sampled return addresses found on the
// stack (a function's share including what it calls; some are stale), as module offsets for
// llvm-nm. "@" counts pcs outside the module: translated code or the kernel; "guest" lists the
// game functions (their GameCube addresses) those pcs were translated from.
struct Histogram {
    static constexpr unsigned slots = 8192;
    struct Slot { u64 key; u32 count; };
    Slot table[slots];
    void clear() { std::memset(table, 0, sizeof table); }
    void add(u64 key) {
        for (unsigned i = unsigned(key >> 2) % slots, n = 0; n < slots; i = (i + 1) % slots, ++n) {
            if (table[i].key == key) { ++table[i].count; return; }
            if (!table[i].key) { table[i] = {key, 1}; return; }
        }
    }
    // Appends to the line: the log is unbuffered, and each write to the card takes milliseconds
    // during which the other threads' log lines (and the card's other readers) wait.
    void print(const char* label, unsigned top, char* line, std::size_t size, std::size_t& used) {
        const auto put = [&](const char* format, unsigned long a, unsigned b) {
            if (used < size) used += std::min<std::size_t>(std::snprintf(line + used, size - used, format, a, b), size - used - 1);
        };
        if (used < size) used += std::min<std::size_t>(std::snprintf(line + used, size - used, " %s", label), size - used - 1);
        for (unsigned shown = 0; shown < top; ++shown) {
            Slot* best = nullptr;
            for (auto& slot : table)
                if (slot.count && (!best || slot.count > best->count)) best = &slot;
            if (!best) break;
            put(" %lx:%u", static_cast<unsigned long>(best->key), best->count);
            best->count = 0;
        }
    }
};
struct Profiled {
    const char* name;
    Handle handle;
    u32 samples, outside, waiting;
    Histogram pcs, calls, waits;   // waits: the stacks of samples inside the kernel's condition wait
    Histogram guest;               // pcs outside the module, by the game function translated there
};
Profiled profiled[3];
// Names the game function whose translation holds an address (0: none). Set by the port.
unsigned (*guest_function_at)(void*) = nullptr;
// While the thread is paused only its stack is read, in place: no lock it might hold is taken
// (no printf, no allocation).
void profile_sample(Profiled& p, u64 base, u64 text_end) {
    ThreadContext context{};
    u64 found[40];
    unsigned count = 0;
    const auto inside = [&](u64 v) { return v >= base + 4 && v < text_end && !(v & 3); };
    const auto note = [&](u64 v) {
        if (!inside(v) || count == sizeof found / sizeof *found) return;
        const u32 call = *reinterpret_cast<const u32*>(v - 4);
        if ((call & 0xFC000000u) != 0x94000000u && (call & 0xFFFFFC1Fu) != 0xD63F0000u) return;   // bl, blr
        for (unsigned i = 0; i < count; ++i)
            if (found[i] == v) return;
        found[count++] = v;
    };
    if (R_FAILED(svcSetThreadActivity(p.handle, ThreadActivity_Paused))) return;
    const Result got = svcGetThreadContext3(&context, p.handle);
    if (R_SUCCEEDED(got)) {
        MemoryInfo stack{};
        u32 page = 0;
        const u64 sp = context.sp & ~7ull;
        note(context.lr);
        if (R_SUCCEEDED(svcQueryMemory(&stack, &page, sp)) && (stack.perm & Perm_R)) {
            const u64 end = stack.addr + stack.size;
            // The frame records (x29 -> {caller's x29, return address}) give the real callers. Code
            // built without them (newlib, parts of mesa) leaves x29 alone or breaks the chain: then
            // every word of the stack's top 8 KiB that follows a call counts, stale ones included.
            unsigned frames = 0;
            for (u64 fp = context.fp; frames < 36; ++frames) {
                if (fp < sp || (fp & 7) || fp + 16 > end) break;
                const u64* record = reinterpret_cast<const u64*>(fp);
                note(record[1]);
                if (record[0] <= fp) break;
                fp = record[0];
            }
            if (frames < 3)
                for (u64 at = sp; at + 8 <= end && at < sp + 0x2000; at += 8) note(*reinterpret_cast<const u64*>(at));
        }
    }
    svcSetThreadActivity(p.handle, ThreadActivity_Runnable);
    if (R_FAILED(got)) return;
    ++p.samples;
    const u64 wait = reinterpret_cast<u64>(&svcWaitProcessWideKeyAtomic);
    const bool waiting = context.pc.x >= wait && context.pc.x < wait + 0x20;
    if (waiting) ++p.waiting;
    else if (inside(context.pc.x)) p.pcs.add((context.pc.x - base) & ~0x1Full);   // 8 instructions a bucket
    else {
        ++p.outside;
        // Asked after the thread runs again: the answer takes a lock the thread may hold.
        if (guest_function_at)
            if (const unsigned function = guest_function_at(reinterpret_cast<void*>(context.pc.x))) p.guest.add(function);
    }
    Histogram& calls = waiting ? p.waits : p.calls;
    for (unsigned i = 0; i < count; ++i) calls.add(found[i] - base);
}
void profiler(void*) {
    const u64 base = reinterpret_cast<u64>(&_start);
    MemoryInfo text{};
    u32 page = 0;
    svcQueryMemory(&text, &page, base);
    const u64 text_end = text.addr + text.size;
    for (auto& p : profiled) { p.pcs.clear(); p.calls.clear(); p.waits.clear(); p.guest.clear(); }
    profiled[0].name = "main"; profiled[1].name = "GX"; profiled[2].name = "GL";
    for (auto& p : profiled) p.handle = INVALID_HANDLE;
    profiled[0].handle = main_thread_handle;
    for (u64 tick = 1;; ++tick) {
        svcSleepThread(5000000ll);
        if (!booted) continue;
        for (auto& p : profiled) {
            if (p.handle == INVALID_HANDLE) {
                std::lock_guard<std::mutex> hold(threads_lock);
                for (unsigned i = 0; i < thread_count; ++i)
                    if (threads[i].role && !std::strcmp(threads[i].role, p.name)) p.handle = threads[i].handle;
            }
            if (p.handle != INVALID_HANDLE) profile_sample(p, base, text_end);
        }
        if (tick % 2000) continue;
        for (auto& p : profiled) {
            if (p.samples) {
                static char line[8192];
                std::size_t used = std::snprintf(line, sizeof line, "profile %s: %u samples, %u @, %u waiting;", p.name, p.samples, p.outside, p.waiting);
                p.pcs.print("pc", 150, line, sizeof line - 2, used);
                line[used++] = ';';
                p.calls.print("stack", 60, line, sizeof line - 2, used);
                line[used++] = ';';
                p.waits.print("waits", 24, line, sizeof line - 2, used);
                line[used++] = ';';
                p.guest.print("guest", 48, line, sizeof line - 2, used);
                line[used++] = '\n';
                std::fwrite(line, 1, used, stdout);
            }
            p.samples = p.outside = p.waiting = 0;
            p.pcs.clear();
            p.calls.clear();
            p.waits.clear();
            p.guest.clear();
        }
    }
}
Thread profiler_thread;
} // namespace
extern "C" void nx_profile_guest(unsigned (*lookup)(void*)) { guest_function_at = lookup; }
extern "C" void nx_start_profiler() {
    if (R_SUCCEEDED(threadCreate(&profiler_thread, profiler, nullptr, nullptr, 0x10000, 0x2B, 0)))
        threadStart(&profiler_thread);
}
// The console's boost mode (the one games use while loading): the CPU at 1785 MHz instead of
// 1020, with the GPU held at its lowest clock. 0 off, 1 on, 2 alternates every 20 s so that one
// log compares both (the "cpu boost:" lines mark the changes).
int boost_mode = 0;
bool boost_on = false;
u64 boost_changed = 0;
void set_boost(bool on) {
    boost_on = on;
    boost_changed = armGetSystemTick();
    const Result r = appletSetCpuBoostMode(on ? ApmCpuBoostMode_FastLoad : ApmCpuBoostMode_Normal);
    std::printf("cpu boost: %s (rc 0x%x) at retrace %lu\n", on ? "on" : "off", r, static_cast<unsigned long>(retraces.load()));
}
extern "C" void nx_set_boost(int mode) { boost_mode = mode; }
// Game thread, every retrace.
extern "C" void nx_note_retrace() {
    retraces.fetch_add(1, std::memory_order_relaxed);
    if (!boost_mode || !booted) return;
    if (boost_mode == 1) {
        if (!boost_on) set_boost(true);
    } else if (!boost_changed || armGetSystemTick() - boost_changed > 20 * armGetSystemTickFreq()) {
        set_boost(!boost_on);
    }
}
extern "C" void nx_note_booted() { booted = true; }
extern "C" void nx_start_watchdog() {
    thread_role_name = "game";   // called on the main thread
    // Core 0 at a priority above the game's, so a busy game thread cannot hold it off.
    if (R_SUCCEEDED(threadCreate(&watchdog_thread, watchdog, nullptr, nullptr, 0x10000, 0x2B, 0)))
        threadStart(&watchdog_thread);
}
extern "C" int __real_pthread_getcpuclockid(pthread_t thread, clockid_t* clock);
extern "C" int __wrap_pthread_getcpuclockid(pthread_t thread, clockid_t* clock) {
    if (!pthread_equal(thread, pthread_self())) return __real_pthread_getcpuclockid(thread, clock);
    *clock = kThreadClockTag | clockid_t(threadGetCurHandle());
    return 0;
}

// pthread_detach. libnx implements the thread hooks of devkitPro's newlib except detach, so
// pthread_detach returned ENOSYS and every std::thread::detach() threw std::system_error, which
// ended the program through std::terminate (Starlet's quit watcher is the first). Detaching only
// gives up the join: the thread's object and stack are released when the process ends. The
// detached threads here are services that live as long as the process.
extern "C" int __syscall_thread_detach(struct __pthread_t*) { return 0; }

// rename with POSIX semantics. Horizon's file system refuses to rename onto an existing file, and
// the runtime replaces files that way: the translation cache, Starlet's memory card files and its
// shader program cache write a temporary file and rename it over the old one. A regular file in
// the way is removed first (linked with --wrap=rename).
extern "C" int __real_rename(const char* from, const char* to);
extern "C" int __wrap_rename(const char* from, const char* to) {
    if (__real_rename(from, to) == 0) return 0;
    struct stat target {};
    if (stat(from, &target) != 0 || stat(to, &target) != 0 || !S_ISREG(target.st_mode) || unlink(to) != 0) return -1;
    return __real_rename(from, to);
}
