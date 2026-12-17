#ifndef MOD_LOOM_COMM_H
#define MOD_LOOM_COMM_H

#include "Define.h"
#include <functional>
#include <string>

class Player;

namespace Loom
{
using Handler = std::function<void(Player*, std::string const&)>;

bool RegisterHandler(uint32 opcode, Handler handler);
void Send(Player* player, uint32 opcode, std::string const& body);
}

#endif
