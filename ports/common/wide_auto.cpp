// Widescreen by the game's own camera, found while the game runs: for a disc without a port.
//
// On a wide screen the renderer narrows every full-width perspective projection, so the picture
// keeps its proportions and shows more at the sides. But the game still decides what is off
// screen for the 4:3 view it thinks it draws, and leaves out what would only appear in those
// side bands: objects missing near the edges. A port cures that by changing the constants the
// game's camera works from (ports/ghse69 and ports/gaze69 each name theirs, found by hand).
//
// This file looks for them by experiment, for the commonest arrangement: a camera that keeps
// its view's shape as a 4/3 float somewhere in memory and derives both its projection and its
// culling from it. While a full-width perspective view with that shape is on screen:
//   1. every 4/3 float in the game's RAM becomes the screen's shape (16/9 on a 16:9 screen);
//   2. if the projection the game loads a few frames later has that shape and the same height,
//      the camera reads one of them: halves of the set go back to 4/3 in turn, and whatever
//      can go back without the projection narrowing again does, until only the floats the
//      camera needs are left;
//   3. those are kept wide (the game may write them again), and the renderer leaves such a
//      projection alone (starlet::gx::set_projection_wide_aspect).
// If the projection does not answer, or answers by losing height (a camera that keeps its
// horizontal angle: the wide view would be a crop), everything goes back as it was and the
// renderer widens as before. The search is tried again in later scenes, a few times.
//
// What this cannot know is whether the game's culling follows the same float: that is so in
// the engines this was written for, and a port is the place for a game where it is not.
// "wide_camera = 0" in settings.ini turns the search off.
#include "wide_auto.hpp"

#include "gcrt/runtime.hpp"
#include "starlet/gx/state.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace port {
namespace {

constexpr std::uint32_t kNarrow = 0x3FAAAAABu;       // 4/3 as the console's float
constexpr std::uint32_t kFirst = 0x80003100u;        // above the low-memory globals
constexpr std::size_t kMostCandidates = 4096;
constexpr unsigned kWatchFrames = 20;                // a steady 4/3 view before a search
constexpr unsigned kSettleFrames = 4;                // frames from a write to the projection it gives
constexpr unsigned kSettleRetraces = 120;            // and the longest wait for them
constexpr unsigned kCooldownRetraces = 600;          // between searches
constexpr unsigned kMostSearches = 8;
constexpr unsigned kLostFrames = 120;                // 4/3 again for this long: the camera moved on

float factor = 1.0f;         // 3/4 at 16:9: what the renderer narrows a 4/3 projection by
float wide_aspect = 0.0f;    // 16/9
std::uint32_t wide_word = 0;

enum class Shape { none, narrow, wide, other };
enum class Phase { off, watching, all_wide, probing, recovering, held, given_up };
Phase phase = Phase::off;

std::vector<std::uint32_t> wide;                      // addresses now holding wide_word
std::vector<std::uint32_t> kept;                      // of those, the ones the camera needs
std::vector<std::vector<std::uint32_t>> undecided;    // groups still to probe
std::vector<std::uint32_t> probe;                     // the group now back at 4/3
float height = 0.0f;                                  // the view's y scale when the search began

std::uint64_t last_reads = 0;
unsigned steady = 0, lost = 0, searches = 0, cooldown = 0;
unsigned settle_frames = 0, settle_retraces = 0;
Shape settle_last = Shape::none;
bool measuring = false, vertical = false;

Shape shape_of(const starlet::gx::ProjectionSeen& seen) {
    if (!(seen.x_scale > 0.0f) || !(seen.y_scale > 0.0f)) return Shape::other;
    const float aspect = seen.y_scale / seen.x_scale;
    if (std::fabs(aspect - 4.0f / 3.0f) < 0.03f * 4.0f / 3.0f) return Shape::narrow;
    if (std::fabs(aspect - wide_aspect) < 0.03f * wide_aspect) return Shape::wide;
    return Shape::other;
}

void write_all(const std::vector<std::uint32_t>& addresses, std::uint32_t from, std::uint32_t to) {
    // Only a word that still holds what this file left there: the game may have reused the memory.
    for (const std::uint32_t a : addresses)
        if (gcrt::read32(a) == from) gcrt::write32(a, to);
}

void begin_settle() {
    settle_frames = 0;
    settle_retraces = 0;
    settle_last = Shape::none;
}

// After a write: the shape the projection settled at, or none while that is not known yet.
// other after the longest wait.
Shape settled(bool drawn, Shape now) {
    if (++settle_retraces > kSettleRetraces) return Shape::other;
    if (!drawn) return Shape::none;
    ++settle_frames;
    const bool agrees = now == settle_last;
    settle_last = now;
    return settle_frames >= kSettleFrames && agrees && now != Shape::other ? now : Shape::none;
}

void give_back_everything() {
    write_all(wide, wide_word, kNarrow);
    wide.clear();
    kept.clear();
    undecided.clear();
    probe.clear();
}

void search_failed(const char* why) {
    give_back_everything();
    cooldown = kCooldownRetraces;
    steady = 0;
    if (searches >= kMostSearches || vertical) {
        phase = Phase::given_up;
        gcrt::log("wide camera: %s; the renderer widens the view (objects may be missing near the edges)\n", why);
    } else {
        phase = Phase::watching;
        if (measuring) gcrt::log("wide camera: search %u: %s\n", searches, why);
    }
}

bool begin_search() {
    // Every aligned 4/3 float of the game's RAM that is not already kept wide.
    std::vector<std::uint32_t> found;
    const std::uint8_t pattern[4] = {0x3F, 0xAA, 0xAA, 0xAB};
    const std::uint8_t* const ram = gcrt::phys(0);
    for (std::uint32_t at = kFirst & 0x01FFFFFFu; at + 4 <= gcrt::kRamSize; at += 4) {
        if (ram[at] != pattern[0] || std::memcmp(ram + at, pattern, 4) != 0) continue;
        found.push_back(0x80000000u | at);
        if (found.size() > kMostCandidates) return false;
    }
    if (found.empty()) return false;
    ++searches;
    height = starlet::gx::projection_seen().y_scale;
    for (const std::uint32_t a : found) gcrt::write32(a, wide_word);
    wide.insert(wide.end(), found.begin(), found.end());
    undecided.clear();
    undecided.push_back(std::move(found));
    if (measuring) gcrt::log("wide camera: search %u over %zu floats\n", searches, undecided.back().size());
    begin_settle();
    phase = Phase::all_wide;
    return true;
}

void split_last_group() {
    std::vector<std::uint32_t> group = std::move(undecided.back());
    undecided.pop_back();
    const auto middle = group.begin() + static_cast<std::ptrdiff_t>(group.size() / 2);
    undecided.emplace_back(group.begin(), middle);
    undecided.emplace_back(middle, group.end());
}

void forget(const std::vector<std::uint32_t>& gone) {
    wide.erase(std::remove_if(wide.begin(), wide.end(),
                              [&](std::uint32_t a) { return std::find(gone.begin(), gone.end(), a) != gone.end(); }),
               wide.end());
}

void next_probe() {
    if (undecided.empty()) {
        kept = wide;
        phase = Phase::held;
        lost = 0;
        std::string list;
        for (std::size_t i = 0; i < kept.size() && i < 8; ++i) {
            char text[16];
            std::snprintf(text, sizeof text, " %08x", kept[i]);
            list += text;
        }
        gcrt::log("wide camera: the game draws the wider view itself, from %zu float%s:%s%s\n", kept.size(),
                  kept.size() == 1 ? "" : "s", list.c_str(), kept.size() > 8 ? " ..." : "");
        return;
    }
    probe = std::move(undecided.back());
    undecided.pop_back();
    write_all(probe, wide_word, kNarrow);
    begin_settle();
    phase = Phase::probing;
}

} // namespace

bool wide_auto_begin(float f) {
    measuring = std::getenv("GCNX_WIDE_CAMERA") != nullptr;
    if (f >= 1.0f || f <= 0.0f) return false;
    factor = f;
    wide_aspect = 4.0f / 3.0f / f;
    std::memcpy(&wide_word, &wide_aspect, 4);
    starlet::gx::set_projection_wide_aspect(wide_aspect);
    // The scene's view, also in a game that draws it smaller and enlarges it afterwards; the 3D
    // views inside a HUD are well under this.
    starlet::gx::set_projection_full_width(0.7f);
    phase = Phase::watching;
    // The renderer goes on widening whatever is not wide yet.
    return false;
}

void wide_auto_retrace() {
    if (phase == Phase::off || phase == Phase::given_up) return;
    const starlet::gx::ProjectionSeen seen = starlet::gx::projection_seen();
    const bool drawn = seen.reads != last_reads;
    last_reads = seen.reads;
    const Shape now = drawn ? shape_of(seen) : Shape::none;
    if (cooldown) --cooldown;
    if (measuring) {
        // GCNX_WIDE_CAMERA=1 (measurement): the view the game loads, every 5 s.
        static unsigned retraces = 0;
        if (++retraces % 300 == 0)
            gcrt::log("wide camera: view %.4f x %.4f (shape %.4f), %llu reads, phase %d\n", seen.x_scale, seen.y_scale,
                      seen.x_scale > 0.0f ? seen.y_scale / seen.x_scale : 0.0f, static_cast<unsigned long long>(seen.reads),
                      static_cast<int>(phase));
    }

    switch (phase) {
    case Phase::watching:
        if (!drawn) break;
        steady = now == Shape::narrow ? steady + 1 : 0;
        if (steady >= kWatchFrames && !cooldown && !begin_search()) {
            cooldown = kCooldownRetraces;
            steady = 0;
        }
        break;
    case Phase::all_wide: {
        const Shape result = settled(drawn, now);
        if (result == Shape::none) break;
        if (result != Shape::wide) {
            search_failed(result == Shape::narrow ? "no 4/3 float in memory moves the game's view" : "the view did not settle");
            break;
        }
        if (std::fabs(seen.y_scale / height - 1.0f) > 0.02f) {
            vertical = true;
            search_failed("the game's camera keeps its width and would crop the height");
            break;
        }
        split_last_group();
        next_probe();
        break;
    }
    case Phase::probing: {
        const Shape result = settled(drawn, now);
        if (result == Shape::none) break;
        if (result == Shape::wide) {
            // The camera does not need this group: it stays at 4/3.
            forget(probe);
            probe.clear();
            next_probe();
            break;
        }
        // It does (or the view went somewhere else): wide again, then look inside the group.
        write_all(probe, kNarrow, wide_word);
        if (probe.size() > 1) {
            undecided.push_back(std::move(probe));
            split_last_group();
        }
        probe.clear();
        begin_settle();
        phase = Phase::recovering;
        break;
    }
    case Phase::recovering: {
        const Shape result = settled(drawn, now);
        if (result == Shape::none) break;
        if (result != Shape::wide) {
            search_failed("the view changed during the search");
            break;
        }
        next_probe();
        break;
    }
    case Phase::held:
        if (measuring && std::getenv("GCNX_WIDE_CAMERA")[0] == 'a') {
            // GCNX_WIDE_CAMERA=ab (measurement): alternates every 2 s between the game's camera
            // and the renderer's widening, to compare captures of one scene.
            static unsigned retraces = 0;
            if (++retraces / 120 % 2 == 1) {
                write_all(kept, wide_word, kNarrow);
                break;
            }
        }
        // The game may set its camera up again from 4/3.
        write_all(kept, kNarrow, wide_word);
        if (!drawn) break;
        lost = now == Shape::narrow ? lost + 1 : 0;
        if (lost >= kLostFrames && !cooldown && searches < kMostSearches) {
            // Another camera of the game's, with floats of its own: look for those too.
            lost = 0;
            steady = 0;
            if (!begin_search()) cooldown = kCooldownRetraces;
        }
        break;
    default:
        break;
    }
}

} // namespace port
