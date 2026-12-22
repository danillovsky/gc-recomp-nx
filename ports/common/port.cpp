// Runner shared by the ports, on macOS and on Nintendo Switch (Horizon homebrew).
//
// The game's PowerPC code is translated to ARM64 from the player's disc at first launch, with
// the port's configuration file. The gekko-recomp SDL2/GLES frontend runs it. On the Switch
// everything lives in sdmc:/switch/<folder>/: the disc image (the first .rvz, .iso or .gcm
// there), the configuration, controls.ini (the controller layout), settings.ini, and the saves/,
// cache/ and log.txt the runner writes.
//
// This is the runner of ports/gaze69/main.cpp with the game's names as parameters; that port
// still carries its own copy.
#include "port.hpp"

#include "gcrt/runtime.hpp"
#include "gcrt/sampler.hpp"
#include "starlet/gx/state.hpp"
#include "starlet/thread_role.hpp"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <vector>
#include <sys/stat.h>

#ifdef __SWITCH__
#include <switch.h>

#include <dirent.h>
#include <fcntl.h>
#include <sys/iosupport.h>
#include <unistd.h>
#endif

namespace {
const port::Game* current = nullptr;
}

#ifdef __SWITCH__
// The Switch layer (ports/gaze69/switch/nx_posix.cpp).
extern "C" void _start(void);
extern "C" void nx_spread_threads(bool on);
extern "C" void nx_note_retrace();
extern "C" void nx_note_booted();
extern "C" void nx_start_watchdog();
extern "C" void nx_start_profiler();
extern "C" void nx_profile_guest(unsigned (*lookup)(void*));
extern "C" void nx_set_boost(int mode);
extern "C" void nx_place_thread(int role);

namespace {
// Startup diagnostics (log.txt): the heap bounds newlib's sbrk uses, seen before the program's
// constructors and at main, and whether clang's thread_local access (TPIDR_EL0) and libnx's thread
// pointer agree (port_tls_probe starts at 7 in .tdata).
extern "C" char* fake_heap_start;
extern "C" char* fake_heap_end;
extern "C" void* __aarch64_read_tp(void);
thread_local int port_tls_probe = 7;
char* early_heap_start = nullptr;
char* early_heap_end = nullptr;
__attribute__((constructor(101))) void record_early_heap() {
    early_heap_start = fake_heap_start;
    early_heap_end = fake_heap_end;
}
void log_startup() {
    void* tpidr = nullptr;
    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(tpidr));
    u64 heap_region = 0, heap_region_size = 0;
    svcGetInfo(&heap_region, InfoType_HeapRegionAddress, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&heap_region_size, InfoType_HeapRegionSize, CUR_PROCESS_HANDLE, 0);
    std::printf("startup: heap override %d addr %p size 0x%lx\n", envHasHeapOverride() ? 1 : 0, envGetHeapOverrideAddr(),
                static_cast<unsigned long>(envGetHeapOverrideSize()));
    std::printf("startup: fake heap early %p-%p, at main %p-%p\n", static_cast<void*>(early_heap_start),
                static_cast<void*>(early_heap_end), static_cast<void*>(fake_heap_start), static_cast<void*>(fake_heap_end));
    std::printf("startup: heap region 0x%lx size 0x%lx\n", static_cast<unsigned long>(heap_region),
                static_cast<unsigned long>(heap_region_size));
    std::printf("startup: libnx tp %p, TPIDR_EL0 %p, probe at %p = %d (expected 7)\n", __aarch64_read_tp(), tpidr,
                static_cast<void*>(&port_tls_probe), port_tls_probe);
    void* small = std::malloc(64);
    std::printf("startup: malloc(64) = %p\n", small);
    std::free(small);
    // The address space from the heap override on: state, permission and attributes per range.
    u64 at = reinterpret_cast<u64>(envGetHeapOverrideAddr());
    for (int i = 0; i < 24; ++i) {
        MemoryInfo info{};
        u32 page = 0;
        if (R_FAILED(svcQueryMemory(&info, &page, at))) break;
        std::printf("memory: %010lx-%010lx type 0x%02x perm %u attr 0x%x ipc %u dev %u\n", static_cast<unsigned long>(info.addr),
                    static_cast<unsigned long>(info.addr + info.size), static_cast<unsigned>(info.type & 0xFF),
                    static_cast<unsigned>(info.perm), static_cast<unsigned>(info.attr), static_cast<unsigned>(info.ipc_refcount),
                    static_cast<unsigned>(info.device_refcount));
        if (info.addr + info.size <= at) break;
        at = info.addr + info.size;
    }
    u64 total = 0, used = 0;
    svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
    std::printf("memory: total 0x%lx used 0x%lx\n", static_cast<unsigned long>(total), static_cast<unsigned long>(used));
}

// Standard output and error, from every thread, go to log.txt through one descriptor: Horizon's
// file system opens a file for writing once, so a second freopen of the log failed and left stderr
// closed (fatal messages and std::terminate's report vanished). libnx's console redirects the same
// way, through the devoptab entries of the standard streams.
int log_fd = -1;
Mutex log_mutex;
devoptab_t log_device;
ssize_t log_write(struct _reent*, void*, const char* text, size_t length) {
    mutexLock(&log_mutex);
    for (size_t done = 0; log_fd >= 0 && done < length;) {
        const ssize_t n = write(log_fd, text + done, length - done);
        if (n <= 0) break;
        done += static_cast<size_t>(n);
    }
    mutexUnlock(&log_mutex);
    return static_cast<ssize_t>(length);
}
void open_log(const char* path, bool keep) {
    log_fd = open(path, O_WRONLY | O_CREAT | (keep ? O_APPEND : O_TRUNC), 0644);
    if (log_fd >= 0 && keep) lseek(log_fd, 0, SEEK_END);
    log_device.name = "log";
    log_device.write_r = log_write;
    devoptab_list[STD_OUT] = &log_device;
    devoptab_list[STD_ERR] = &log_device;
    std::setvbuf(stdout, nullptr, _IONBF, 0);   // every line reaches the card even if the program dies
    std::setvbuf(stderr, nullptr, _IONBF, 0);
}

// As an application, the loader hands the program all of the process's memory as heap. Shared
// memory (the guest RAM views of memory_init) and the kernel's page tables come from what is left,
// a few MiB, so the end of the heap goes back to the system. sbrk reads fake_heap_end on each call.
void return_heap_tail() {
    constexpr u64 kGiveBack = 0x10000000;   // 256 MiB, a multiple of the 2 MiB heap granularity
    if (!envHasHeapOverride()) return;
    u64 region = 0;
    svcGetInfo(&region, InfoType_HeapRegionAddress, CUR_PROCESS_HANDLE, 0);
    const u64 end = reinterpret_cast<u64>(envGetHeapOverrideAddr()) + envGetHeapOverrideSize();
    const u64 size = end - region;
    if (size < 4 * kGiveBack || reinterpret_cast<u64>(fake_heap_start) + kGiveBack > end - kGiveBack) return;
    void* addr = nullptr;
    const Result rc = svcSetHeapSize(&addr, size - kGiveBack);
    if (R_SUCCEEDED(rc)) fake_heap_end = reinterpret_cast<char*>(end - kGiveBack);
    u64 total = 0, used = 0;
    svcGetInfo(&total, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
    std::printf("startup: heap 0x%lx -> 0x%lx (rc 0x%x), memory free 0x%lx\n", static_cast<unsigned long>(size),
                static_cast<unsigned long>(size - kGiveBack), rc, static_cast<unsigned long>(total - used));
}

bool disc_image(const char* name) {
    const char* dot = std::strrchr(name, '.');
    return dot && (!strcasecmp(dot, ".rvz") || !strcasecmp(dot, ".iso") || !strcasecmp(dot, ".gcm"));
}

std::string find_disc(const std::string& folder) {
    std::string found;
    if (DIR* dir = opendir(folder.c_str())) {
        while (dirent* e = readdir(dir))
            if (disc_image(e->d_name) && (found.empty() || std::strcmp(e->d_name, found.c_str()) < 0)) found = e->d_name;
        closedir(dir);
    }
    return found.empty() ? found : folder + "/" + found;
}

// "name = digit" in settings.ini; the fallback without the file or the line.
int setting_number(const std::string& path, const char* name, int fallback) {
    std::FILE* f = std::fopen(path.c_str(), "r");
    if (!f) return fallback;
    char line[256];
    int value = fallback;
    const size_t length = std::strlen(name);
    while (std::fgets(line, sizeof line, f)) {
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (std::strncmp(p, name, length) != 0) continue;
        p += length;
        if (*p != ' ' && *p != '\t' && *p != '=') continue;   // a longer name that starts the same
        while (*p == ' ' || *p == '\t' || *p == '=') ++p;
        if (*p >= '0' && *p <= '9') value = *p - '0';
    }
    std::fclose(f);
    return value;
}
bool setting(const std::string& path, const char* name, bool fallback) { return setting_number(path, name, fallback) != 0; }
} // namespace
#endif

namespace {

// The generic runner's frame height is learned from the game (GameInfo::learn_frame_height);
// "efb_height = N" (settings.ini on the Switch, GCNX_EFB_HEIGHT on a Mac) states it instead.
int frame_height(const char* text, int fallback) {
    const int value = text ? std::atoi(text) : 0;
    return value >= 240 && value <= 576 ? value : fallback;
}
#ifdef __SWITCH__
int frame_height_setting(const std::string& path, int fallback) {
    std::FILE* f = std::fopen(path.c_str(), "r");
    if (!f) return fallback;
    char line[256];
    int value = fallback;
    while (std::fgets(line, sizeof line, f)) {
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (std::strncmp(p, "efb_height", 10) != 0) continue;
        p += 10;
        while (*p == ' ' || *p == '\t' || *p == '=') ++p;
        value = frame_height(p, value);
    }
    std::fclose(f);
    return value;
}
#endif
} // namespace
#ifdef __SWITCH__

// Leaving the program ends the process. libnx would otherwise return to the loader, which starts
// the game again in the same process, where the first run's threads still hold heap pages.
extern "C" void __libnx_exit(int rc) {
    const char* name = current ? current->name : "port";
    std::printf("%s: exit %d\n", name, rc);
    // Who left: return addresses into the program's code on this thread's stack (each one follows a
    // bl or blr), as offsets from the module start, for llvm-symbolizer against the ELF.
    const u64 base = reinterpret_cast<u64>(&_start);
    MemoryInfo text{}, stack{};
    u32 page = 0;
    const u64 sp = reinterpret_cast<u64>(__builtin_frame_address(0));
    if (R_SUCCEEDED(svcQueryMemory(&text, &page, base)) && R_SUCCEEDED(svcQueryMemory(&stack, &page, sp))) {
        const u64 text_end = text.addr + text.size;
        const u64 stack_end = std::min<u64>(sp + 0x10000, stack.addr + stack.size);
        std::printf("%s: exit stack (module offsets):", name);
        int shown = 0;
        for (u64 at = sp; at + 8 <= stack_end && shown < 64; at += 8) {
            const u64 v = *reinterpret_cast<const u64*>(at);
            if (v < base + 4 || v >= text_end || (v & 3)) continue;
            const u32 call = *reinterpret_cast<const u32*>(v - 4);
            if ((call & 0xFC000000u) == 0x94000000u || (call & 0xFFFFFC1Fu) == 0xD63F0000u) {
                std::printf(" %lx", static_cast<unsigned long>(v - base));
                ++shown;
            }
        }
        std::printf("\n");
    }
    std::fflush(stdout);
    std::fflush(stderr);
    svcExitProcess();
}
#endif

namespace port {

int run(const Game& port_game, int argc, char** argv, const char* local_config) {
    current = &port_game;
    gcrt::GameInfo game = port_game.info;
    if (port_game.render_scale_max) setenv("GCRT_RENDER_SCALE_MAX_DEFAULT", port_game.render_scale_max, 1);
#ifdef __SWITCH__
    (void)local_config;
    // A port has its folder; the generic runner serves the folder its NRO was started from.
    std::string folder;
    if (port_game.folder) {
        folder = std::string("sdmc:/switch/") + port_game.folder;
    } else {
        const std::string self = argc > 0 && argv[0] ? argv[0] : "";
        const auto slash = self.find_last_of('/');
        folder = slash == std::string::npos ? "sdmc:/switch/gc-nx" : self.substr(0, slash);
    }
    const std::string settings = folder + "/settings.ini";
    // The log keeps earlier runs (one header per start) until it passes 512 KiB.
    const std::string log_path = folder + "/log.txt";
    struct stat log_stat{};
    const bool keep = stat(log_path.c_str(), &log_stat) == 0 && log_stat.st_size < 512 * 1024;
    open_log(log_path.c_str(), keep);
    std::fprintf(stderr, "startup: stderr reaches log.txt\n");
    std::printf("=== %s (%s) start (time %lu) ===\n", port_game.name, port_game.id ? port_game.id : "any disc",
                static_cast<unsigned long>(time(nullptr)));
    log_startup();
    return_heap_tail();
    appletSetCpuBoostMode(ApmCpuBoostMode_FastLoad);   // first launch translates the game's code
    const std::string disc = find_disc(folder);
    if (disc.empty()) {
        std::printf("%s: no .rvz, .iso or .gcm disc image in %s\n", port_game.name, folder.c_str());
        return 1;
    }
    static std::string config, controls;
    if (port_game.config) {
        config = folder + "/" + port_game.config;
    } else {
        // Optional for the generic runner: the functions a game needs listed by hand.
        struct stat config_stat{};
        config = folder + "/game.cfg";
        if (stat(config.c_str(), &config_stat) != 0) config.clear();
        std::printf("%s: %s\n", port_game.name, config.empty() ? "no game.cfg, functions are found in the executable" : "game.cfg found");
    }
    controls = folder + "/controls.ini";
    std::vector<std::string> args = {argc > 0 && argv[0] ? argv[0] : "runner", disc, folder + "/saves", folder + "/cache"};
    std::vector<char*> pointers;
    for (auto& a : args) pointers.push_back(a.data());
    pointers.push_back(nullptr);
    game.config = config.empty() ? nullptr : config.c_str();
    game.controls = controls.c_str();
    // A height the player states stands; otherwise the game's own is learned (learn_frame_height).
    if (!port_game.id) {
        if (const int stated = frame_height_setting(settings, 0)) {
            game.efb_height = stated;
            game.learn_frame_height = false;
        }
    }
    // The boost that speeds the first launch's translation also holds the GPU at its lowest
    // clock, so the game itself runs at the normal clocks.
    game.booting = [] {
        appletSetCpuBoostMode(ApmCpuBoostMode_Normal);
        nx_note_booted();
    };
    game.retrace = [](std::uint64_t) {
        nx_note_retrace();
        if (current->retrace) current->retrace();
    };
    // "wide_camera = 0": the 16:9 picture comes from the renderer widening projections alone
    // (objects near the sides can go missing where the game still culls for 4:3).
    if (port_game.widen_view && setting(settings, "wide_camera", true)) game.widen_view = port_game.widen_view;
    // Service threads on cores 1-2; "one_core = 1" in settings.ini keeps them all on core 0.
    const bool safe = setting(settings, "one_core", false);
    nx_spread_threads(!safe);
    std::printf("threads: service threads on %s\n", safe ? "core 0 (one_core = 1)" : "cores 1-2");
    nx_start_watchdog();
    // "profile = 1" in settings.ini samples the game, GX and GL threads into the log; on by
    // default while the ports are being optimised.
    if (setting(settings, "profile", true)) {
        nx_profile_guest([](void* address) -> unsigned { return gcrt::guest_function(address); });
        nx_start_profiler();
    }
    // "cpu_boost": 0 normal clocks (the default), 1 the console's boost mode during play (CPU at
    // 1785 MHz, GPU at its lowest clock), 2 alternates every 20 s to compare them in one log.
    nx_set_boost(static_cast<int>(setting_number(settings, "cpu_boost", 0)));
    // "cp_sync_break = 1": the FIFO breakpoint interrupt at the write that reaches it.
    if (setting(settings, "cp_sync_break", false)) setenv("GCRT_CP_SYNC_BREAK", "1", 1);
    // "cp_sync_counters = 0": a read of the CP's performance counters returns without waiting for
    // the GX thread.
    if (!setting(settings, "cp_sync_counters", true)) setenv("GCRT_CP_SYNC_COUNTERS", "0", 1);
    // "gx_copy_lists = 1": every display list called is copied before it is decoded.
    if (setting(settings, "gx_copy_lists", false)) setenv("GCRT_GX_COPY_LISTS", "1", 1);
    // "sync_stats = 1": Starlet's "syncstats:" lines, what each thread waited for and for how
    // long, every 10 s.
    if (setting(settings, "sync_stats", false)) setenv("STARLET_GX_SYNC_STATS", "1", 1);
    // The picture fills the Switch's 16:9 screen; settings.ini can turn it off ("widescreen = 0").
    game.widescreen = setting(settings, "widescreen", true);
    // Mesa here has no program binaries, and compiling on a second context beside the renderer's
    // hangs it: the listed shaders are compiled at start, behind the bar (prebuilt_shaders = 0
    // leaves every compile to the first draw; background_shaders = 1 tries the second context).
    game.prebuilt_shaders = setting(settings, "prebuilt_shaders", true);
    game.background_shaders = setting(settings, "background_shaders", false);
    starlet::set_thread_placement([](starlet::ThreadRole role) { nx_place_thread(int(role)); });
    const int status = gcrt::run_frontend(game, static_cast<int>(args.size()), pointers.data());
    appletSetCpuBoostMode(ApmCpuBoostMode_Normal);
    return status;
#else
    // GCNX_CONFIG and GCNX_CONTROLS let a copied folder carry its own files.
    const char* config = std::getenv("GCNX_CONFIG");
    game.config = config ? config : local_config;
    game.controls = std::getenv("GCNX_CONTROLS");
    // A height stated here stands; otherwise the game's own is learned (learn_frame_height).
    if (!port_game.id) {
        if (const int stated = frame_height(std::getenv("GCNX_EFB_HEIGHT"), 0)) {
            game.efb_height = stated;
            game.learn_frame_height = false;
        }
    }
    // Full screen fills the Mac's display (GCRT_WIDESCREEN=0: the console's 4:3).
    game.widescreen = true;
    game.widen_view = port_game.widen_view;
    game.retrace = [](std::uint64_t) {
        if (current->retrace) current->retrace();
    };
    return gcrt::run_frontend(game, argc, argv);
#endif
}

} // namespace port
