/*
 * mod-tower-of-souls — LoomComm.h  (local copy of mod-loom's transport declarations)
 *
 * mod-tower-of-souls speaks the loom AAM0x9 client<->server protocol for its Tower
 * UI addon. This header provides the DECLARATIONS only; the definitions
 * (Loom::Send / Loom::RegisterHandler / Loom::Split) link from mod-loom, which
 * must be present alongside this module. Keep the opcode values in sync with
 * mod-loom/src/LoomComm.h (REQUEST_MANASTORM_TOWER_* / SEND_MANASTORM_TOWER_STATE).
 */
#ifndef MOD_TOS_LOOM_COMM_H
#define MOD_TOS_LOOM_COMM_H

#include "Define.h"
#include <functional>
#include <string>
#include <vector>

class Player;

namespace Loom
{
    constexpr char const* PREFIX = "AAM0x9";

    namespace CS
    {
        enum Op : uint32
        {
            TOWER_REQUEST_STATE = 2410,
            TOWER_ENTER         = 2411,
            TOWER_LEAVE         = 2412,
        };
    }

    namespace SS
    {
        enum Op : uint32
        {
            TOWER_STATE = 2410,
        };
    }

    using Handler = std::function<void(Player* /*player*/, std::string const& /*body*/)>;

    void RegisterHandler(uint32 opcode, Handler handler);
    void Send(Player* player, uint32 opcode, std::string const& body);
    std::vector<std::string> Split(std::string const& s, char delim);
}

#endif // MOD_TOS_LOOM_COMM_H
