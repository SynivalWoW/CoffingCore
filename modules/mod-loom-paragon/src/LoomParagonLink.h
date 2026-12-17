#ifndef LOOM_PARAGON_LINK_H
#define LOOM_PARAGON_LINK_H

class Player;

namespace Loom::Paragon
{
// Sends the primary Paragon snapshot again when a gate or cap changes outside
// the buy handler (for example, the secondary class reaching maximum level).
void RefreshSnapshot(Player* player);
}

#endif
