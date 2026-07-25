/*
 * mod-loom — LoomMisc.cpp   (see LoomMisc.h)
 *
 * Ebonhold misc systems: version check, GM tickets, the 5-slot spec dropdown,
 * the Intensity escalation meter, and the generic action tracker backing the
 * paid "Clear IDs" instance reset on the Raid social tab.
 *
 * Wire formats (must match the Loom addon exactly):
 *   SS 33  SEND_WRONG_PATCH             "<requiredVersion>" — MISMATCH ONLY (the
 *          popup is undismissable; never send to an up-to-date client)
 *   SS 520 SEND_GM_TICKET_CREATE_RESULT "OK,<ticketId>" / "FAIL,<reason>"
 *   SS 32  SEND_PLAYER_SPEC_INDEX       "<specIndex>" 1..5 (reply to CS 24, and
 *          authoritative confirmation/correction of CS 23)
 *   SS 30  SEND_PLAYER_INTENSITY_POINTS "<intensity>;<reaperAreaName>;<cdFlag>"
 *          EXACTLY 3 ';' fields; reaperAreaName "0" = not spawned; cdFlag "1" =
 *          accept-higher-intensity on cooldown. Reply to CS 22 + unsolicited push.
 *   SS 700 SEND_ACTION_TRACKER_INFO     "<actionId>,<count>,<nextResetTime>" —
 *          3 comma-separated PURE-DIGIT fields, actionId echoes the request
 *   SS 701 SEND_INSTANCE_RESET_RESULT   "<code>,<cost>" — ALWAYS 2 digit fields;
 *          0=ok 1=in dungeon 2=no lockouts 3=too poor 5=in combat 6=in group
 *
 * Instance reset cost mirrors the client display formula EXACTLY:
 *   cost = 50000 * 5^count, capped at 2147483647 (instance_reset_service.lua).
 * The cost is charged from the CURRENT-RUN Rune Embers (account wallet `pending`,
 * the same pool LoomEconomy reports as field 1 of SS 13 run data).
 */
#include "LoomMisc.h"
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "LoomSkillTree.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "GameTime.h"
#include "InstanceSaveMgr.h"
#include "Language.h"
#include "Log.h"
#include "Map.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "TicketMgr.h"
#include "World.h"
#include <algorithm>
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace
{
    bool g_enabled = true;

    struct MiscConfig
    {
        std::string requiredVersion;          // "" = accept every client version
        uint32 maxIntensity     = 475;        // client MAX_INTENSITY (constants.lua:15)
        uint32 intensityPerKill = 5;          // gain per qualifying creature kill
        uint32 decayPerTick     = 5;          // out-of-combat decay per tick
        uint32 tickSecs         = 2;          // decay / cooldown tick cadence
        uint32 cooldownSecs     = 600;        // accept-higher-intensity cooldown
        uint32 actionPeriod     = 604800;     // action-tracker window (weekly)
    };
    MiscConfig g_cfg;

    // Client intensity tier thresholds (constants.lua:18-22). The Soul Swap
    // button only ever shows at >= tier 3 (275), so accepting always jumps to
    // the NEXT threshold (400, then 475).
    constexpr uint32 INTENSITY_THRESHOLDS[] = { 75, 200, 275, 400, 475 };
    constexpr uint32 INTENSITY_GATE        = 275;   // client-side show gate, enforced

    // Action tracker ids (constants.lua:5-7) — only INSTANCE_RESET exists today,
    // but the table/handlers stay generic per the contract.
    constexpr uint32 ACTION_INSTANCE_RESET = 1;

    // Instance reset cost: BASE_COST * COST_MULTIPLIER^count, INT32-capped
    // (constants.lua:9-12 / instance_reset_service.lua:28-37).
    constexpr uint64 RESET_BASE_COST = 50000;
    constexpr uint64 RESET_COST_MULT = 5;
    constexpr uint64 RESET_COST_CAP  = 2147483647;

    // ── helpers ────────────────────────────────────────────────────────────────
    uint64 NowSecs()
    {
        return uint64(GameTime::GetGameTime().count());
    }

    // Protect the wire framing: bodies are split on , ; | and tabs (mirrors
    // LoomEnchants::Sanitize).
    void Sanitize(std::string& s)
    {
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    std::string Trim(std::string const& s)
    {
        size_t b = s.find_first_not_of(" \t\r\n");
        if (b == std::string::npos)
            return "";
        size_t e = s.find_last_not_of(" \t\r\n");
        return s.substr(b, e - b + 1);
    }

    // ── per-character live intensity state ────────────────────────────────────
    struct MiscState
    {
        ObjectGuid guid;                 // full guid for ObjectAccessor lookups
        uint32 intensity   = 0;
        uint64 cooldownEnd = 0;          // unix secs; 0 = accept-higher ready
        bool   dirty       = false;      // needs a DB flush
    };
    std::unordered_map<uint32, MiscState> g_state;   // guidLow -> state

    void PersistIntensity(uint32 guidLow, MiscState& st)
    {
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_misc_intensity (guid, intensity, cooldown_end) "
            "VALUES ({}, {}, {})",
            guidLow, st.intensity, st.cooldownEnd);
        st.dirty = false;
    }

    void LoadState(Player* player)
    {
        uint32 guidLow = player->GetGUID().GetCounter();
        MiscState st;
        st.guid = player->GetGUID();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT intensity, cooldown_end FROM character_loom_misc_intensity "
                "WHERE guid = {}", guidLow))
        {
            Field* f = r->Fetch();
            st.intensity   = std::min(f[0].Get<uint32>(), g_cfg.maxIntensity);
            st.cooldownEnd = f[1].Get<uint64>();
        }
        else
            CharacterDatabase.Execute(
                "INSERT IGNORE INTO character_loom_misc_intensity (guid, intensity, cooldown_end) "
                "VALUES ({}, 0, 0)", guidLow);
        g_state[guidLow] = st;
    }

    MiscState& StateOf(Player* player)
    {
        uint32 guidLow = player->GetGUID().GetCounter();
        auto it = g_state.find(guidLow);
        if (it == g_state.end())
        {
            LoadState(player);
            it = g_state.find(guidLow);
        }
        return it->second;
    }

    // SS 30 — EXACTLY 3 ';' fields: "<intensity>;<reaperAreaName>;<cooldownFlag>".
    // Field 2 literal "0" = Reaper not spawned (no Reaper in this port).
    void PushIntensity(Player* player, MiscState const& st, uint64 now)
    {
        bool onCooldown = st.cooldownEnd > now;
        Loom::Send(player, Loom::SS::SEND_PLAYER_INTENSITY_POINTS,
                   std::to_string(st.intensity) + ";0;" + (onCooldown ? "1" : "0"));
    }

    // ── (a) version check — CS 29 -> SS 33 on MISMATCH ONLY ───────────────────
    void OnVersionCheck(Player* player, std::string const& body)
    {
        if (!player)
            return;
        if (g_cfg.requiredVersion.empty())
            return;                                  // "" = accept all clients
        if (Trim(body) == g_cfg.requiredVersion)
            return;                                  // up to date: send NOTHING
        Loom::Send(player, Loom::SS::SEND_WRONG_PATCH, g_cfg.requiredVersion);
    }

    // ── (b) GM ticket — CS 320 -> SS 520 ──────────────────────────────────────
    // "Update" and "create" are intentionally the same operation: any open
    // ticket for the character is force-closed, then a fresh one is created.
    void OnCreateTicket(Player* player, std::string const& body)
    {
        if (!player || !player->GetSession())
            return;

        std::string text = Trim(body);
        if (text.empty())
        {
            Loom::Send(player, Loom::SS::SEND_GM_TICKET_CREATE_RESULT,
                       "FAIL,Ticket text is empty");
            return;
        }
        if (text.size() > 1990)                      // client MAX_TICKET_LEN
            text.resize(1990);

        if (GmTicket* old = sTicketMgr->GetTicketByPlayer(player->GetGUID()))
            sTicketMgr->CloseTicket(old->GetId(), player->GetGUID());

        GmTicket* ticket = new GmTicket(player);
        ticket->SetPosition(player->GetMapId(), player->GetPositionX(),
                            player->GetPositionY(), player->GetPositionZ());
        ticket->SetMessage(text);
        ticket->SetGmAction(0, false);
        sTicketMgr->AddTicket(ticket);
        sTicketMgr->UpdateLastChange(ticket);

        ChatHandler(nullptr).SendGMText(LANG_COMMAND_TICKETNEW,
                                        player->GetName(), ticket->GetId());

        // Success literal MUST be exactly "OK,<id>" (customTicket.lua:62).
        Loom::Send(player, Loom::SS::SEND_GM_TICKET_CREATE_RESULT,
                   "OK," + std::to_string(ticket->GetId()));
    }

    // ── (c) spec switch — CS 23 / CS 24 -> SS 32 ──────────────────────────────
    // v1 maps the 5-entry talent-frame dropdown onto the skill-tree loadouts:
    // spec index N = the Nth loadout ordered by loadout_id (1-based). CS 25
    // (reset talent tree) is owned by LoomSkillTree — NOT registered here.
    std::vector<std::pair<uint32 /*loadoutId*/, bool /*active*/>> LoadLoadoutRows(uint32 guidLow)
    {
        std::vector<std::pair<uint32, bool>> rows;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT loadout_id, is_active FROM character_loom_skilltree_loadouts "
                "WHERE guid = {} ORDER BY loadout_id", guidLow))
        {
            do
            {
                Field* f = r->Fetch();
                rows.emplace_back(f[0].Get<uint32>(), f[1].Get<uint8>() != 0);
            } while (r->NextRow());
        }
        return rows;
    }

    uint32 ActiveSpecIndex(uint32 guidLow)
    {
        // Spec slots are the RESERVED loadout_ids 1..5 (1:1), not ordinal rows —
        // LoomSkillTree seeds those rows on login. Return the active slot's id
        // directly so deleting/renaming a slot can never re-index the others.
        std::vector<std::pair<uint32, bool>> rows = LoadLoadoutRows(guidLow);
        for (auto const& row : rows)
            if (row.second && row.first >= 1 && row.first <= 5)
                return row.first;                            // client accepts 1..5 only
        return 1;   // no loadouts / none active -> slot 1
    }

    void SendSpecIndex(Player* player, uint32 index)
    {
        Loom::Send(player, Loom::SS::SEND_PLAYER_SPEC_INDEX, std::to_string(index));
    }

    void OnCurrentSpec(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendSpecIndex(player, ActiveSpecIndex(player->GetGUID().GetCounter()));
    }

    void OnApplySpecs(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guidLow = player->GetGUID().GetCounter();
        uint32 index   = uint32(strtoul(body.c_str(), nullptr, 10));

        // The spec slot IS the reserved loadout_id (1..5) — switch in-place by id,
        // not by ordinal row position. SelectLoadout returns false if the reserved
        // row is somehow missing (it is seeded on login), in which case SS 32
        // corrects the optimistic UI back to the real active slot.
        if (index < 1 || index > 5)
        {
            SendSpecIndex(player, ActiveSpecIndex(guidLow));
            return;
        }

        // Route through the skill tree's select logic so the loadout's build
        // spells are actually learned/unlearned (and the Worldsoul panel state
        // re-pushed) — not just the is_active flag flipped in the DB.
        if (Loom::SkillTree::SelectLoadout(player, index))
            SendSpecIndex(player, index);                        // authoritative confirmation
        else
            SendSpecIndex(player, ActiveSpecIndex(guidLow));     // correction on failure
    }

    // ── (d) intensity — CS 22 / CS 32 -> SS 30 ────────────────────────────────
    void OnIntensityReq(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        PushIntensity(player, StateOf(player), NowSecs());
    }

    void OnAcceptHigher(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        MiscState& st = StateOf(player);
        uint64 now = NowSecs();

        // Server-side enforcement of the client gate: >= tier 3 and off cooldown.
        if (st.intensity >= INTENSITY_GATE && st.cooldownEnd <= now)
        {
            uint32 target = g_cfg.maxIntensity;
            for (uint32 t : INTENSITY_THRESHOLDS)
                if (t > st.intensity)
                {
                    target = t;
                    break;
                }
            st.intensity   = std::min(target, g_cfg.maxIntensity);
            st.cooldownEnd = now + g_cfg.cooldownSecs;
            PersistIntensity(player->GetGUID().GetCounter(), st);
        }

        // No dedicated reply opcode — the next SS 30 push is the only feedback;
        // it carries cooldownFlag "1" while the new bracket's cooldown runs.
        PushIntensity(player, st, now);
    }

    // ── (e) action tracker — CS 600 -> SS 700 ─────────────────────────────────
    struct ActionRow
    {
        uint32 count     = 0;
        uint64 nextReset = 0;
    };

    void SaveAction(uint32 guidLow, uint32 actionId, ActionRow const& row)
    {
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_misc_actions (guid, action_id, `count`, next_reset_time) "
            "VALUES ({}, {}, {}, {})",
            guidLow, actionId, row.count, row.nextReset);
    }

    // Load (creating on first touch) and roll the periodic window forward.
    ActionRow LoadAction(uint32 guidLow, uint32 actionId)
    {
        ActionRow row;
        uint64 now = NowSecs();
        bool found = false;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT `count`, next_reset_time FROM character_loom_misc_actions "
                "WHERE guid = {} AND action_id = {}", guidLow, actionId))
        {
            Field* f = r->Fetch();
            row.count     = f[0].Get<uint32>();
            row.nextReset = f[1].Get<uint64>();
            found = true;
        }

        if (!found)
        {
            row.count     = 0;
            row.nextReset = now + g_cfg.actionPeriod;
            SaveAction(guidLow, actionId, row);
        }
        else if (row.nextReset && now >= row.nextReset)
        {
            row.count = 0;
            while (row.nextReset <= now)
                row.nextReset += g_cfg.actionPeriod;
            SaveAction(guidLow, actionId, row);
        }
        return row;
    }

    // SS 700 — "<actionId>,<count>,<nextResetTime>", all pure digits, actionId
    // echoing the request (non-matching ids are ignored client-side).
    void SendActionInfo(Player* player, uint32 actionId, ActionRow const& row)
    {
        Loom::Send(player, Loom::SS::SEND_ACTION_TRACKER_INFO,
                   std::to_string(actionId) + "," + std::to_string(row.count) + "," +
                   std::to_string(row.nextReset));
    }

    void OnActionTracker(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 actionId = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!actionId)
            actionId = ACTION_INSTANCE_RESET;   // client only ever sends "1"
        ActionRow row = LoadAction(player->GetGUID().GetCounter(), actionId);
        SendActionInfo(player, actionId, row);
    }

    // ── (e) paid instance reset — CS 601 -> SS 701 ────────────────────────────
    uint64 ResetCost(uint32 count)
    {
        uint64 cost = RESET_BASE_COST;
        for (uint32 i = 0; i < count; ++i)
        {
            cost *= RESET_COST_MULT;
            if (cost >= RESET_COST_CAP)
                return RESET_COST_CAP;
        }
        return cost;
    }

    uint32 CountLockouts(Player* player)
    {
        uint32 n = 0;
        for (uint8 i = 0; i < MAX_DIFFICULTY; ++i)
            for (auto const& kv : sInstanceSaveMgr->PlayerGetBoundInstances(
                     player->GetGUID(), Difficulty(i)))
                if (kv.first != player->GetMapId())
                    ++n;
        return n;
    }

    void OnInstanceResetAll(Player* player, std::string const& /*body*/)
    {
        if (!player || !player->GetSession())
            return;
        uint32 guidLow = player->GetGUID().GetCounter();

        ActionRow row = LoadAction(guidLow, ACTION_INSTANCE_RESET);
        uint64 cost = ResetCost(row.count);

        // SS 701 ALWAYS carries 2 digit fields, even when cost is irrelevant.
        auto reply = [&](uint32 code)
        {
            Loom::Send(player, Loom::SS::SEND_INSTANCE_RESET_RESULT,
                       std::to_string(code) + "," + std::to_string(cost));
        };

        // Validation order mandated by the contract: 1, 2, 3, 5, 6.
        if (player->GetMap() && player->GetMap()->IsDungeon())
        {
            reply(1);                                       // in dungeon/raid
            return;
        }
        if (!CountLockouts(player))
        {
            reply(2);                                       // nothing to clear
            return;
        }
        uint64 pendingBefore = Loom::Economy::GetPending(guidLow);
        if (pendingBefore < cost)
        {
            reply(3);                                       // too few run embers
            return;
        }
        if (player->IsInCombat())
        {
            reply(5);                                       // in combat
            return;
        }
        if (player->GetGroup())
        {
            reply(6);                                       // in group
            return;
        }

        // Charge the CURRENT-RUN pool: account wallet `pending` (the value
        // LoomEconomy reports as field 1 of SS 13). LEAST() guards underflow.
        CharacterDatabase.Execute(
            "UPDATE account_loom_embers SET pending = pending - LEAST(pending, {}) "
            "WHERE account = {}",
            cost, player->GetSession()->GetAccountId());

        // Clear ALL dungeon and raid binds (mirrors cs_instance.cpp unbind-all:
        // restart from begin() after each unbind invalidates the iterator).
        uint32 cleared = 0;
        for (uint8 i = 0; i < MAX_DIFFICULTY; ++i)
        {
            BoundInstancesMap const& binds = sInstanceSaveMgr->PlayerGetBoundInstances(
                player->GetGUID(), Difficulty(i));
            for (BoundInstancesMap::const_iterator itr = binds.begin(); itr != binds.end();)
            {
                if (itr->first != player->GetMapId())
                {
                    sInstanceSaveMgr->PlayerUnbindInstance(player->GetGUID(), itr->first,
                                                           Difficulty(i), true, player);
                    itr = binds.begin();
                    ++cleared;
                }
                else
                    ++itr;
            }
        }

        row.count += 1;
        SaveAction(guidLow, ACTION_INSTANCE_RESET, row);

        // The client prints nothing on success — the server owns the message.
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff00ff00[Loom]|r Cleared {} instance lockout{} for {} Rune Embers.",
            cleared, cleared == 1 ? "" : "s", cost);

        reply(0);

        // Refresh the HUD pools: SS 13 run data (same shape LoomEconomy sends,
        // computed locally — the deduction Execute above is async) + SS 700.
        uint64 pendingAfter = pendingBefore - cost;
        Loom::Send(player, Loom::SS::SEND_PLAYER_RUN_DATA,
                   std::to_string(pendingAfter) + ";0;0;0;0;0;0;0;0;0;0;0;0;0");
        SendActionInfo(player, ACTION_INSTANCE_RESET, row);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomMiscPlayerScript : public PlayerScript
{
public:
    LoomMiscPlayerScript() : PlayerScript("LoomMiscPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        LoadState(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        uint32 guidLow = player->GetGUID().GetCounter();
        auto it = g_state.find(guidLow);
        if (it != g_state.end())
        {
            PersistIntensity(guidLow, it->second);
            g_state.erase(it);
        }
    }

    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!g_enabled || !killer || !killed)
            return;
        if (killed->IsCritter() || killed->IsTotem() || killed->IsPet())
            return;
        // Intensity is an OPEN-WORLD escalation meter — it must NOT build up inside
        // dungeons or raids (dense pulls would spike it instantly, and Ser
        // Coffington's Realm runs in dungeon instances too).
        if (Map* map = killer->GetMap())
            if (map->IsDungeon() || map->IsRaid())
                return;
        MiscState& st = StateOf(killer);
        if (st.intensity >= g_cfg.maxIntensity)
            return;
        st.intensity = std::min(st.intensity + g_cfg.intensityPerKill, g_cfg.maxIntensity);
        st.dirty = true;
        PushIntensity(killer, st, NowSecs());   // bar is push-driven after login
    }
};

class LoomMiscWorldScript : public WorldScript
{
public:
    LoomMiscWorldScript() : WorldScript("LoomMiscWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Misc.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);

        g_cfg.requiredVersion  = sConfigMgr->GetOption<std::string>("Loom.Misc.RequiredVersion", "");
        Sanitize(g_cfg.requiredVersion);
        g_cfg.requiredVersion  = Trim(g_cfg.requiredVersion);
        g_cfg.maxIntensity     = sConfigMgr->GetOption<uint32>("Loom.Misc.MaxIntensity", 475);
        g_cfg.intensityPerKill = sConfigMgr->GetOption<uint32>("Loom.Misc.IntensityPerKill", 5);
        g_cfg.decayPerTick     = sConfigMgr->GetOption<uint32>("Loom.Misc.IntensityDecay", 5);
        g_cfg.tickSecs         = std::max<uint32>(1, sConfigMgr->GetOption<uint32>("Loom.Misc.IntensityTickSecs", 2));
        g_cfg.cooldownSecs     = sConfigMgr->GetOption<uint32>("Loom.Misc.IntensityCooldownSecs", 600);
        g_cfg.actionPeriod     = std::max<uint32>(60, sConfigMgr->GetOption<uint32>("Loom.Misc.ActionResetPeriodSecs", 604800));

        LOG_INFO("module", "mod-loom: misc {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_VERSION_CHECK,           OnVersionCheck);
        Loom::RegisterHandler(Loom::CS::REQUEST_CREATE_GM_TICKET,        OnCreateTicket);
        Loom::RegisterHandler(Loom::CS::REQUEST_CURRENT_SPEC,            OnCurrentSpec);
        Loom::RegisterHandler(Loom::CS::REQUEST_APPLY_SPECS,             OnApplySpecs);
        Loom::RegisterHandler(Loom::CS::REQUEST_INTENSITY_POINTS,        OnIntensityReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_ACCEPT_HIGHER_INTENSITY, OnAcceptHigher);
        Loom::RegisterHandler(Loom::CS::REQUEST_ACTION_TRACKER_INFO,     OnActionTracker);
        Loom::RegisterHandler(Loom::CS::REQUEST_INSTANCE_RESET_ALL,      OnInstanceResetAll);
        // NOTE: CS 25 (REQUEST_RESET_TALENT_TREE) is owned by LoomSkillTree —
        // intentionally NOT registered here.
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled)
            return;

        _tickMs += diff;
        if (_tickMs < g_cfg.tickSecs * 1000)
            return;
        _tickMs = 0;

        uint64 now = NowSecs();
        for (auto& kv : g_state)
        {
            MiscState& st = kv.second;
            Player* p = ObjectAccessor::FindPlayer(st.guid);
            if (!p || !p->IsInWorld())
                continue;

            // Cooldown expiry: push the cdFlag "0" the Soul Swap button waits for.
            if (st.cooldownEnd && now >= st.cooldownEnd)
            {
                st.cooldownEnd = 0;
                st.dirty = true;
                PushIntensity(p, st, now);
            }

            // Out-of-combat decay.
            if (st.intensity > 0 && g_cfg.decayPerTick > 0 && !p->IsInCombat())
            {
                st.intensity -= std::min(g_cfg.decayPerTick, st.intensity);
                st.dirty = true;
                PushIntensity(p, st, now);
            }
        }

        // Periodic flush of dirty intensity rows (~every 15 ticks).
        if (++_flushTicks >= 15)
        {
            _flushTicks = 0;
            for (auto& kv : g_state)
                if (kv.second.dirty)
                    PersistIntensity(kv.first, kv.second);
        }
    }

private:
    uint32 _tickMs     = 0;
    uint32 _flushTicks = 0;
};

void AddSC_loom_misc()
{
    new LoomMiscPlayerScript();
    new LoomMiscWorldScript();
}
