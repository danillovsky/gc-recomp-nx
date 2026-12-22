// Runner for any GameCube disc, on macOS and on Nintendo Switch: the shared runner
// (ports/common/port.cpp) with nothing particular to a game. What a port states by hand is worked
// out here: the functions the discovery leaves out and the registers that hold globals (the
// translator's analysis), functions only seen at run time (the frontend's learning) and the
// wider camera (wide_auto.cpp). A game that needs more than that gets a port of its own
// (ports/ghse69 is the smallest one).
#include "port.hpp"
#include "wide_auto.hpp"

int main(int argc, char** argv) {
    port::Game game{};
    game.name = "GC NX";
    game.info.title = "GC NX";
    game.info.efb_height = 480;   // where the first start begins; the game's own is learned
    game.info.learn_frame_height = true;
    // Nobody prepared this disc: the translator works out what a port's configuration would say
    // and the runner learns the functions the game calls that the translation still lacks.
    game.info.analyze = true;
    game.info.learn = true;
    // On a wide screen the game's own camera is looked for while it runs (wide_auto.cpp).
    game.widen_view = port::wide_auto_begin;
    game.retrace = port::wide_auto_retrace;
    return port::run(game, argc, argv, nullptr);
}
