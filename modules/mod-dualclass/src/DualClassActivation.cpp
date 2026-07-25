/*
 * mod-dualclass — DualClassActivation.cpp
 *
 * The PLAYER-FACING unlock. Until now the only way to get a dual class was the GM
 * command `.dualclass set` (SEC_GAMEMASTER, DualClassCommandScript.cpp) — AssignDualClass
 * had exactly one caller — so `dualclass_character` had 0 rows and the whole system was
 * unreachable by players.
 *
 * GATE (user, 2026-07-17): the player must have attuned 50% of the items their CLASS can
 * use (Loom::Attunement::GetGatePct). Not an NPC hand-out, not a level gate — the grind IS
 * the gate.
 *
 * ACTIVATION IS DESTRUCTIVE BY DESIGN:
 *   • wipes ALL of this character's attunements   (Loom::Attunement::ResetAll)
 *   • resets the character to level 1             (Loom::Prestige::ForceLevelReset)
 *   • resets completed quests
 *   • returns the character to its race/class starting zone (playercreateinfo)
 *   • KEEPS reputations and currencies
 *
 * KNOWN + ACCEPTED (user, 2026-07-17): resetting quests while keeping reputation lets a
 * player re-turn-in quests for reputation again, and mod-loom's GrantQuestRewardAttunes
 * hands out free attunement progress on quest turn-in — so the post-wipe regrind is partly
 * self-refunding. This was raised and explicitly accepted. Do NOT "fix" it without asking.
 *
 * CROSS-MODULE: this calls into mod-loom directly and includes its REAL headers. That is
 * safe here because modules/CMakeLists.txt collects every module's include dirs RECURSIVELY
 * into one shared PUBLIC_INCLUDES for the static `modules` target (CollectIncludeDirectories
 * in src/cmake/macros/AutoCollect.cmake recurses), and CMODULES defaults to `static`
 * (conf/dist/config.sh:78) — mod-torment already calls Loom::Economy::* across the same
 * boundary. We deliberately do NOT copy mod-loom's headers into this module: mod-torment
 * copied LoomEconomy.h/LoomComm.h and those copies are a latent ODR hazard if they drift.
 * If this module is ever built with MODULES=dynamic, these calls will not link.
 */

#include "DualClassMgr.h"
#include "LoomAttunement.h"     // REAL header from mod-loom — never copy it here
#include "LoomPrestige.h"       // REAL header from mod-loom
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DBCStores.h"       // sChrClassesStore — skip the unused class id 10 in the picker
#include "DatabaseEnv.h"
#include "Log.h"
#include "Map.h"             // Map::IsDungeon / IsBattlegroundOrArena — the pre-flight location gate
#include "ObjectMgr.h"
#include "Player.h"
#include "QuestDef.h"
#include "ScriptMgr.h"
#include "ScriptedGossip.h"  // AddGossipItemFor / SendGossipMenuFor / Clear+CloseGossipMenuFor
#include "StringFormat.h"    // Acore::StringFormat — explicit; mod-loom only gets it transitively
#include "World.h"
#include <sstream>
#include <string>
#include <vector>

namespace
{
    bool  g_gateEnable       = true;
    float g_gateAttunePct    = 50.0f;
    bool  g_activationEnable = true;

    // ── Gate ──────────────────────────────────────────────────────────────────────────────
    // One function, one place. Both the gossip and any future comm opcode go through this —
    // never trust a client-supplied percentage.
    bool CanActivateDualClass(Player* p, std::string& why)
    {
        if (!g_gateEnable)
        {
            why = "Dual-Class activation is currently disabled.";
            return false;
        }
        if (!p)
            return false;
        if (sDualClassMgr->HasActiveDualClass(p->GetGUID().GetCounter()))
        {
            why = "You already have a dual class.";
            return false;
        }

        float pct = Loom::Attunement::GetGatePct(p);
        if (pct + 0.0001f < g_gateAttunePct)
        {
            why = Acore::StringFormat(
                "You must attune {:.0f}%% of the gear your class can use. You are at {:.1f}%% ({} of {}).",
                g_gateAttunePct, pct,
                Loom::Attunement::GetAttunedCount(p), Loom::Attunement::GetAttunableTotalFor(p));
            return false;
        }
        return true;
    }

    // ── Snapshot (the ONLY undo path — always taken BEFORE anything destructive) ───────────
    uint32 SnapshotActivation(Player* p, uint8 secondaryClass, float gatePct,
                              std::string const& attunedBlob, uint32 attunedCount,
                              std::string const& questBlob, uint32 questCount)
    {
        ObjectGuid::LowType guid = p->GetGUID().GetCounter();
        uint32 account = p->GetSession() ? p->GetSession()->GetAccountId() : 0;

        CharacterDatabase.Execute(
            "INSERT INTO dualclass_activation_log "
            "(guid, account_id, gate_pct, level_before, primary_class, secondary_class, "
            " attuned_count, attuned_blob, quests_count, quests_blob) "
            "VALUES ({}, {}, {}, {}, {}, {}, {}, '{}', {}, '{}')",
            guid, account, gatePct, uint32(p->GetLevel()), uint32(p->getClass()), uint32(secondaryClass),
            attunedCount, attunedBlob, questCount, questBlob);

        return guid;
    }

    // Serialize the attunement set BEFORE the wipe so a GM can restore it.
    void BuildAttunedBlob(ObjectGuid::LowType guid, std::string& out, uint32& count)
    {
        std::ostringstream ss;
        count = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry, progress, forged_tier FROM character_loom_attunement WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                ss << f[0].Get<uint32>() << ':' << uint32(f[1].Get<uint8>()) << ':' << uint32(f[2].Get<uint8>()) << ';';
                ++count;
            } while (r->NextRow());
        }
        out = ss.str();
    }

    // ── Quest reset ───────────────────────────────────────────────────────────────────────
    // getRewardedQuests() must be COPIED before erasing — RemoveRewardedQuest mutates the
    // very container we would be iterating.
    uint32 ResetCompletedQuests(Player* p, std::string& blobOut)
    {
        std::vector<uint32> ids;
        ids.reserve(p->getRewardedQuests().size());
        for (uint32 qid : p->getRewardedQuests())
            ids.push_back(qid);

        std::ostringstream ss;
        for (uint32 qid : ids)
        {
            ss << qid << ' ';
            p->RemoveRewardedQuest(qid);      // flags the row for DELETE at save
            p->RemoveActiveQuest(qid, false);
        }
        blobOut = ss.str();
        return uint32(ids.size());
    }

    // ── The activation ────────────────────────────────────────────────────────────────────
    bool ActivateDualClass(Player* p, uint8 secondaryClass, std::string& why)
    {
        if (!g_activationEnable)
        {
            why = "Dual-Class activation is currently disabled.";
            return false;
        }
        if (!CanActivateDualClass(p, why))
            return false;

        // Pre-flight. Bail with a message rather than leaving a half-applied character.
        if (p->IsInCombat())      { why = "You cannot do this in combat.";        return false; }
        if (!p->IsAlive())        { why = "You cannot do this while dead.";       return false; }
        if (p->GetMap() && (p->GetMap()->IsDungeon() || p->GetMap()->IsBattlegroundOrArena()))
        {
            why = "You cannot do this inside a dungeon or battleground.";
            return false;
        }
        uint8 primaryClass = p->getClass();
        if (secondaryClass == 0 || secondaryClass > MAX_CLASSES || secondaryClass == primaryClass)
        {
            why = "That is not a valid second class.";
            return false;
        }

        ObjectGuid::LowType guid = p->GetGUID().GetCounter();
        float gatePct = Loom::Attunement::GetGatePct(p);

        // 1) SNAPSHOT FIRST. Everything below destroys earned progress; this is the undo path.
        std::string attunedBlob; uint32 attunedCount = 0;
        BuildAttunedBlob(guid, attunedBlob, attunedCount);

        // 2) Quest reset BEFORE the level reset — quest state is level-independent, and doing it
        //    after SetLevel(1) risks level-validation paths rejecting rows.
        std::string questBlob; uint32 questCount = 0;

        // Snapshot is written before the wipes; quest blob is filled first so it is captured.
        questCount = ResetCompletedQuests(p, questBlob);
        SnapshotActivation(p, secondaryClass, gatePct, attunedBlob, attunedCount, questBlob, questCount);

        // 3) Wipe attunements (mod-loom owns the data + the dirty-flag/monotonic-flush hazard).
        uint32 wiped = Loom::Attunement::ResetAll(p, "dualclass-activation");

        // 4) Level reset — explicitly NOT a real prestige: bumpRank=false (must not grant
        //    rank-gated perks, e.g. the rank>=10 bagged-attune accrual) and bankEmbers=false
        //    (the free ember banking belongs to a real prestige only).
        Loom::Prestige::ForceLevelReset(p, /*bumpRank=*/false, /*bankEmbers=*/false, "dualclass-activation");

        // 5) Grant the dual class.
        if (!sDualClassMgr->AssignDualClass(guid, primaryClass, secondaryClass, "<attunement-gate>"))
        {
            why = "Failed to assign the dual class. Your progress snapshot was saved — contact a GM.";
            LOG_ERROR("module.dualclass",
                      "ACTIVATION FAILED AFTER WIPE for guid {} — snapshot exists in dualclass_activation_log.", guid);
            return false;
        }

        CharacterDatabase.Execute(
            "UPDATE dualclass_character SET activated_by_gate = 1 WHERE guid = {}", guid);

        // 6) Send the now-level-1 character back to its STARTING ZONE — the exact spot a brand-new
        //    character of this race+class spawns (playercreateinfo, via sObjectMgr->GetPlayerInfo).
        //    Uses the PRIMARY class (characters.class is unchanged by dual-class), so a Death Knight
        //    returns to Ebon Hold and everyone else to their racial newbie zone.
        bool teleported = false;
        if (PlayerInfo const* info = sObjectMgr->GetPlayerInfo(p->getRace(), primaryClass))
            teleported = p->TeleportTo(info->mapId, info->positionX, info->positionY, info->positionZ, info->orientation);

        LOG_INFO("module.dualclass",
                 "DUAL-CLASS ACTIVATED: {} (guid {}) primary {} + secondary {} at gate {:.1f}% — "
                 "wiped {} attunes, reset {} quests, level -> 1 (no prestige rank), teleport-home={}.",
                 p->GetName(), guid, uint32(primaryClass), uint32(secondaryClass), gatePct, wiped, questCount,
                 teleported ? "ok" : "skipped");

        ChatHandler(p->GetSession()).PSendSysMessage(
            "|cff33ff99[Dual-Class]|r Activated. Your attunements were reset, your quests were reset, you "
            "are level 1 again, and you have been returned to your starting zone. Reputations and currencies "
            "were kept.");
        return true;
    }
}

// ── Public entry for the gossip NPC / any future comm opcode ──────────────────────────────
bool DualClass_CanActivate(Player* p, std::string& why) { return CanActivateDualClass(p, why); }
bool DualClass_Activate(Player* p, uint8 secondaryClass, std::string& why)
{
    return ActivateDualClass(p, secondaryClass, why);
}

// ── The gossip NPC ────────────────────────────────────────────────────────────────────────
// Appearance: the VOIDWALKER model (creature 1860 -> CreatureDisplayID 1132), per the user.
// See dualclass_activation_world.sql for creature_template + creature_template_model.
//
// Flow is deliberately THREE steps, because activation destroys earned progress:
//   hello  -> shows the gate status (and refuses early if not met)
//   pick   -> choose the second class
//   confirm-> a native popup spelling out the exact losses, then activate
namespace
{
    constexpr uint32 GOSSIP_TEXT_DUALCLASS = 68;   // generic "greetings" npc_text; safe stock id

    constexpr uint32 ACT_OPEN_PICKER = 1000;
    constexpr uint32 ACT_PICK_BASE   = 2000;       // + classId
    constexpr uint32 ACT_CONFIRM_BASE= 3000;       // + classId

    char const* ClassName(uint8 c)
    {
        switch (c)
        {
            case CLASS_WARRIOR:      return "Warrior";
            case CLASS_PALADIN:      return "Paladin";
            case CLASS_HUNTER:       return "Hunter";
            case CLASS_ROGUE:        return "Rogue";
            case CLASS_PRIEST:       return "Priest";
            case CLASS_DEATH_KNIGHT: return "Death Knight";
            case CLASS_SHAMAN:       return "Shaman";
            case CLASS_MAGE:         return "Mage";
            case CLASS_WARLOCK:      return "Warlock";
            case CLASS_DRUID:        return "Druid";
            default:                 return "Unknown";
        }
    }
}

class npc_dualclass_activator : public CreatureScript
{
public:
    npc_dualclass_activator() : CreatureScript("npc_dualclass_activator") {}

    bool OnGossipHello(Player* player, Creature* creature) override
    {
        ClearGossipMenuFor(player);

        std::string why;
        bool eligible = CanActivateDualClass(player, why);

        float pct     = Loom::Attunement::GetGatePct(player);
        uint32 got    = Loom::Attunement::GetAttunedCount(player);
        uint32 total  = Loom::Attunement::GetAttunableTotalFor(player);

        AddGossipItemFor(player, GOSSIP_ICON_CHAT,
            Acore::StringFormat("Attunement: {:.1f}% ({} of {} items your class can use)", pct, got, total),
            GOSSIP_SENDER_MAIN, 0);

        if (eligible)
        {
            AddGossipItemFor(player, GOSSIP_ICON_TALK,
                Acore::StringFormat("I am ready. Bind a second class to me. (requires {:.0f}%)", g_gateAttunePct),
                GOSSIP_SENDER_MAIN, ACT_OPEN_PICKER);
        }
        else
        {
            AddGossipItemFor(player, GOSSIP_ICON_CHAT, why, GOSSIP_SENDER_MAIN, 0);
        }

        SendGossipMenuFor(player, GOSSIP_TEXT_DUALCLASS, creature->GetGUID());
        return true;
    }

    bool OnGossipSelect(Player* player, Creature* creature, uint32 /*sender*/, uint32 action) override
    {
        ClearGossipMenuFor(player);

        if (action == 0)   // informational rows just re-open
            return OnGossipHello(player, creature);

        if (action == ACT_OPEN_PICKER)
        {
            std::string why;
            if (!CanActivateDualClass(player, why))   // re-check: never trust the menu state
            {
                ChatHandler(player->GetSession()).PSendSysMessage("|cffff4444[Dual-Class]|r {}", why);
                CloseGossipMenuFor(player);
                return true;
            }
            for (uint8 c = 1; c <= MAX_CLASSES; ++c)
            {
                if (c == player->getClass()) continue;
                if (!sChrClassesStore.LookupEntry(c)) continue;   // skips the unused class id 10
                AddGossipItemFor(player, GOSSIP_ICON_TRAINER, ClassName(c), GOSSIP_SENDER_MAIN, ACT_PICK_BASE + c);
            }
            SendGossipMenuFor(player, GOSSIP_TEXT_DUALCLASS, creature->GetGUID());
            return true;
        }

        if (action > ACT_PICK_BASE && action < ACT_PICK_BASE + 100)
        {
            uint8 c = uint8(action - ACT_PICK_BASE);
            // The popup variant renders a native confirmation dialog. Spell out EVERY loss — this
            // deletes attunement progress, quests and levels, and only a GM can restore it.
            AddGossipItemFor(player, GOSSIP_ICON_TALK,
                Acore::StringFormat("Bind {} to me.", ClassName(c)),
                GOSSIP_SENDER_MAIN, ACT_CONFIRM_BASE + c,
                Acore::StringFormat(
                    "Bind {} as your second class?\n\n"
                    "THIS CANNOT BE UNDONE:\n"
                    "- ALL of your attunements are wiped\n"
                    "- ALL of your completed quests are reset\n"
                    "- You are returned to level 1 in your starting zone\n\n"
                    "Your reputations and currencies are kept.", ClassName(c)),
                0, false);
            AddGossipItemFor(player, GOSSIP_ICON_CHAT, "Let me reconsider.", GOSSIP_SENDER_MAIN, 0);
            SendGossipMenuFor(player, GOSSIP_TEXT_DUALCLASS, creature->GetGUID());
            return true;
        }

        if (action > ACT_CONFIRM_BASE && action < ACT_CONFIRM_BASE + 100)
        {
            uint8 c = uint8(action - ACT_CONFIRM_BASE);
            std::string why;
            if (!ActivateDualClass(player, c, why))
                ChatHandler(player->GetSession()).PSendSysMessage("|cffff4444[Dual-Class]|r {}", why);
            CloseGossipMenuFor(player);
            return true;
        }

        CloseGossipMenuFor(player);
        return true;
    }
};

class DualClass_ActivationWorldScript : public WorldScript
{
public:
    DualClass_ActivationWorldScript() : WorldScript("DualClass_ActivationWorldScript") {}

    void OnAfterConfigLoad(bool /*reload*/) override
    {
        g_gateEnable       = sConfigMgr->GetOption<bool>("DualClass.Gate.Enable", true);
        g_gateAttunePct    = sConfigMgr->GetOption<float>("DualClass.Gate.AttunePct", 50.0f);
        g_activationEnable = sConfigMgr->GetOption<bool>("DualClass.Activation.Enable", true);

        LOG_INFO("module.dualclass",
                 "mod-dualclass: activation gate {} at {:.1f}% attunement (activation {}). "
                 "Activation is DESTRUCTIVE: wipes attunements, resets quests, level -> 1 "
                 "(no prestige rank); keeps reputations + currencies.",
                 g_gateEnable ? "ENABLED" : "DISABLED", g_gateAttunePct,
                 g_activationEnable ? "ENABLED" : "DISABLED");
    }
};

void AddDualClassActivationScripts()
{
    new DualClass_ActivationWorldScript();
    new npc_dualclass_activator();
}
