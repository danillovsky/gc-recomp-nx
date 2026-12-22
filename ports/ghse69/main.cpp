// Runner for Harry Potter and the Chamber of Secrets (GHSE69, revision 0) on macOS and on
// Nintendo Switch. The shared runner (ports/common/port.cpp) does the work; this file says what
// is particular to the game.
#include "port.hpp"

#include "gcrt/runtime.hpp"
#include "starlet/gx/state.hpp"

#include <cstdint>
#include <cstdlib>
#include <cstring>

namespace {
// ---- Widescreen by the game's own camera --------------------------------------------------
// The game sets up every view in one function (80037624): from the vertical field of view and
// the view's width-to-height ratio (4/3 in play, set by each camera mode) it derives the
// horizontal half angle, atan2(ratio, 1 / tan(fov / 2)), and the projection and the test of what
// is off screen both come from those angles. Widening the projection in the renderer alone shows
// the bands at the sides that the game has already left out: objects missing near the edges.
// So the port changes the 1 of that formula (801e25bc, read by that function only) to 3/4, and
// the game draws and culls for the wider screen itself, with the same height.
// The code words checked first are those of GHSE69 revision 0; on any other executable nothing
// is written and the renderer widens as before.
constexpr std::uint32_t kUnit = 0x801e25bcu, kOne = 0x3f800000u, kView = 0x80427990u;
float wide_factor = 1.0f;   // 3/4 at 16:9
int wide_state = 0;         // 0 waiting for the game's code, 1 applied, -1 not this executable
unsigned wide_waited = 0;
unsigned wide_retraces = 0;

bool wide_camera(float factor) {
    wide_factor = factor;
    return true;
}

void wide_camera_set(bool by_game) {
    std::uint32_t word = kOne;
    if (by_game) std::memcpy(&word, &wide_factor, 4);
    gcrt::write32(kUnit, word);
    // With the game's camera wide the renderer leaves the main view alone and gives the small
    // views (which the game widened too) their 4:3 shape back.
    if (by_game) starlet::gx::set_projection_widening(1.0f, 1.0f / wide_factor);
    else starlet::gx::set_projection_widening(wide_factor);
}

// Game thread, every retrace.
void wide_camera_retrace() {
    // Measurements on the Mac. GHSE69_CAMERA=1: the main view's ratio and angles, every 5 s.
    // GHSE69_CAMERA=ab: also alternates every 2 s between the game's camera (even periods) and
    // the renderer's widening (odd ones), to compare captures of one scene.
    static const char* const measure = std::getenv("GHSE69_CAMERA");
    ++wide_retraces;
    if (measure && wide_retraces % 300 == 0) {
        const std::uint32_t words[5] = {gcrt::read32(kView + 0xe4), gcrt::read32(kView + 0xe8), gcrt::read32(kView + 4),
                                        gcrt::read32(kView + 8), gcrt::read32(kView + 0xec)};
        float v[5];
        std::memcpy(v, words, sizeof v);
        gcrt::log("camera: ratio %.4f/%.4f, half angles %.4f (x) %.4f (y), scale %.2f\n", v[0], v[1], v[2], v[3], v[4]);
    }
    if (wide_factor == 1.0f || wide_state < 0) return;
    if (wide_state == 0) {
        const bool code = gcrt::read32(0x8003766cu) == 0x3d20801eu && gcrt::read32(0x80037670u) == 0xc1be00e4u &&
                          gcrt::read32(0x80037674u) == 0xc04925bcu && gcrt::read32(0x80037684u) == 0x4bfffaf9u;
        if (!code || gcrt::read32(kUnit) != kOne) {
            // The executable is in memory by the first retrace; a little slack costs nothing.
            if (++wide_waited < 120) return;
            wide_state = -1;
            starlet::gx::set_projection_widening(wide_factor);
            gcrt::log("wide camera: not the expected executable, the renderer widens instead\n");
            return;
        }
        wide_camera_set(true);
        wide_state = 1;
        gcrt::log("wide camera: horizontal view widened by %.4f\n", 1.0f / wide_factor);
    }
    if (measure && measure[0] == 'a' && wide_retraces % 120 == 0) wide_camera_set(wide_retraces / 120 % 2 == 0);
}
} // namespace

int main(int argc, char** argv) {
    port::Game game{};
    game.id = "GHSE69";
    game.name = "Chamber NX";
    game.folder = "chamber-nx";
    game.config = "ghse69.cfg";
    game.info.title = "Chamber NX (GHSE69)";
    game.info.efb_height = 480;
    // The game holds 40 to 60 frames a second on the Switch, so its picture may go to 1280x960.
    game.render_scale_max = "2";
    game.widen_view = wide_camera;
    game.retrace = wide_camera_retrace;
    return port::run(game, argc, argv, PORT_CONFIG);
}
