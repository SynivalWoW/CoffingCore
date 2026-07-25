/*
 * mod-dualclass — DualClassAddonComm.cpp
 *
 * Server-side half of the Tier 2 display layer. Listens for the client
 * addon's REQUEST_STATE ping and responds with the player's current
 * dual-class combo name via a whisper-channel addon message (client
 * addons cannot receive SYSTEM-channel addon messages reliably across
 * all 3.3.5a client builds, so WHISPER-to-self is used, matching the
 * client-side listener in CoffingQuest_DualClass.lua).
 *
 * Hook: PlayerScript::OnPlayerChat is NOT used here — addon messages are
 * NOT normal chat and do not route through OnPlayerChat on AC MAIN.
 * Addon comm is handled via the CHAT_MSG_ADDON opcode path, which AC
 * exposes through Player::Whisper with a special addon flag. We use
 * the standard SendAddonMessage-equivalent server helper below.
 */

#include "ScriptMgr.h"
#include "Player.h"
#include "DualClassMgr.h"
#include "WorldSession.h"
#include "WorldPacket.h"
#include "Opcodes.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include <cstdlib>      // strtoul for the PICK:<n> body
#include <string>       // std::string / std::to_string for the STATE payload

namespace
{
    constexpr char const* ADDON_PREFIX = "CQDualClass";

    // The STATE payload is '|'-delimited; strip any delimiter/control chars from a name so a combo or
    // buff name containing '|' or '\t' can't corrupt the wire format the client parses.
    std::string SanitizeField(std::string s)
    {
        for (char& c : s)
            if (c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
        return s;
    }

    // Sends an addon message to a single player via the SMSG_MESSAGECHAT
    // whisper-addon path, matching retail/AC addon comm convention.
    void SendAddonMessageToPlayer(Player* player, std::string const& message)
    {
        if (!player || !player->GetSession())
            return;

        WorldPacket data(SMSG_MESSAGECHAT, 200);
        data << uint8(CHAT_MSG_WHISPER);
        data << uint32(LANG_ADDON);
        data << player->GetGUID();
        data << uint32(0); // flags
        data << player->GetGUID();
        data << uint32(message.length() + 1);
        data << message;
        data << uint8(0);
        player->GetSession()->SendPacket(&data);
    }

    // Build + send the STATE payload for a player's current dual-class assignment.
    //   STATE|<enabled>|<combo>|<activeSlot>|<buffA>|<buffB>|<primaryClass>|<secondaryClass>
    // (APPEND-ONLY: old clients read the first 3/6 fields; fields 7-8 = the combo's two
    // class ids, consumed by the Ascendance talent-tree pane, B3.)
    void SendDualClassState(Player* player)
    {
        if (!player)
            return;
        ObjectGuid::LowType guid = player->GetGUID().GetCounter();
        DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(guid);

        std::string payload;
        if (assignment && assignment->enabled)
        {
            uint8 a = assignment->primaryClass, b = assignment->secondaryClass;
            DualClassMgr::NormalizePair(a, b);
            std::string comboName = SanitizeField(sDualClassMgr->GetComboName(a, b));

            uint8 slot = uint8(assignment->activeBuffSlot);   // 0 NONE / 1 SLOT_A / 2 SLOT_B
            DualClassComboBuff const* bA = sDualClassMgr->GetBuff(a, b, DualClassBuffSlot::SLOT_A);
            DualClassComboBuff const* bB = sDualClassMgr->GetBuff(a, b, DualClassBuffSlot::SLOT_B);
            std::string nameA = SanitizeField(bA ? bA->buffName : "");
            std::string nameB = SanitizeField(bB ? bB->buffName : "");

            payload = std::string(ADDON_PREFIX) + "\tSTATE|1|" + comboName + "|"
                    + std::to_string(uint32(slot)) + "|" + nameA + "|" + nameB
                    + "|" + std::to_string(uint32(assignment->primaryClass))
                    + "|" + std::to_string(uint32(assignment->secondaryClass));
        }
        else
        {
            payload = std::string(ADDON_PREFIX) + "\tSTATE|0|NONE|0|||"
                    + std::to_string(uint32(player->getClass())) + "|0";
        }
        SendAddonMessageToPlayer(player, payload);
    }

    // Rune-state push for a DK-SECONDARY character. The native client RuneFrame is DK-only,
    // so the client renders a custom 6-pip widget from this. Payload:
    //   RUNES|<type0>,<cd0>|...|<type5>,<cd5>   (type 0 blood / 1 unholy / 2 frost / 3 death;
    //   cd = cooldown remaining ms, 0 = ready). Runic Power auto-replicates (UnitPower 6), not pushed.
    void SendRuneState(Player* player)
    {
        if (!player)
            return;
        DualClassAssignment const* a = sDualClassMgr->GetAssignment(player->GetGUID().GetCounter());
        // Only a DK-secondary (native DKs use the stock RuneFrame). A DK-secondary has had
        // InitRunes() called on login/pick, so m_runes is allocated — safe to read.
        if (!a || !a->enabled || a->secondaryClass != CLASS_DEATH_KNIGHT
            || player->getClass() == CLASS_DEATH_KNIGHT)
            return;
        std::string payload = std::string(ADDON_PREFIX) + "\tRUNES";
        for (uint8 i = 0; i < MAX_RUNES; ++i)
            payload += "|" + std::to_string(uint32(player->GetCurrentRune(i)))
                     + "," + std::to_string(player->GetRuneCooldown(i));
        SendAddonMessageToPlayer(player, payload);
    }

    // Creation-time dual-class pick (in-world picker / auto-popup / Loom Hub entry).
    // The glue creation screen can't reach the server in 3.3.5 (no file I/O, no addon
    // comm), so the choice is made in-world at low level and assigned here — a fresh,
    // free pick, NOT the heavy attunement-gated endgame ActivateDualClass (no wipe/reset).
    void HandleCreationPick(Player* player, uint8 secondaryClass)
    {
        if (!player || !player->GetSession())
            return;
        ObjectGuid::LowType guid = player->GetGUID().GetCounter();
        uint8 const primaryClass = player->getClass();

        auto fail = [&](std::string const& why)
        { ChatHandler(player->GetSession()).PSendSysMessage("|cffff5555[Dual-Class]|r {}", why); };

        uint32 const maxLevel = sConfigMgr->GetOption<uint32>("DualClass.Creation.MaxLevel", 10);
        if (uint32(player->GetLevel()) > maxLevel)
        {
            fail("You can only choose your starting dual-class up to level " + std::to_string(maxLevel) +
                 ". At higher levels, dual-classing is earned through the attunement gate.");
            return;
        }

        if (DualClassAssignment const* existing = sDualClassMgr->GetAssignment(guid))
            if (existing->enabled)
            { fail("You already have a dual-class."); return; }

        if (secondaryClass < 1 || secondaryClass > 11 || secondaryClass == 10 || secondaryClass == primaryClass)
        { fail("That is not a valid dual-class choice."); return; }

        // combo must exist (combos are keyed by the normalized pair).
        uint8 a = primaryClass, b = secondaryClass;
        DualClassMgr::NormalizePair(a, b);
        if (sDualClassMgr->GetComboName(a, b).empty())
        { fail("That class combination is not available."); return; }

        if (!sDualClassMgr->AssignDualClass(guid, primaryClass, secondaryClass, "creation"))
        { fail("Failed to assign the dual-class. Contact a GM."); return; }

        // DK secondary picked mid-session: allocate the rune state now (our OnPlayerIsClass
        // hook just turned the rune economy on for this character). A native DK already has runes.
        if (secondaryClass == CLASS_DEATH_KNIGHT && player->getClass() != CLASS_DEATH_KNIGHT)
            player->InitRunes();

        // Grant the level-appropriate signature spells immediately so the player doesn't
        // need to relog (mirrors DualClassPlayerScript's login/level-up grant loop).
        for (auto const& grant : sDualClassMgr->GetUnlockedGrants(secondaryClass, player->GetLevel()))
            if (!player->HasSpell(grant.clonedSpellId))
            {
                player->learnSpell(grant.clonedSpellId);
                CharacterDatabase.Execute(
                    "REPLACE INTO dualclass_character_spells (guid, cloned_spell_id, granted_at_level) VALUES ({}, {}, {})",
                    guid, grant.clonedSpellId, uint32(player->GetLevel()));
            }

        SendDualClassState(player);
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff33ff99[Dual-Class]|r You are now a |cffffd700{}|r! Your dual-class abilities unlock as you level.",
            sDualClassMgr->GetComboName(a, b));
    }
}

class DualClass_AddonComm : public PlayerScript
{
public:
    DualClass_AddonComm() : PlayerScript("DualClass_AddonComm") {}

    // Inbound addon comm — FIXED 2026-07-17.
    //
    // The old code tested `msg != "REQUEST_STATE"` with an EXACT compare, but AC hands this hook the
    // RAW wire, which for a real addon message is "<PREFIX>\t<body>". So the client's
    // SendAddonMessage(ADDON_PREFIX, "REQUEST_STATE", ...) arrived as "CQDualClass\tREQUEST_STATE" and
    // NEVER matched — the whole comm path was dead (that is why dualclass_character sat at 0 rows and
    // the display layer looked broken). We now parse off the prefix and CONSUME the frame, exactly as
    // mod-loom's LoomComm does (LoomComm.cpp:341-346). The old build required a plain-whisper client
    // workaround; with this fix the client uses SendAddonMessage (SEND_MODE = "addon").
    void OnPlayerBeforeSendChatMessage(Player* player, uint32& /*type*/, uint32& lang, std::string& msg) override
    {
        if (lang != LANG_ADDON || !player)
            return;
        static std::string const kPrefixTab = std::string(ADDON_PREFIX) + "\t";
        if (msg.compare(0, kPrefixTab.size(), kPrefixTab) != 0)
            return;
        std::string const body = msg.substr(kPrefixTab.size());

        if (body == "REQUEST_STATE")
        {
            SendDualClassState(player);
            msg.clear();   // CONSUME — else the frame echoes back to the sender
            return;
        }

        // Rune-HUD poll (DK-secondary client): reply with the 6-rune cooldown state.
        if (body == "REQUEST_RUNES")
        {
            SendRuneState(player);
            msg.clear();
            return;
        }

        // Creation-time dual-class pick: "PICK:<secondaryClassId>".
        if (body.compare(0, 5, "PICK:") == 0)
        {
            uint32 sec = uint32(strtoul(body.c_str() + 5, nullptr, 10));
            HandleCreationPick(player, uint8(sec));
            msg.clear();
            return;
        }
    }
};

void AddDualClassAddonCommScripts()
{
    new DualClass_AddonComm();
}
