// Widescreen by the game's own camera, found while the game runs (wide_auto.cpp): for the
// runner of a disc that has no port.
#pragma once

namespace port {

// GameInfo::widen_view. factor is what the renderer narrows a 4:3 projection by on this screen
// (3/4 at 16:9). Returns false: the renderer goes on widening until the game's camera is found.
bool wide_auto_begin(float factor);
// Game thread, every retrace.
void wide_auto_retrace();

} // namespace port
