/*
 * mod-loom — LoomComm.cpp
 *
 * Implements the shared "AAM0x9" addon-message transport. See LoomComm.h.
 *
 * Interception: client addon messages arrive as whisper-to-self with
 * LANG_ADDON. We hook PlayerScript::OnPlayerBeforeSendChatMessage (fires for
 * addon whispers before delivery, with msg passed by reference) to consume our
 * protocol frames and blank the message so the server does not echo the
 * player's own request back to them (which would mis-fire client handlers).
 *
 * Reply packets mirror ArenaSpectator::CreatePacket.
 */
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "ObjectAccessor.h"
#include "Opcodes.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "Timer.h"
#include "WorldPacket.h"
#include "WorldSession.h"
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <unordered_map>

namespace
{
    // op -> handler registry (populated at startup, read-only thereafter).
    std::unordered_map<uint32, Loom::Handler> g_handlers;

    // Inbound chunk reassembly: key "guid:op:mid" -> running state. Wire values
    // are untrusted: tot is clamped before any allocation, follow-up frames must
    // agree with the stored geometry, stale entries expire after 30s (swept on
    // new-frame arrival) and a single player is capped at 8 concurrent entries.
    constexpr uint32 kMaxChunkTot         = 8192;  // a 30k-id collection is ~1112 chunks
    constexpr uint32 kInflightTtlMs       = 30000;
    constexpr uint32 kMaxInflightPerPlayer = 8;
    struct Reassembly
    {
        uint32 total = 0;
        uint32 got = 0;
        uint32 firstMs = 0; // getMSTime() of the first frame (expiry sweep)
        std::vector<std::string> parts;
    };
    std::unordered_map<std::string, Reassembly> g_inflight;
    std::mutex g_inflightMutex;

    std::atomic<uint32> g_midCounter{1};

    std::string const kPrefixTab = std::string(Loom::PREFIX) + "\t";

    // Throttled outbound queue. The 3.3.5 client silently DROPS CHAT_MSG_ADDON
    // whispers that arrive as a large single-tick burst, so a big chunked payload
    // (wardrobe catalog ~130 frames, enchant catalog, ...) never reassembles. We
    // queue chunked frames and drain a few every ~100ms so they all land.
    struct QueuedFrame { ObjectGuid guid; std::string wire; };
    std::deque<QueuedFrame> g_sendQueue;
    std::mutex g_queueMutex;
    // Config-tunable (Loom.Comm.FlushIntervalMs / Loom.Comm.FramesPerFlush). The
    // client purges partial chunk reassemblies 15s after the FIRST chunk, so big
    // one-message catalogs (Advancement ~300-500 chunks) must fully drain inside
    // 15s: 8 frames / 50ms = 160 frames/s ≈ 2400 frames per window — comfortable,
    // while still far below the single-tick burst size that gets dropped (~130+).
    uint32 g_flushIntervalMs = 50;
    uint32 g_framesPerFlush  = 8;

    // Build an SMSG_MESSAGECHAT addon whisper carrying `message` verbatim.
    void BuildAddonWhisper(WorldPacket& data, std::string const& message)
    {
        data.Initialize(SMSG_MESSAGECHAT,
                        1 + 4 + 8 + 4 + 8 + 4 + 1 + message.size() + 1);
        data << uint8(CHAT_MSG_WHISPER);
        data << uint32(LANG_ADDON);
        data << uint64(0);
        data << uint32(0);
        data << uint64(0);
        data << uint32(message.size() + 1);
        data << message;
        data << uint8(0);
    }

    void SendRaw(Player* player, std::string const& wire)
    {
        WorldPacket data;
        BuildAddonWhisper(data, wire);
        player->SendDirectMessage(&data);
    }
}

namespace Loom
{
    void RegisterHandler(uint32 opcode, Handler handler)
    {
        g_handlers[opcode] = std::move(handler);
    }

    std::vector<std::string> Split(std::string const& s, char delim)
    {
        std::vector<std::string> out;
        std::string cur;
        for (char c : s)
        {
            if (c == delim)
            {
                out.push_back(cur);
                cur.clear();
            }
            else
                cur.push_back(c);
        }
        out.push_back(cur);
        return out;
    }

    void Send(Player* player, uint32 opcode, std::string const& body)
    {
        if (!player || !player->GetSession())
            return;

        std::string const head = kPrefixTab + std::to_string(opcode) + "\t";

        // Small payloads go in one frame.
        if (head.size() + body.size() <= 240)
        {
            SendRaw(player, head + body);
            return;
        }

        // Chunk the body to match the client's reassembler
        // ("<op>\t@<mid>\t<idx>/<tot>\t<slice>", idx/tot in %03X, 1-based).
        constexpr size_t CHUNK = 180;
        std::vector<std::string> chunks;
        for (size_t pos = 0; pos < body.size(); pos += CHUNK)
            chunks.push_back(body.substr(pos, CHUNK));

        uint32 const mid = g_midCounter.fetch_add(1) & 0xFFFF;
        char midStr[8];
        std::snprintf(midStr, sizeof(midStr), "%04X", mid);
        uint32 const total = uint32(chunks.size());

        // Queue the frames; the world-update flusher drains them a few per tick so
        // the client doesn't drop the burst. (Order is irrelevant to the client
        // reassembler — it slots by index — so spreading them out is safe.)
        ObjectGuid const guid = player->GetGUID();
        std::lock_guard<std::mutex> lock(g_queueMutex);
        for (uint32 i = 0; i < total; ++i)
        {
            char framePos[16];
            std::snprintf(framePos, sizeof(framePos), "%03X/%03X", i + 1, total);
            g_sendQueue.push_back({ guid, kPrefixTab + std::to_string(opcode) + "\t@" +
                                          midStr + "\t" + framePos + "\t" + chunks[i] });
        }
    }

    // Drain a few queued frames; called from the world update tick.
    void FlushSendQueue()
    {
        std::vector<QueuedFrame> batch;
        {
            std::lock_guard<std::mutex> lock(g_queueMutex);
            for (uint32 i = 0; i < g_framesPerFlush && !g_sendQueue.empty(); ++i)
            {
                batch.push_back(std::move(g_sendQueue.front()));
                g_sendQueue.pop_front();
            }
        }
        for (QueuedFrame& qf : batch)
            if (Player* p = ObjectAccessor::FindPlayer(qf.guid))
                SendRaw(p, qf.wire);
    }
}

namespace
{
    // Decode one inbound wire message. Returns true if it was ours (consumed).
    bool HandleIncoming(Player* player, std::string const& wire)
    {
        if (wire.compare(0, kPrefixTab.size(), kPrefixTab) != 0)
            return false;

        std::string rest = wire.substr(kPrefixTab.size()); // "<op>\t<body|chunk>"
        size_t tab = rest.find('\t');
        std::string opStr = (tab == std::string::npos) ? rest : rest.substr(0, tab);
        std::string body = (tab == std::string::npos) ? "" : rest.substr(tab + 1);

        uint32 op = uint32(strtoul(opStr.c_str(), nullptr, 10));

        // Chunked frame: "@<mid>\t<idx>/<tot>\t<slice>".
        if (!body.empty() && body[0] == '@')
        {
            size_t t1 = body.find('\t');
            if (t1 == std::string::npos)
                return true;
            std::string mid = body.substr(1, t1 - 1);
            size_t t2 = body.find('\t', t1 + 1);
            if (t2 == std::string::npos)
                return true;
            std::string idxTot = body.substr(t1 + 1, t2 - (t1 + 1));
            std::string slice = body.substr(t2 + 1);

            size_t slash = idxTot.find('/');
            if (slash == std::string::npos)
                return true;
            uint32 idx = uint32(strtoul(idxTot.substr(0, slash).c_str(), nullptr, 16));
            uint32 tot = uint32(strtoul(idxTot.substr(slash + 1).c_str(), nullptr, 16));
            // Clamp BEFORE any allocation: tot comes off the wire and sizes the
            // parts vector, so an absurd value is dropped outright.
            if (idx < 1 || tot < 1 || tot > kMaxChunkTot || idx > tot)
                return true;

            std::string key = std::to_string(player->GetGUID().GetCounter()) + ":" +
                              opStr + ":" + mid;
            std::string assembled;
            bool complete = false;
            {
                std::lock_guard<std::mutex> lock(g_inflightMutex);
                uint32 const nowMs = getMSTime();

                // Expiry sweep, piggybacked on frame arrival (no timers): drop any
                // reassembly whose first frame is older than 30s — abandoned.
                for (auto it = g_inflight.begin(); it != g_inflight.end();)
                {
                    if (getMSTimeDiff(it->second.firstMs, nowMs) > kInflightTtlMs)
                        it = g_inflight.erase(it);
                    else
                        ++it;
                }

                auto rit = g_inflight.find(key);
                if (rit == g_inflight.end())
                {
                    // New entry: cap this player at kMaxInflightPerPlayer concurrent
                    // reassemblies (evict their oldest) so op/mid churn can't grow
                    // the map unbounded.
                    std::string const playerPrefix =
                        std::to_string(player->GetGUID().GetCounter()) + ":";
                    uint32 mine = 0;
                    auto oldest = g_inflight.end();
                    for (auto it = g_inflight.begin(); it != g_inflight.end(); ++it)
                    {
                        if (it->first.compare(0, playerPrefix.size(), playerPrefix) != 0)
                            continue;
                        ++mine;
                        if (oldest == g_inflight.end() ||
                            getMSTimeDiff(it->second.firstMs, nowMs) >
                                getMSTimeDiff(oldest->second.firstMs, nowMs))
                            oldest = it;
                    }
                    if (mine >= kMaxInflightPerPlayer && oldest != g_inflight.end())
                        g_inflight.erase(oldest);

                    rit = g_inflight.emplace(key, Reassembly()).first;
                    rit->second.total = tot;
                    rit->second.firstMs = nowMs;
                    rit->second.parts.assign(tot, std::string());
                }
                else if (tot != rit->second.total)
                {
                    // Follow-up frame disagrees with the stored geometry — the
                    // whole reassembly is poisoned; drop it. (idx <= tot == total
                    // already guarantees idx is in range for surviving frames.)
                    g_inflight.erase(rit);
                    return true;
                }

                Reassembly& r = rit->second;
                if (r.parts[idx - 1].empty())
                {
                    r.parts[idx - 1] = slice;
                    ++r.got;
                }
                if (r.got >= r.total)
                {
                    for (std::string const& p : r.parts)
                        assembled += p;
                    g_inflight.erase(rit);
                    complete = true;
                }
            }
            if (complete)
            {
                auto it = g_handlers.find(op);
                if (it != g_handlers.end())
                    it->second(player, assembled);
            }
            return true;
        }

        auto it = g_handlers.find(op);
        if (it != g_handlers.end())
            it->second(player, body);
        return true;
    }

    void ClearPlayer(Player* player)
    {
        std::string prefix = std::to_string(player->GetGUID().GetCounter()) + ":";
        {
            std::lock_guard<std::mutex> lock(g_inflightMutex);
            for (auto it = g_inflight.begin(); it != g_inflight.end();)
            {
                if (it->first.compare(0, prefix.size(), prefix) == 0)
                    it = g_inflight.erase(it);
                else
                    ++it;
            }
        }
        // Drop any still-queued outbound frames for this player.
        ObjectGuid const guid = player->GetGUID();
        std::lock_guard<std::mutex> qlock(g_queueMutex);
        for (auto it = g_sendQueue.begin(); it != g_sendQueue.end();)
        {
            if (it->guid == guid)
                it = g_sendQueue.erase(it);
            else
                ++it;
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat interceptor
// ─────────────────────────────────────────────────────────────────────────────
class LoomCommPlayerScript : public PlayerScript
{
public:
    LoomCommPlayerScript() : PlayerScript("LoomCommPlayerScript") {}

    void OnPlayerBeforeSendChatMessage(Player* player, uint32& /*type*/,
                                       uint32& lang, std::string& msg) override
    {
        if (lang != LANG_ADDON || !player)
            return;
        if (msg.compare(0, kPrefixTab.size(), kPrefixTab) != 0)
            return;

        HandleIncoming(player, msg);
        // Consume: blank the frame so it is not echoed back to the sender.
        msg.clear();
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            ClearPlayer(player);
    }
};

// Drains the throttled outbound queue a few frames per ~100ms so big chunked
// payloads don't arrive as one client-dropped burst.
class LoomCommWorldScript : public WorldScript
{
public:
    LoomCommWorldScript() : WorldScript("LoomCommWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_flushIntervalMs = std::max<uint32>(10, sConfigMgr->GetOption<uint32>("Loom.Comm.FlushIntervalMs", 50));
        g_framesPerFlush  = std::max<uint32>(1,  sConfigMgr->GetOption<uint32>("Loom.Comm.FramesPerFlush", 8));
    }

    void OnUpdate(uint32 diff) override
    {
        m_timer += diff;
        if (m_timer < g_flushIntervalMs)
            return;
        m_timer = 0;
        Loom::FlushSendQueue();
    }

private:
    uint32 m_timer = 0;
};

void AddSC_loom_comm()
{
    new LoomCommPlayerScript();
    new LoomCommWorldScript();
}
