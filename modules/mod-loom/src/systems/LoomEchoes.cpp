/*
 * mod-loom — LoomEchoes.cpp   (see LoomEchoes.h)
 *
 * The roguelike Shattered Reflections/perk backend for the ProjectEbonhold perks client. Owns the
 * roll/select/grant loop, stacking passive-aura application, permanent-reflection locking
 * (capped by the wallet's max_permanent slots), and the dev grant tools.
 *
 * Wire formats (must match perks_service.lua exactly):
 *   SS 16  SEND_PLAYER_PERK_CHOICE          "<owed>|spell,quality,frozen;..x3"  ("" hides UI)
 *   SS 1000 SEND_PLAYER_PERK_SELECTION_RESULT "1" ok / "0" fail
 *   SS 18  SEND_PLAYER_PERK_GRANTED         "<maxSlots>;spell,stack,maxStack,quality,locked;..."
 *   SS 103 SEND_BANISH_REPLACEMENT_PERK     "newSpell,newQuality" ("0" fail)
 *   SS 104 SEND_FREEZE_PERK_RESULT          "1" ok / "0" fail
 *   SS 206 SEND_DEV_STATUS                  "1"/"0" (GM) pushed on login
 *   SS 515 SEND_UNLEARN_SPELL_RESULT        "1"/"0"
 */
#include "LoomEchoes.h"
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "World.h"
#include <algorithm>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool g_enabled = true;

    // ── catalog (world.mod_loom_echoes), loaded lazily ────────────────────────
    struct EchoDef
    {
        uint32 spellId      = 0;
        uint32 maxStack     = 1;
        uint32 classMask    = 1535;
        uint32 minLevel     = 1;
        uint8  quality      = 0;
        int32  groupId      = 0;
        uint32 requiredSpell = 0;
        std::string name;      // from mod_loom_echoes.comment (reflection display name)
        std::string icon;      // optional texture path (mod_loom_echoes.icon if present)
    };
    std::vector<EchoDef>                 g_catalog;
    std::unordered_map<uint32, EchoDef>  g_byId;
    bool                                 g_catalogLoaded = false;

    // ── per-character live state (loaded on login) ────────────────────────────
    struct Grant { uint32 stack = 0; uint8 quality = 0; bool locked = false; };
    struct Card  { uint32 spellId = 0; uint8 quality = 0; uint8 frozen = 0; };  // frozen 0 none / 1 frozen / 2 carried
    struct State { uint32 picksMade = 0; uint32 runLevel = 1; };

    std::unordered_map<uint32, std::unordered_map<uint32, Grant>> g_granted;  // guid -> spell -> grant
    std::unordered_map<uint32, std::vector<Card>>                 g_offers;   // guid -> current 3 cards
    std::unordered_map<uint32, uint32>                            g_frozen;   // guid -> frozen spell (carries once)
    std::unordered_map<uint32, State>                             g_state;    // guid -> run state

    // Strip characters that frame the addon-message wire ( , ; | tab newline ).
    void Sanitize(std::string& s)
    {
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    // ── catalog load ──────────────────────────────────────────────────────────
    void EnsureCatalog()
    {
        if (g_catalogLoaded)
            return;
        g_catalogLoaded = true;   // attempt once; an empty table simply yields no offers
        g_catalog.clear();
        g_byId.clear();

        // Self-heal: on a rig where the base world SQL was never applied the
        // catalog table can be missing entirely. Create it so later queries (and
        // the dev grant tools) don't error; an empty table simply yields no
        // offers until the catalog rows are imported.
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echoes` ("
            "`spell_id` INT UNSIGNED NOT NULL,"
            "`max_stack` INT UNSIGNED NOT NULL DEFAULT 1,"
            "`class_mask` INT UNSIGNED NOT NULL DEFAULT 1535,"
            "`min_level` INT UNSIGNED NOT NULL DEFAULT 1,"
            "`quality` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`group_id` INT NOT NULL DEFAULT 0,"
            "`required_spell` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`comment` VARCHAR(255) NOT NULL DEFAULT '',"
            "PRIMARY KEY (`spell_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // The optional `icon` column lets the catalog ship real texture paths for
        // custom reflection spells (absent from the client Spell.dbc). It is not in the
        // base schema, so probe for it and only select it when present.
        bool hasIcon = false;
        if (QueryResult ic = WorldDatabase.Query(
                "SELECT 1 FROM information_schema.COLUMNS "
                "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'mod_loom_echoes' "
                "AND COLUMN_NAME = 'icon'"))
            hasIcon = true;

        std::string sql =
            "SELECT spell_id, max_stack, class_mask, min_level, quality, group_id, required_spell, comment";
        sql += hasIcon ? ", icon " : ", '' ";
        sql += "FROM mod_loom_echoes";

        if (QueryResult r = WorldDatabase.Query(sql.c_str()))
        {
            do
            {
                Field* f = r->Fetch();
                EchoDef d;
                d.spellId       = f[0].Get<uint32>();
                d.maxStack      = std::max<uint32>(1, f[1].Get<uint32>());
                d.classMask     = f[2].Get<uint32>();
                d.minLevel      = f[3].Get<uint32>();
                d.quality       = f[4].Get<uint8>();
                d.groupId       = f[5].Get<int32>();
                d.requiredSpell = f[6].Get<uint32>();
                d.name          = f[7].Get<std::string>();
                d.icon          = f[8].Get<std::string>();

                // Fall back to the server-resolved spell name when the catalog
                // comment is empty but the spell exists on this server (harvested
                // spell_dbc rows carry real names).
                if (d.name.empty())
                    if (SpellInfo const* si = sSpellMgr->GetSpellInfo(d.spellId))
                        d.name = si->SpellName[0] ? si->SpellName[0] : "";

                g_catalog.push_back(d);
                g_byId[d.spellId] = d;
            } while (r->NextRow());
        }

        if (g_catalog.empty())
            LOG_WARN("module", "mod-loom: shattered reflections catalog is EMPTY — no offers will be made. "
                     "Import data/sql/db-world/base/mod_loom_echoes_world.sql on this rig DB.");
        else
            LOG_INFO("module", "mod-loom: shattered reflections catalog loaded ({} entries).", uint32(g_catalog.size()));
    }

    // ── persistence ────────────────────────────────────────────────────────────
    void EnsureState(uint32 guid)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_echo_state (guid, picks_made, run_level) VALUES ({}, 0, 1)", guid);
    }

    void LoadCharacter(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        EnsureState(guid);

        State st;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT picks_made, run_level FROM character_loom_echo_state WHERE guid = {}", guid))
        {
            Field* f = r->Fetch();
            st.picksMade = f[0].Get<uint32>();
            st.runLevel  = f[1].Get<uint32>();
        }
        g_state[guid] = st;

        auto& gmap = g_granted[guid];
        gmap.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_id, stack, quality, locked FROM character_loom_echoes WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                Grant g;
                g.stack   = f[1].Get<uint32>();
                g.quality = f[2].Get<uint8>();
                g.locked  = f[3].Get<uint8>() != 0;
                gmap[f[0].Get<uint32>()] = g;
            } while (r->NextRow());
        }
    }

    void SaveGrant(uint32 guid, uint32 spellId, Grant const& g)
    {
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_echoes (guid, spell_id, stack, quality, locked) VALUES ({}, {}, {}, {}, {})",
            guid, spellId, g.stack, uint32(g.quality), g.locked ? 1 : 0);
    }

    void SavePicks(uint32 guid)
    {
        State const& st = g_state[guid];
        CharacterDatabase.Execute(
            "UPDATE character_loom_echo_state SET picks_made = {}, run_level = {} WHERE guid = {}",
            st.picksMade, st.runLevel, guid);
    }

    // ── aura application ────────────────────────────────────────────────────────
    void ApplyEcho(Player* player, uint32 spellId, uint32 stack)
    {
        if (!stack)
            return;
        SpellInfo const* si = sSpellMgr->GetSpellInfo(spellId);
        if (!si)
            return;   // perk spell not present on this server — bookkeeping only
        uint8 amt = uint8(std::min<uint32>(stack, 250));
        if (Aura* a = player->GetAura(spellId))
            a->SetStackAmount(amt);
        else if (Aura* a2 = player->AddAura(spellId, player))
            a2->SetStackAmount(amt);
    }

    void ReapplyAll(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto it = g_granted.find(guid);
        if (it == g_granted.end())
            return;
        for (auto const& kv : it->second)
            ApplyEcho(player, kv.first, kv.second.stack);
    }

    // ── eligibility + roll ──────────────────────────────────────────────────────
    uint32 ClassBit(Player* player)
    {
        uint8 c = player->getClass();
        return c ? (1u << (c - 1)) : 0;
    }

    bool Eligible(EchoDef const& d, Player* player)
    {
        if (d.classMask && !(d.classMask & ClassBit(player)))
            return false;
        if (player->GetLevel() < d.minLevel)
            return false;
        return true;
    }

    uint32 CurrentStack(uint32 guid, uint32 spellId)
    {
        auto it = g_granted.find(guid);
        if (it == g_granted.end())
            return 0;
        auto jt = it->second.find(spellId);
        return jt == it->second.end() ? 0 : jt->second.stack;
    }

    uint32 QualityWeight(uint8 q)
    {
        switch (q) { case 0: return 50; case 1: return 24; case 2: return 12; default: return 6; }
    }

    // Rolls owed this run = (level - 1) - picksMade, clamped at >= 0.
    uint32 RollsOwed(Player* player)
    {
        uint32 guid  = player->GetGUID().GetCounter();
        uint32 level = player->GetLevel();
        if (level <= 1)
            return 0;
        uint32 made = g_state[guid].picksMade;
        uint32 offered = level - 1;
        return offered > made ? offered - made : 0;
    }

    std::vector<Card> RollOffer(Player* player)
    {
        EnsureCatalog();
        uint32 guid = player->GetGUID().GetCounter();
        std::vector<Card> offer;
        std::vector<uint32> usedSpells;

        // Carry a frozen card (once) into the new offer.
        auto fz = g_frozen.find(guid);
        if (fz != g_frozen.end() && fz->second)
        {
            auto it = g_byId.find(fz->second);
            if (it != g_byId.end())
            {
                offer.push_back({ it->second.spellId, it->second.quality, 2 });
                usedSpells.push_back(it->second.spellId);
            }
            g_frozen.erase(fz);
        }

        // Eligible, not-yet-maxed pool.
        std::vector<EchoDef const*> pool;
        for (EchoDef const& d : g_catalog)
        {
            if (!Eligible(d, player))
                continue;
            if (std::find(usedSpells.begin(), usedSpells.end(), d.spellId) != usedSpells.end())
                continue;
            if (CurrentStack(guid, d.spellId) >= d.maxStack)
                continue;
            pool.push_back(&d);
        }

        while (offer.size() < 3 && !pool.empty())
        {
            uint32 total = 0;
            for (EchoDef const* d : pool)
                total += QualityWeight(d->quality);
            if (!total)
                break;
            uint32 roll = urand(1, total);
            EchoDef const* chosen = nullptr;
            for (EchoDef const* d : pool)
            {
                uint32 w = QualityWeight(d->quality);
                if (roll <= w) { chosen = d; break; }
                roll -= w;
            }
            if (!chosen)
                break;
            offer.push_back({ chosen->spellId, chosen->quality, 0 });
            usedSpells.push_back(chosen->spellId);
            pool.erase(std::remove(pool.begin(), pool.end(), chosen), pool.end());
        }

        g_offers[guid] = offer;
        return offer;
    }

    // ── outbound pushes ─────────────────────────────────────────────────────────
    void PushChoice(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 owed = RollsOwed(player);
        if (!owed)
        {
            g_offers.erase(guid);
            Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_CHOICE, "");   // hide UI
            return;
        }
        std::vector<Card>* offer = &g_offers[guid];
        if (offer->empty())
            *offer = RollOffer(player);
        if (offer->empty())
        {
            Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_CHOICE, "");
            return;
        }
        std::string body = std::to_string(owed) + "|";
        for (Card const& c : *offer)
            body += std::to_string(c.spellId) + "," + std::to_string(uint32(c.quality)) + "," +
                    std::to_string(uint32(c.frozen)) + ";";
        Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_CHOICE, body);
    }

    // One-time push of the echo name/icon catalog. Custom echo spell ids (200xxx)
    // are not in the client Spell.dbc, so GetSpellInfo() returns nil there and the
    // cards/granted-list/browser fall back to "Spell <id>" + red ?. Shipping the
    // names (and any icon paths) lets the client label them correctly. The
    // transport auto-chunks this large body.
    void PushNames(Player* player)
    {
        EnsureCatalog();
        std::string body;
        body.reserve(g_catalog.size() * 32);
        for (EchoDef const& d : g_catalog)
        {
            std::string name = d.name;
            std::string icon = d.icon;
            Sanitize(name);
            Sanitize(icon);
            body += std::to_string(d.spellId) + "," + name + "," + icon + ";";
        }
        Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_NAMES, body);
    }

    void PushGranted(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 maxSlots = Loom::Economy::Get(guid).maxPermanent;
        std::string body = std::to_string(maxSlots) + ";";
        auto it = g_granted.find(guid);
        if (it != g_granted.end())
            for (auto const& kv : it->second)
            {
                uint32 spellId = kv.first;
                Grant const& g = kv.second;
                uint32 maxStack = 1;
                auto d = g_byId.find(spellId);
                if (d != g_byId.end())
                    maxStack = d->second.maxStack;
                body += std::to_string(spellId) + "," + std::to_string(g.stack) + "," +
                        std::to_string(maxStack) + "," + std::to_string(uint32(g.quality)) + "," +
                        (g.locked ? "1" : "0") + ";";
            }
        Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_GRANTED, body);
    }

    uint32 LockedCount(uint32 guid)
    {
        uint32 n = 0;
        auto it = g_granted.find(guid);
        if (it != g_granted.end())
            for (auto const& kv : it->second)
                if (kv.second.locked)
                    ++n;
        return n;
    }

    // ── run reset (level dropped to 1 = new run / prestige) ──────────────────────
    void ResetRun(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto& gmap = g_granted[guid];
        // Drop unlocked echoes (auras + rows); keep locked permanent echoes.
        for (auto it = gmap.begin(); it != gmap.end(); )
        {
            if (!it->second.locked)
            {
                player->RemoveAura(it->first);
                it = gmap.erase(it);
            }
            else
                ++it;
        }
        CharacterDatabase.Execute("DELETE FROM character_loom_echoes WHERE guid = {} AND locked = 0", guid);

        g_state[guid].picksMade = 0;
        g_state[guid].runLevel  = player->GetLevel();
        SavePicks(guid);
        g_offers.erase(guid);
        g_frozen.erase(guid);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────
    void OnChoiceReq(Player* player, std::string const&)   { if (player) PushChoice(player); }
    void OnGrantedReq(Player* player, std::string const&)   { if (player) PushGranted(player); }

    void OnSelect(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));

        // Validate the pick is in the live offer.
        std::vector<Card>& offer = g_offers[guid];
        Card const* picked = nullptr;
        for (Card const& c : offer)
            if (c.spellId == spellId)
                picked = &c;
        if (!picked || !spellId)
        {
            Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_SELECTION_RESULT, "0");
            return;
        }

        EchoDef const& def = g_byId.count(spellId) ? g_byId[spellId] : EchoDef{ spellId, 1, 1535, 1, picked->quality, 0, 0 };
        Grant& g = g_granted[guid][spellId];
        if (g.stack == 0)
            g.quality = picked->quality;
        g.stack = std::min<uint32>(g.stack + 1, def.maxStack);
        SaveGrant(guid, spellId, g);
        ApplyEcho(player, spellId, g.stack);

        g_state[guid].picksMade += 1;
        SavePicks(guid);

        g_offers.erase(guid);   // the other two cards are discarded
        g_frozen.erase(guid);   // a fresh pick clears any freeze

        Loom::Send(player, Loom::SS::SEND_PLAYER_PERK_SELECTION_RESULT, "1");
        // client re-requests CHOICE + GRANTED on success
    }

    void OnReroll(Player* player, std::string const&)
    {
        if (!player)
            return;
        if (!RollsOwed(player))
        {
            PushChoice(player);
            return;
        }
        RollOffer(player);     // keeps a frozen card; re-rolls the rest
        PushChoice(player);    // no dedicated result opcode — re-push the choice
    }

    void OnBanish(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 idx  = uint32(strtoul(body.c_str(), nullptr, 10));
        std::vector<Card>& offer = g_offers[guid];
        if (idx >= offer.size())
        {
            Loom::Send(player, Loom::SS::SEND_BANISH_REPLACEMENT_PERK, "0");
            return;
        }
        // Roll a single fresh eligible card distinct from the current offer.
        EnsureCatalog();
        std::vector<EchoDef const*> pool;
        for (EchoDef const& d : g_catalog)
        {
            if (!Eligible(d, player) || CurrentStack(guid, d.spellId) >= d.maxStack)
                continue;
            bool inOffer = false;
            for (Card const& c : offer)
                if (c.spellId == d.spellId)
                    inOffer = true;
            if (!inOffer)
                pool.push_back(&d);
        }
        if (pool.empty())
        {
            Loom::Send(player, Loom::SS::SEND_BANISH_REPLACEMENT_PERK, "0");
            return;
        }
        uint32 total = 0;
        for (EchoDef const* d : pool) total += QualityWeight(d->quality);
        uint32 roll = urand(1, total);
        EchoDef const* chosen = pool.back();
        for (EchoDef const* d : pool) { uint32 w = QualityWeight(d->quality); if (roll <= w) { chosen = d; break; } roll -= w; }

        offer[idx] = { chosen->spellId, chosen->quality, 0 };
        Loom::Send(player, Loom::SS::SEND_BANISH_REPLACEMENT_PERK,
                   std::to_string(chosen->spellId) + "," + std::to_string(uint32(chosen->quality)));
    }

    void OnFreeze(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 idx  = uint32(strtoul(body.c_str(), nullptr, 10));
        std::vector<Card>& offer = g_offers[guid];
        if (idx >= offer.size())
        {
            Loom::Send(player, Loom::SS::SEND_FREEZE_PERK_RESULT, "0");
            return;
        }
        g_frozen[guid] = offer[idx].spellId;
        offer[idx].frozen = 1;
        Loom::Send(player, Loom::SS::SEND_FREEZE_PERK_RESULT, "1");
    }

    void OnLock(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));
        auto& gmap = g_granted[guid];
        auto it = gmap.find(spellId);
        if (it == gmap.end() || it->second.locked)
        {
            PushGranted(player);
            return;
        }
        uint32 maxSlots = Loom::Economy::Get(guid).maxPermanent;
        if (LockedCount(guid) >= maxSlots)
        {
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffff4444[Shattered Reflections]|r No permanent reflection slots free (unlock more via Rune Ember milestones).");
            PushGranted(player);
            return;
        }
        it->second.locked = true;
        SaveGrant(guid, spellId, it->second);
        PushGranted(player);   // no dedicated result; client also re-requests
    }

    void OnUnlock(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));
        auto& gmap = g_granted[guid];
        auto it = gmap.find(spellId);
        if (it != gmap.end() && it->second.locked)
        {
            it->second.locked = false;
            SaveGrant(guid, spellId, it->second);
        }
        PushGranted(player);
    }

    bool IsDev(Player* player)
    {
        return player && player->GetSession() &&
               player->GetSession()->GetSecurity() >= SEC_GAMEMASTER;
    }

    void OnDevAdd(Player* player, std::string const& body)
    {
        if (!IsDev(player))
            return;
        EnsureCatalog();
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!spellId)
            return;
        uint32 maxStack = g_byId.count(spellId) ? g_byId[spellId].maxStack : 80;
        uint8  quality  = g_byId.count(spellId) ? g_byId[spellId].quality : 0;
        Grant& g = g_granted[guid][spellId];
        if (g.stack == 0) g.quality = quality;
        g.stack = std::min<uint32>(g.stack + 1, maxStack);
        SaveGrant(guid, spellId, g);
        ApplyEcho(player, spellId, g.stack);
        PushGranted(player);
    }

    void OnDevRemove(Player* player, std::string const& body)
    {
        if (!IsDev(player))
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));
        auto& gmap = g_granted[guid];
        auto it = gmap.find(spellId);
        if (it == gmap.end())
            return;
        if (it->second.stack > 1)
        {
            it->second.stack -= 1;
            SaveGrant(guid, spellId, it->second);
            ApplyEcho(player, spellId, it->second.stack);
        }
        else
        {
            player->RemoveAura(spellId);
            gmap.erase(it);
            CharacterDatabase.Execute("DELETE FROM character_loom_echoes WHERE guid = {} AND spell_id = {}", guid, spellId);
        }
        PushGranted(player);
    }

    void OnUnlearn(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        uint32 spellId = uint32(strtoul(body.c_str(), nullptr, 10));
        auto& gmap = g_granted[guid];
        auto it = gmap.find(spellId);
        if (it == gmap.end())
        {
            Loom::Send(player, Loom::SS::SEND_UNLEARN_SPELL_RESULT, "0");
            return;
        }
        player->RemoveAura(spellId);
        gmap.erase(it);
        CharacterDatabase.Execute("DELETE FROM character_loom_echoes WHERE guid = {} AND spell_id = {}", guid, spellId);
        Loom::Send(player, Loom::SS::SEND_UNLEARN_SPELL_RESULT, "1");
        PushGranted(player);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomEchoesPlayerScript : public PlayerScript
{
public:
    LoomEchoesPlayerScript() : PlayerScript("LoomEchoesPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureCatalog();
        LoadCharacter(player);

        uint32 guid = player->GetGUID().GetCounter();
        // A fresh run (back at level 1) wipes unlocked echoes.
        if (player->GetLevel() <= 1 && g_state[guid].picksMade > 0)
            ResetRun(player);

        ReapplyAll(player);

        // Push dev status + the echo name/icon catalog + current granted echoes so
        // the panel is live and correctly labelled on open. Names must go first so
        // the granted list / browser can resolve custom spell ids immediately.
        Loom::Send(player, Loom::SS::SEND_DEV_STATUS, IsDev(player) ? "1" : "0");
        PushNames(player);
        PushGranted(player);
        PushChoice(player);
    }

    void OnPlayerLevelChanged(Player* player, uint8 /*oldLevel*/) override
    {
        if (!g_enabled || !player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        if (g_state.find(guid) == g_state.end())
            LoadCharacter(player);

        if (player->GetLevel() <= 1)
        {
            ResetRun(player);
            PushGranted(player);
            PushChoice(player);
            return;
        }

        g_state[guid].runLevel = player->GetLevel();
        SavePicks(guid);
        // Each new level owes a pick — push the card automatically.
        PushChoice(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        g_granted.erase(guid);
        g_offers.erase(guid);
        g_frozen.erase(guid);
        g_state.erase(guid);
    }
};

class LoomEchoesWorldScript : public WorldScript
{
public:
    LoomEchoesWorldScript() : WorldScript("LoomEchoesWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Echoes.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: shattered reflections {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_PLAYER_PERK_CHOICE,    OnChoiceReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_PLAYER_PERK_SELECTION, OnSelect);
        Loom::RegisterHandler(Loom::CS::REQUEST_PLAYER_GRANTED_PERKS,  OnGrantedReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_REROLL,                OnReroll);
        Loom::RegisterHandler(Loom::CS::REQUEST_BANISH_PERK,           OnBanish);
        Loom::RegisterHandler(Loom::CS::REQUEST_FREEZE_PERK,           OnFreeze);
        Loom::RegisterHandler(Loom::CS::REQUEST_LOCK_PERK,             OnLock);
        Loom::RegisterHandler(Loom::CS::REQUEST_UNLOCK_PERK,           OnUnlock);
        Loom::RegisterHandler(Loom::CS::REQUEST_DEV_ADD_PERK_STACK,    OnDevAdd);
        Loom::RegisterHandler(Loom::CS::REQUEST_DEV_REMOVE_PERK_STACK, OnDevRemove);
        Loom::RegisterHandler(Loom::CS::REQUEST_UNLEARN_SPELL_ECHOES,  OnUnlearn);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureCatalog();
    }
};

void AddSC_loom_echoes()
{
    new LoomEchoesPlayerScript();
    new LoomEchoesWorldScript();
}
