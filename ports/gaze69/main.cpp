// Runner for Harry Potter and the Prisoner of Azkaban (GAZE69, revision 0) on macOS and on
// Nintendo Switch (Horizon homebrew).
//
// The game's PowerPC code is translated to ARM64 from the player's disc at first launch,
// with the functions that discovery misses listed in gaze69.cfg. The gekko-recomp SDL2/GLES
// frontend runs it; see README.md for the macOS command line. On the Switch everything lives
// in sdmc:/switch/azkaban-nx/: the disc image (the first .rvz, .iso or .gcm there), gaze69.cfg,
// controls.ini (the controller layout), and the saves/, cache/ and log.txt the runner writes.
#include "gcrt/frontend.hpp"
#include "gcrt/runtime.hpp"
#include "gcrt/sampler.hpp"
#include "starlet/gx/state.hpp"
#include "starlet/thread_role.hpp"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <ctime>
#include <sys/stat.h>

#include <cstdio>

#ifdef __SWITCH__
#include <switch.h>

#include <dirent.h>
#include <fcntl.h>
#include <sys/iosupport.h>
#include <unistd.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#endif

namespace {
// ---- Widescreen by the game's own camera --------------------------------------------------
// The game builds its projections, and from them decides what is off screen, in one function
// (8004630c) from the camera's horizontal field of view and the display's aspect ratio. Widening
// the projection in the renderer alone shows the bands at the sides that the game has already
// left out: objects and rooms missing near the edges. So the port changes the three constants
// that function works from, and the game draws and culls for the wider screen itself:
//   - the aspect ratio the video device starts with (80362c84, kept in the device at +980);
//   - pi in "fov * pi / 360" of both projections (80362ca8 and 803615e0), scaled so that the
//     game's usual 87 degree view keeps its height and gains the width. Other fields of view
//     come out within a few percent of that.
// Each constant has that one reader. The code words checked first are those of GAZE69 revision 0;
// on any other executable nothing is written and the renderer widens as before.
namespace {
float wide_factor = 1.0f;   // 3/4 at 16:9
int wide_state = 0;         // 0 waiting for the game's code, 1 applied, -1 not this executable
unsigned wide_waited = 0;

bool wide_camera(float factor) {
    wide_factor = factor;
    return true;
}

// Game thread, every retrace.
void wide_camera_retrace() {
    constexpr std::uint32_t kAspect = 0x80362c84u, kPiDevice = 0x80362ca8u, kPiCamera = 0x803615e0u;
    constexpr std::uint32_t kFourThirds = 0x3faaaaabu, kPi = 0x40490fdbu, kDevicePointer = 0x804605a4u;
    if (wide_factor == 1.0f || wide_state < 0) return;
    float aspect = (4.0f / 3.0f) / wide_factor;
    std::uint32_t aspect_word;
    std::memcpy(&aspect_word, &aspect, 4);
    if (wide_state == 0) {
        const bool code = gcrt::read32(0x8004857cu) == 0xc02303d4u && gcrt::read32(0x80045facu) == 0xc0092c84u &&
                          gcrt::read32(0x80045fbcu) == 0xd01f03d4u && gcrt::read32(0x80046590u) == 0xc00b2ca8u &&
                          gcrt::read32(0x8002f8f8u) == 0xc00b15e0u;
        const bool data = gcrt::read32(kAspect) == kFourThirds && gcrt::read32(kPiDevice) == kPi && gcrt::read32(kPiCamera) == kPi;
        if (!code || !data) {
            // The executable is in memory by the first retrace; a little slack costs nothing.
            if (++wide_waited < 120) return;
            wide_state = -1;
            starlet::gx::set_projection_widening(wide_factor);
            gcrt::log("wide camera: not the expected executable, the renderer widens instead\n");
            return;
        }
        const double half = 43.5 * 3.14159265358979323846 / 180.0;   // half of the game's 87 degrees
        float pi = float(3.14159265358979323846 * std::atan(std::tan(half) / wide_factor) / half);
        std::uint32_t pi_word;
        std::memcpy(&pi_word, &pi, 4);
        gcrt::write32(kAspect, aspect_word);
        gcrt::write32(kPiDevice, pi_word);
        gcrt::write32(kPiCamera, pi_word);
        wide_state = 1;
        gcrt::log("wide camera: aspect %.4f, field of view scaled by %.4f\n", aspect, pi / 3.14159265f);
    }
    // A device made before the constant changed still holds 4:3.
    const std::uint32_t device = gcrt::read32(kDevicePointer);
    if ((device & 3) == 0 && device >= 0x80000000u && device < 0x81800000u - 984 && gcrt::read32(device + 980) == kFourThirds)
        gcrt::write32(device + 980, aspect_word);
}
} // namespace

gcrt::GameInfo game_info(const char* config) {
    gcrt::GameInfo game{};
    game.title = "Azkaban NX (GAZE69)";
    game.efb_height = 448;   // the 640x448 frame the game configures for its XFB
    game.config = config;
    // The game orbits its camera opposite to the stick, on both axes. The right stick turns
    // the view the way it is pushed; controls.ini brings the original back ("c_stick_x = normal").
    game.c_stick_flip_x = true;
    game.c_stick_flip_y = true;
    return game;
}

#ifdef __SWITCH__
constexpr const char* kFolder = "sdmc:/switch/azkaban-nx";

// Startup diagnostics (log.txt): the heap bounds newlib's sbrk uses, seen before the program's
// constructors and at main, and whether clang's thread_local access (TPIDR_EL0) and libnx's thread
// pointer agree (gaze69_tls_probe starts at 7 in .tdata).
extern "C" char* fake_heap_start;
extern "C" char* fake_heap_end;
extern "C" void* __aarch64_read_tp(void);
thread_local int gaze69_tls_probe = 7;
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
                static_cast<void*>(&gaze69_tls_probe), gaze69_tls_probe);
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
} // namespace

// Leaving the program ends the process. libnx would otherwise return to the loader, which starts
// the game again in the same process, where the first run's threads still hold heap pages.
extern "C" void _start(void);
extern "C" void nx_spread_threads(bool on);
extern "C" void nx_note_retrace();
extern "C" void nx_note_booted();
extern "C" void nx_start_watchdog();
extern "C" void nx_start_profiler();
extern "C" void nx_profile_guest(unsigned (*lookup)(void*));
extern "C" void nx_set_boost(int mode);
extern "C" void nx_place_thread(int role);
extern "C" void __libnx_exit(int rc) {
    std::printf("Azkaban NX: exit %d\n", rc);
    // Who left: return addresses into the program's code on this thread's stack (each one follows a
    // bl or blr), as offsets from the module start, for llvm-symbolizer against the ELF.
    const u64 base = reinterpret_cast<u64>(&_start);
    MemoryInfo text{}, stack{};
    u32 page = 0;
    const u64 sp = reinterpret_cast<u64>(__builtin_frame_address(0));
    if (R_SUCCEEDED(svcQueryMemory(&text, &page, base)) && R_SUCCEEDED(svcQueryMemory(&stack, &page, sp))) {
        const u64 text_end = text.addr + text.size;
        const u64 stack_end = std::min<u64>(sp + 0x10000, stack.addr + stack.size);
        std::printf("Azkaban NX: exit stack (module offsets):");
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
namespace {

bool disc_image(const char* name) {
    const char* dot = std::strrchr(name, '.');
    return dot && (!strcasecmp(dot, ".rvz") || !strcasecmp(dot, ".iso") || !strcasecmp(dot, ".gcm"));
}

std::string find_disc() {
    std::string found;
    if (DIR* dir = opendir(kFolder)) {
        while (dirent* e = readdir(dir))
            if (disc_image(e->d_name) && (found.empty() || std::strcmp(e->d_name, found.c_str()) < 0)) found = e->d_name;
        closedir(dir);
    }
    return found.empty() ? found : std::string(kFolder) + "/" + found;
}
#endif
} // namespace

#ifdef __SWITCH__
// "name = 0|1" lines; a missing file or line keeps fallback.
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
#endif

int main(int argc, char** argv) {
#ifdef __SWITCH__
    const std::string folder = kFolder;
    // The log keeps earlier runs (one header per start) until it passes 512 KiB.
    const std::string log_path = folder + "/log.txt";
    struct stat log_stat{};
    const bool keep = stat(log_path.c_str(), &log_stat) == 0 && log_stat.st_size < 512 * 1024;
    open_log(log_path.c_str(), keep);
    std::fprintf(stderr, "startup: stderr reaches log.txt\n");
    std::printf("=== Azkaban NX start (time %lu) ===\n", static_cast<unsigned long>(time(nullptr)));
    log_startup();
    return_heap_tail();
    appletSetCpuBoostMode(ApmCpuBoostMode_FastLoad);   // first launch translates the game's code
    const std::string disc = find_disc();
    if (disc.empty()) {
        std::printf("Azkaban NX: no .rvz, .iso or .gcm disc image in %s\n", kFolder);
        return 1;
    }
    static const std::string config = folder + "/gaze69.cfg";
    static const std::string controls = folder + "/controls.ini";
    std::vector<std::string> args = {argc > 0 ? argv[0] : "azkaban-nx", disc, folder + "/saves", folder + "/cache"};
    std::vector<char*> pointers;
    for (auto& a : args) pointers.push_back(a.data());
    pointers.push_back(nullptr);
    gcrt::GameInfo game = game_info(config.c_str());
    game.controls = controls.c_str();
    // The boost that speeds the first launch's translation also holds the GPU at its lowest
    // clock, so the game itself runs at the normal clocks.
    game.booting = [] {
        appletSetCpuBoostMode(ApmCpuBoostMode_Normal);
        nx_note_booted();
    };
    game.retrace = [](std::uint64_t) { nx_note_retrace(); wide_camera_retrace(); };
    // "wide_camera = 0": the 16:9 picture comes from the renderer widening projections alone, as
    // before (objects near the sides go missing, because the game still culls for 4:3).
    if (setting(folder + "/settings.ini", "wide_camera", true)) game.widen_view = wide_camera;
    // Service threads on cores 1-2; "one_core = 1" in settings.ini keeps them all on core 0. (The
    // cache/cores-safe* files of earlier builds are ignored: the hangs that wrote them had other
    // causes.)
    const bool safe = setting(folder + "/settings.ini", "one_core", false);
    nx_spread_threads(!safe);
    std::printf("threads: service threads on %s\n", safe ? "core 0 (one_core = 1)" : "cores 1-2");
    nx_start_watchdog();
    // "profile = 1" in settings.ini samples the game, GX and GL threads into the log; on by
    // default while the port is being optimised.
    if (setting(folder + "/settings.ini", "profile", true)) {
        nx_profile_guest([](void* address) -> unsigned { return gcrt::guest_function(address); });
        nx_start_profiler();
    }
    // "cpu_boost": 0 normal clocks (the default), 1 the console's boost mode during play (CPU at
    // 1785 MHz, GPU at its lowest clock), 2 alternates every 20 s to compare them in one log. On
    // the console the boost lost: with the GPU at that clock the GL thread took 45 to 105 ms a
    // frame instead of 8 to 16.
    nx_set_boost(static_cast<int>(setting_number(folder + "/settings.ini", "cpu_boost", 0)));
    // "cp_sync_break = 1": the FIFO breakpoint interrupt at the write that reaches it, as before
    // (the game then waits in its handler for the whole of the GX thread's frame).
    if (setting(folder + "/settings.ini", "cp_sync_break", false)) setenv("GCRT_CP_SYNC_BREAK", "1", 1);
    // "cp_sync_counters = 0": a read of the CP's performance counters returns without waiting for
    // the GX thread (the game reads them at the end of every frame). Faster by under 1 fps, and it
    // showed black walls on the Switch, so the wait is the default.
    if (!setting(folder + "/settings.ini", "cp_sync_counters", true)) setenv("GCRT_CP_SYNC_COUNTERS", "0", 1);
    // "gx_copy_lists = 1": every display list called is copied before it is decoded, as before
    // (it is now decoded where it is in the game's memory).
    if (setting(folder + "/settings.ini", "gx_copy_lists", false)) setenv("GCRT_GX_COPY_LISTS", "1", 1);
    // "sync_stats = 1": Starlet's "syncstats:" lines, what each thread waited for and for how
    // long, every 10 s.
    if (setting(folder + "/settings.ini", "sync_stats", false)) setenv("STARLET_GX_SYNC_STATS", "1", 1);
    // The picture fills the Switch's 16:9 screen; settings.ini can turn it off ("widescreen = 0").
    game.widescreen = setting(folder + "/settings.ini", "widescreen", true);
    // Mesa here has no program binaries, and compiling on a second context beside the renderer's
    // hangs it: the listed shaders are compiled at start, behind the bar (prebuilt_shaders = 0
    // leaves every compile to the first draw; background_shaders = 1 tries the second context).
    game.prebuilt_shaders = setting(folder + "/settings.ini", "prebuilt_shaders", true);
    game.background_shaders = setting(folder + "/settings.ini", "background_shaders", false);
    starlet::set_thread_placement([](starlet::ThreadRole role) { nx_place_thread(int(role)); });
    const int status = gcrt::run_frontend(game, static_cast<int>(args.size()), pointers.data());
    appletSetCpuBoostMode(ApmCpuBoostMode_Normal);
    return status;
#else
    // GAZE69_CONFIG and GAZE69_CONTROLS let a copied folder carry its own files (Jogar.command).
    const char* config = std::getenv("GAZE69_CONFIG");
    gcrt::GameInfo game = game_info(config ? config : GAZE69_CONFIG);
    game.controls = std::getenv("GAZE69_CONTROLS");
    // Full screen fills the Mac's display (GCRT_WIDESCREEN=0: the console's 4:3).
    game.widescreen = true;
    game.widen_view = wide_camera;
    game.retrace = [](std::uint64_t) { wide_camera_retrace(); };
    return gcrt::run_frontend(game, argc, argv);
#endif
}
