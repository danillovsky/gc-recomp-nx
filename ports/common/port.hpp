// What one game's port tells the shared runner (port.cpp). A port's main() fills a Game and
// calls port::run; everything else (the Switch's folder, log, memory, threads and settings, the
// Mac's command line) is the same for every game.
#pragma once

#include "gcrt/frontend.hpp"

namespace port {

struct Game {
    // The generic runner (ports/generic) leaves id, folder and config null: it takes whatever
    // disc it is given, lives on the Switch in the folder its NRO was started from, and uses a
    // translation configuration only when that folder has a game.cfg.
    const char* id;       // the disc's game ID, for messages: "GHSE69"
    const char* name;     // the port's name, as the log and the Switch's menu show it
    const char* folder;   // on the Switch everything lives in sdmc:/switch/<folder>/
    const char* config;   // file name of the translation configuration there: "ghse69.cfg"
    // title, efb_height and the C stick's directions; the runner fills in the rest.
    gcrt::GameInfo info;
    // Optional. GameInfo::widen_view: the port makes the game draw the wider view itself and
    // returns true; otherwise the renderer widens the projections.
    bool (*widen_view)(float factor) = nullptr;
    // Optional. How far the automatic render scale may go for this game, as settings.ini writes it
    // ("2"); the player's render_scale_max comes first. Without it the limit is 1.5.
    const char* render_scale_max = nullptr;
    // Optional. Game thread, at every retrace; guest RAM is consistent here.
    void (*retrace)() = nullptr;
};

// macOS: argv is the frontend's command line (DISC SAVES CACHE [options]); local_config is the
// configuration file of the source tree, used unless GCNX_CONFIG names another.
// Switch: the disc image is the first .rvz, .iso or .gcm in the game's folder.
int run(const Game& game, int argc, char** argv, const char* local_config);

} // namespace port
