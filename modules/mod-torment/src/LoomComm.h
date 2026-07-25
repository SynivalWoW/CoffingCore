/*
 * mod-torment — LoomComm.h  (local copy of mod-loom's transport declarations)
 *
 * mod-torment shares the loom AAM0x9 client<->server protocol. This header is a
 * verbatim copy of mod-loom/src/LoomComm.h: it provides the DECLARATIONS only;
 * the definitions (Loom::Send / Loom::RegisterHandler / Loom::Split) link from
 * mod-loom, which must be present alongside this module. Keep the opcode values
 * in sync with mod-loom if that file changes.
 */
#ifndef MOD_LOOM_COMM_H
#define MOD_LOOM_COMM_H

#include "Define.h"
#include <functional>
#include <string>
#include <vector>

class Player;

namespace Loom
{
    // Addon-message prefix used by the client (projectebonhold.lua).
    constexpr char const* PREFIX = "AAM0x9";

    // Client -> Server opcodes (mirrors the CS table in projectebonhold.lua).
    namespace CS
    {
        enum Op : uint32
        {
            REQUEST_HARDMODE_DATA                     = 300,
            REQUEST_HARDMODE_SET_DIFFICULTY           = 301,
        };
    }

    // Server -> Client opcodes (mirrors the SS table in projectebonhold.lua).
    namespace SS
    {
        enum Op : uint32
        {
            SEND_HARDMODE_DATA                        = 500,
            SEND_HARDMODE_SET_RESULT                  = 501,
        };
    }

    // A subsystem handler: receives the decoded body for its opcode.
    using Handler = std::function<void(Player* /*player*/,
                                       std::string const& /*body*/)>;

    // Register a handler for a CS opcode (definition links from mod-loom).
    void RegisterHandler(uint32 opcode, Handler handler);

    // Send a framed (and, if needed, chunked) addon message (links from mod-loom).
    void Send(Player* player, uint32 opcode, std::string const& body);

    // Split a delimited body (links from mod-loom).
    std::vector<std::string> Split(std::string const& s, char delim);
}

#endif // MOD_LOOM_COMM_H
