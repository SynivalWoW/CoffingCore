#include "LoomComm.h"
#include "LoomTormentRules.h"
#include "LoomWire.h"
#include "LoomOutbox.h"
#include "Chat.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "QueryResult.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "Timer.h"
#include "WorldPacket.h"

#include <mutex>
#include <string_view>
#include <unordered_map>
#include <utility>

namespace
{
std::unordered_map<uint32, Loom::Handler> handlers;
LoomWire::Reassembler inbound;
LoomWire::Outbox outbound;
std::mutex inboundMutex;
std::mutex outboundMutex;
constexpr uint32 CapabilitiesOpcode = 2950;
constexpr uint32 HubFeaturesOpcode = 2959;
constexpr uint32 TormentStartOpcode = 2976;

std::string TormentTierName(uint8 tier)
{
    static char const* const names[] = {
        "Normal", "Torment I", "Torment II", "Torment III", "Torment IV", "Torment V",
        "Torment VI", "Torment VII", "Torment VIII", "Torment IX", "Torment X"
    };
    return names[tier <= 10 ? tier : 0];
}

void MaybePromptTormentStart(Player* player)
{
    QueryResult result = CharacterDatabase.Query(
        "SELECT `loom_torment_choice` FROM `characters` WHERE `guid` = {}",
        player->GetGUID().GetCounter());
    if (result && result->Fetch()[0].Get<uint8>() == 255)
        Loom::Send(player, TormentStartOpcode, "");
}

class LoomPlayers final : public PlayerScript
{
public:
    LoomPlayers() : PlayerScript("loom_addon_transport",
        {PLAYERHOOK_CAN_PLAYER_USE_PRIVATE_CHAT, PLAYERHOOK_ON_LOGOUT}) { }

    bool OnPlayerCanUseChat(Player* player, uint32 type, uint32 language, std::string& message,
        Player* receiver) override
    {
        if (type != CHAT_MSG_WHISPER || language != LANG_ADDON ||
            !std::string_view(message).starts_with(LoomWire::Prefix))
            return true;

        if (receiver != player)
            return false;

        if (std::optional<LoomWire::Frame> frame = LoomWire::Decode(message))
        {
            std::optional<LoomWire::Message> complete;
            {
                std::lock_guard lock(inboundMutex);
                complete = inbound.Accept(player->GetGUID().GetRawValue(), *frame, getMSTime());
            }
            if (complete)
            {
                auto const handler = handlers.find(complete->opcode);
                if (handler != handlers.end())
                    handler->second(player, complete->body);
            }
        }

        return false;
    }

    void OnPlayerLogout(Player* player) override
    {
        uint64 guid = player->GetGUID().GetRawValue();
        {
            std::lock_guard lock(inboundMutex);
            inbound.Forget(guid);
        }
        {
            std::lock_guard lock(outboundMutex);
            outbound.Forget(guid);
        }
    }
};

class LoomFlush final : public WorldScript
{
public:
    LoomFlush() : WorldScript("loom_addon_flush", {WORLDHOOK_ON_UPDATE}) { }

    void OnUpdate(uint32 diff) override
    {
        pruneElapsed += diff;
        if (pruneElapsed >= 5000)
        {
            pruneElapsed = 0;
            std::lock_guard lock(inboundMutex);
            inbound.Prune(getMSTime());
        }

        elapsed += diff;
        if (elapsed < 50)
            return;
        elapsed = 0;

        std::vector<LoomWire::QueuedFrame> batch;
        {
            std::lock_guard lock(outboundMutex);
            batch = outbound.Drain(8);
        }

        for (LoomWire::QueuedFrame const& frame : batch)
        {
            if (Player* player = ObjectAccessor::FindPlayer(ObjectGuid(frame.player)))
            {
                WorldPacket packet;
                ChatHandler::BuildChatPacket(packet, CHAT_MSG_WHISPER, LANG_ADDON,
                    player, player, frame.wire);
                player->SendDirectMessage(&packet);
            }
        }
    }

private:
    uint32 elapsed = 0;
    uint32 pruneElapsed = 0;
};
}

namespace Loom
{
bool RegisterHandler(uint32 opcode, Handler handler)
{
    if (!handler || handlers.contains(opcode))
    {
        LOG_ERROR("module.loom", "Rejected duplicate or empty addon handler for opcode {}", opcode);
        return false;
    }

    handlers.emplace(opcode, std::move(handler));
    return true;
}

void Send(Player* player, uint32 opcode, std::string const& body)
{
    if (!player || !player->GetSession())
        return;

    std::string wire = std::string(LoomWire::Prefix) + std::to_string(opcode) + "\t" + body;
    if (LoomWire::NeedsChunk(wire, body))
    {
        std::lock_guard lock(outboundMutex);
        if (!outbound.Queue(player->GetGUID().GetRawValue(), opcode, body))
            LOG_ERROR("module.loom", "Rejected oversized addon reply for opcode {} ({} bytes)", opcode, wire.size());
        return;
    }

    WorldPacket packet;
    ChatHandler::BuildChatPacket(packet, CHAT_MSG_WHISPER, LANG_ADDON, player, player, wire);
    player->SendDirectMessage(&packet);
}
}

void AddSC_loom_comm()
{
    // Starts a tier transfer; the stored tier changes only after admission.
    Loom::RegisterHandler(2970, [](Player* player, std::string const& body)
    {
        using namespace Loom::Torment;
        if (body.empty())
        {
            Loom::Send(player, 2970, "Active difficulty: " + TormentTierName(player->GetTormentTier()));
            return;
        }
        Map const* map = player->FindMap();
        Conditions const state{
            player->IsAlive(), player->IsInCombat(),
            !player->IsInWorld() || player->IsBeingTeleported() || player->IsInFlight() ||
                player->GetTransport() || player->GetVehicle(),
            map && map->IsWorldMap() && !map->Instanceable() && !map->IsScriptedPrivateInstance(),
            player->HasPlayerFlag(PLAYER_FLAGS_RESTING)
        };
        Decision const decision = Decide(body, Tier(player->GetTormentTier()), state);
        if (decision == Decision::Eligible)
        {
            Tier requested{Tier::Normal};
            ParseWireTier(body, requested);
            if (!player->BeginTormentOutdoorTransfer(uint8(requested)))
                return Loom::Send(player, 2970, std::string(DecisionMessage(Decision::Transit)));
        }
        Loom::Send(player, 2970, std::string(DecisionMessage(decision)));
    });
    // First-login difficulty choice. The sentinel 255 is set by the characters
    // migration for new rows; existing characters were stamped with 1 (chosen).
    Loom::RegisterHandler(TormentStartOpcode, [](Player* player, std::string const& body)
    {
        if (body != "normal" && body != "torment")
            return;

        if (body == "torment" && !player->BeginTormentInitialTransfer())
        {
            Loom::Send(player, TormentStartOpcode, "failed");
            return; // Keep the sentinel so the choice is offered again next login.
        }

        CharacterDatabase.DirectExecute(
            "UPDATE `characters` SET `loom_torment_choice` = 1 WHERE `guid` = {}",
            player->GetGUID().GetCounter());
        Loom::Send(player, TormentStartOpcode, body);
    });
    Loom::RegisterHandler(CapabilitiesOpcode, [](Player* player, std::string const& body)
    {
        if (body.empty())
            Loom::Send(player, CapabilitiesOpcode, std::string(LoomWire::CapabilitiesReply()));
        MaybePromptTormentStart(player);
    });
    Loom::RegisterHandler(HubFeaturesOpcode, [](Player* player, std::string const& body)
    {
        if (!body.empty())
            return;

        std::string features = "1";
        features += "|torment_preview";
        if (handlers.contains(2960) && handlers.contains(2961))
            features += "|paragon";
        if (handlers.contains(2963) && handlers.contains(2964))
            features += "|dual_class";
        if (handlers.contains(2972) && handlers.contains(2973))
            features += "|secondary_talents";
        if (handlers.contains(2974))
            features += "|secondary_catalog";
        if (handlers.contains(2977))
            features += "|secondary_board";
        if (handlers.contains(2978))
            features += "|hero_constellation";
        if (handlers.contains(2966) && handlers.contains(2967))
            features += "|auto_loot";
        if (handlers.contains(TormentStartOpcode))
            features += "|torment_start";
        Loom::Send(player, HubFeaturesOpcode, features);
    });
    new LoomPlayers();
    new LoomFlush();
}
