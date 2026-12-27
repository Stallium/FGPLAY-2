// FGplay GameMaker 8 runtime: the title screen of a game, without running it.
#pragma once

#include "GMData.h"

namespace gm8 {

// Paints the room that looks most like the title screen as its author laid it out:
// backgrounds, tiles and the sprites placed on it. Pixels are BGRA8 and opaque. The
// sprites with the name of the game go apart in `logo`, see-through and trimmed; it is
// empty when the title is part of the picture.
// False when none of the first rooms has anything worth showing.
bool paintTitleScreen(GameData& data, Frame& out, Frame& logo);

}  // namespace gm8
