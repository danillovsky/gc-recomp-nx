// gcnx-translate: what the runner does with a disc at first launch, as a command on the Mac.
//
//   gcnx-translate info DISC
//       The disc's game ID, revision and name, and the size of its executable.
//   gcnx-translate translate DISC CACHE_DIR [--config FILE] [--switch] [--exact]
//       Translates the disc's PowerPC code to ARM64 into CACHE_DIR/<ID>.gcbe, the file the
//       runner looks for. --switch makes the image the Switch's runner accepts (every access
//       that could reach a hardware register is checked, as Horizon delivers no fault to patch
//       one from); without it the image is the Mac runner's. --exact makes every function
//       write all guest registers back at calls and returns (slower code), for a game that
//       does not keep to the EABI's register convention.
//       --auto has the translator work out what a configuration written by hand would say
//       (gekko's analysis.hpp): the functions the discovery leaves out and the registers the game
//       keeps globals in. --learned FILE is the file the runner adds to when the game calls a
//       function the translation lacks (learned.cfg beside the cache); it may not exist yet.
//   gcnx-translate analyze DISC
//       What --auto finds, without translating: "function ..." lines and, per register r14-r31
//       used outside the EABI's convention, how many functions do so ("shared" marks a global).
//   gcnx-translate missing DISC
//       Functions the translator's discovery leaves out, as lines of a translation
//       configuration ("function 0xADDRESS 0xSIZE fn_ADDRESS"): stretches of code no function
//       covers that open a stack frame. In the games seen so far these are the functions that
//       hold a compiled assert (the word 0x00000001, an illegal instruction), which the
//       discovery rejects whole; a game reaches them through pointers and stops there.
//
// The key the runner checks a cached image against (frontend.cpp, translated_program) is
// rebuilt here the same way: the executable, the disc's modules and the configuration's bytes.
// One line per event on standard output, for a program to read: "progress N", then "done ..."
// or "error ...".
#include "ppc.hpp"
#include "a64_translate.hpp"
#include "analysis.hpp"
#include "discover.hpp"
#include "gcbe/blob.h"
#include "image.hpp"
#include "module_entries.hpp"
#include "starlet/disc/image.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <sys/stat.h>
#include <vector>

namespace {

std::string field(const std::uint8_t* bytes, std::size_t size) {
    std::string text(reinterpret_cast<const char*>(bytes), size);
    text.resize(std::strlen(text.c_str()));
    for (char& c : text)
        if (static_cast<unsigned char>(c) < 0x20) c = ' ';
    return text;
}

// "missing": see the top of the file.
int missing_functions(const gcbe::Request& request) {
    gcr::Image image;
    std::string error;
    if (!image.load_dol_bytes(request.dol_bytes, error)) {
        std::printf("error %s\n", error.c_str());
        return 1;
    }
    std::vector<gcr::FunctionSymbol> found = gcr::discovered_symbols(gcr::discover_functions(image, nullptr, request.module_entries));
    std::sort(found.begin(), found.end(), [](const auto& a, const auto& b) { return a.address < b.address; });
    constexpr std::uint32_t kReturn = 0x4e800020u;                          // blr
    auto frame = [](std::uint32_t word) { return (word >> 16) == 0x9421u; };   // stwu r1, -N(r1)
    for (const gcr::Section& section : image.sections()) {
        if (!section.text) continue;
        std::uint32_t at = section.address;
        const std::uint32_t end = section.address + section.size;
        auto gap = [&](std::uint32_t from, std::uint32_t to) {
            if (to <= from || !frame(image.read32(from))) return;   // data, padding or a function's tail
            std::uint32_t start = from;
            for (std::uint32_t a = from + 4; a <= to; a += 4) {
                const bool next = a < to && frame(image.read32(a)) && image.read32(a - 4) == kReturn;
                if (a < to && !next) continue;
                std::uint32_t last = a;
                while (last > start && image.read32(last - 4) == 0) last -= 4;   // alignment padding
                std::printf("function 0x%08X 0x%X fn_%08X\n", start, last - start, start);
                start = a;
            }
        };
        for (const gcr::FunctionSymbol& f : found) {
            if (f.address < section.address || f.address >= end) continue;
            gap(at, f.address);
            at = std::max(at, f.address + f.size);
        }
        gap(at, end);
    }
    return 0;
}

int usage() {
    std::fprintf(stderr, "usage: gcnx-translate info DISC\n"
                         "       gcnx-translate missing DISC\n"
                         "       gcnx-translate analyze DISC\n"
                         "       gcnx-translate translate DISC CACHE_DIR [--config FILE] [--learned FILE] [--switch] [--exact] [--auto]\n");
    return 2;
}

} // namespace

int main(int argc, char** argv) {
    if (argc < 3) return usage();
    const std::string command = argv[1], disc = argv[2];
    std::setvbuf(stdout, nullptr, _IOLBF, 0);

    std::array<std::uint8_t, 0x440> header{};
    gcbe::Request request;
    std::vector<gcr::ModuleFile> modules;
    try {
        auto image = starlet::disc::open_disc_image(disc);
        starlet::disc::GameVolume volume(*image);
        header = volume.boot();
        request.dol_bytes = volume.main_dol();
        modules = gcr::module_files(volume);
        if (command != "info" && !modules.empty()) request.module_entries = gcr::module_entries(volume, modules);
    } catch (const starlet::disc::DiscError& e) {
        std::printf("error %s\n", e.what());
        return 1;
    }
    const std::string id = field(header.data(), 6);

    if (command == "info") {
        std::printf("id %s\nrevision %u\ndisc %u\nname %s\ndol_bytes %zu\nmodules %zu\n", id.c_str(), unsigned(header[7]),
                    unsigned(header[6]), field(header.data() + 0x20, 0x3e0).c_str(), request.dol_bytes.size(), modules.size());
        return 0;
    }
    if (command == "missing") return missing_functions(request);
    if (command == "analyze") {
        gcr::Image image;
        std::string error;
        if (!image.load_dol_bytes(request.dol_bytes, error)) {
            std::printf("error %s\n", error.c_str());
            return 1;
        }
        // Development (GCNX_DUMP=ADDRESS:COUNT): the instructions there, decoded.
        if (const char* dump = std::getenv("GCNX_DUMP")) {
            unsigned start = 0, count = 0;
            if (std::sscanf(dump, "%x:%u", &start, &count) != 2) return 1;
            for (std::uint32_t at = start; at < start + 4 * count; at += 4) {
                if (!image.in_text(at)) continue;
                const gcr::Insn i{image.read32(at)};
                const gcr::Op op = gcr::decode(i);
                std::printf("%08X %08X %-8s d%u a%u b%u imm %d", at, i.w, gcr::op_name(op), i.rd(), i.ra(), i.rb(), i.simm());
                if (op == gcr::Op::b) std::printf(" -> %08X%s", (i.aa() ? 0 : at) + static_cast<std::uint32_t>(i.li()), i.lk() ? " (call)" : "");
                if (op == gcr::Op::bc) std::printf(" -> %08X", (i.aa() ? 0 : at) + static_cast<std::uint32_t>(i.bd()));
                std::printf("\n");
            }
            return 0;
        }
        const gcr::Analysis found =
            gcr::analyze(image, gcr::discovered_symbols(gcr::discover_functions(image, nullptr, request.module_entries)));
        for (const gcr::FunctionSymbol& f : found.functions) std::printf("function 0x%08X 0x%X %s\n", f.address, f.size, f.name.c_str());
        for (std::uint32_t start : found.exact) std::printf("exact 0x%08X\n", start);
        for (std::uint32_t start : found.open) std::printf("open 0x%08X\n", start);
        if (std::getenv("GCNX_WHY")) {
            std::uint32_t first = 0, end = 0;
            for (const gcr::Entry& e : gcr::register_save_entries(image)) {
                if (e.end != end) {
                    if (end) std::printf("helpers 0x%08X-0x%08X\n", first, end);
                    first = e.address;
                    end = e.end;
                }
            }
            if (end) std::printf("helpers 0x%08X-0x%08X\n", first, end);
        }
        for (const auto& n : found.exact_notes)
{
            if (n.at == 1) {
                std::printf("exact-why 0x%08X enters 0x%08X from 0x%08X, which uses %c%u without saving it\n", n.function, n.target, n.call, n.reg < 32 ? 'r' : 'f', n.reg & 31);
                continue;
            }
            if (!n.at) {
                std::printf("exact-why 0x%08X enters the middle of a function at 0x%08X from 0x%08X\n", n.function, n.target, n.call);
                continue;
            }
            std::printf("exact-why 0x%08X reads %c%u at 0x%08X after the call at 0x%08X to 0x%08X\n", n.function, n.reg < 32 ? 'r' : 'f', n.reg & 31, n.at, n.call, n.target);
            // Development (GCNX_WHY=1): the instructions from before the call to the read.
            if (!std::getenv("GCNX_WHY")) continue;
            for (std::uint32_t at = n.call - 8; at <= n.at + 4; at += 4) {
                if (!image.in_text(at)) continue;
                const gcr::Insn i{image.read32(at)};
                std::printf("    %08X %08X %-8s d%u a%u b%u imm %d\n", at, i.w, gcr::op_name(gcr::decode(i)), i.rd(), i.ra(), i.rb(), i.simm());
            }
        }
        for (unsigned r = 14; r < 32; ++r) {
            const gcr::RegisterUse& u = found.registers[r];
            if (u.readers || u.writers)
                std::printf("register r%u readers %u writers %u savers %u first_writer %08X%s\n", r, u.readers, u.writers, u.savers,
                            u.first_writer, (found.shared_gpr >> r & 1) ? " shared" : "");
        }
        return 0;
    }
    if (command != "translate" || argc < 4) return usage();

    const std::string cache = argv[3];
    std::string config;
    bool for_switch = false;
    for (int n = 4; n < argc; ++n) {
        const std::string a = argv[n];
        if (a == "--config" && n + 1 < argc) config = argv[++n];
        else if (a == "--switch") for_switch = true;
        else if (a == "--exact") request.exact = true;
        else if (a == "--auto") request.analyze = true;
        else if (a == "--learned" && n + 1 < argc) request.extra_config = argv[++n];
        else return usage();
    }

    request.module_key = gcr::module_key(modules);
    if (!config.empty()) {
        std::FILE* f = std::fopen(config.c_str(), "rb");
        if (!f) {
            std::printf("error cannot read %s\n", config.c_str());
            return 1;
        }
        request.module_key.push_back(0);
        for (int c; (c = std::fgetc(f)) != EOF;) request.module_key.push_back(static_cast<std::uint8_t>(c));
        std::fclose(f);
        request.config = config;
    }
    // The same order as the runner's key (frontend.cpp, translated_program).
    if (!request.extra_config.empty()) {
        if (std::FILE* f = std::fopen(request.extra_config.c_str(), "rb")) {
            request.module_key.push_back(0);
            for (int c; (c = std::fgetc(f)) != EOF;) request.module_key.push_back(static_cast<std::uint8_t>(c));
            std::fclose(f);
        }
    }
    if (request.analyze) gcbe::analysis_key(request.module_key);
    request.options.io_faults = !for_switch;
    mkdir(cache.c_str(), 0755);
    request.out = cache + "/" + id + ".gcbe";

    gcbe::Stats stats;
    gcbe::AnalysisResult analysis;
    std::string error;
    unsigned shown = 0;
    const auto start = std::chrono::steady_clock::now();
    const bool ok = gcbe::translate_files(
        request, stats,
        [&](std::size_t done, std::size_t total) {
            const unsigned percent = total ? static_cast<unsigned>(done * 100 / total) : 0;
            if (percent != shown) std::printf("progress %u\n", shown = percent);
        },
        error, &analysis);
    if (!ok) {
        std::printf("error %s\n", error.c_str());
        return 1;
    }
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();

    // What was written, read back: the flags say which runner takes the image.
    gcbe_header written{};
    if (std::FILE* f = std::fopen(request.out.c_str(), "rb")) {
        if (std::fread(&written, sizeof written, 1, f) != 1) written = {};
        std::fclose(f);
    }
    if (request.analyze) {
        std::string shared;
        for (unsigned r = 14; r < 32; ++r)
            if (analysis.shared_gpr >> r & 1) shared += (shared.empty() ? "r" : ",r") + std::to_string(r);
        std::printf("analysis functions %zu shared %s exact %zu\n", analysis.functions, shared.empty() ? "none" : shared.c_str(), analysis.exact);
    }
    std::printf("done functions %zu code_bytes %zu seconds %.1f host %s flags %u translator %u file_bytes %u\n", stats.functions,
                stats.code_bytes, seconds, (written.flags & GCBE_FLAG_IO_CHECKS) ? "switch" : "mac", written.flags, written.translator,
                written.file_size);
    return 0;
}
