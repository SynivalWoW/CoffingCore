/*
 * mod-loom — LoomEnchants.cpp   (see LoomEnchants.h)
 *
 * Mystic Enchants v2 — PoE2-deterministic socket layer. Server-simulated
 * (LoomNet opcodes, no spell scripts):
 *   2300 catalog (+affix_type +base_magnitude)
 *   2301 known + state (header: unlockedTier,known,level,socketCostBase)
 *   2303 apply-to-sockets   2308 destroy-socket
 *   2311 slot list push (by equip_slot:affix:enchant:tier)
 *
 * SLOT MODEL (B+C fusion): 24 sockets = 12 equip slots x 2 (prefix + suffix).
 * me_socketed keys by (guid, spec, equip_slot, affix_type[0=prefix 1=suffix]);
 * each socket holds (enchant_id, tier). equip_slot 1..12 = Head,Neck,Shoulder,
 * Back,Chest,Wrist,Hands,Waist,Legs,Feet,Ring,Weapon (client renders the labels).
 *
 * DETERMINISM (v1 gamble REMOVED — no reforge/scroll/extract/reroll):
 *   - The collection (account_loom_mystic_known) is ACCOUNT-WIDE; enchants are
 *     learned directly (drops / .mystic learnall). The applied loadout
 *     (me_socketed) is per-character (+ per-spec when Loom.Enchants.SpecBound=1).
 *   - An enchant's catalog affix_type gates which socket half it fits.
 *   - Tier is gated by the character's UNLOCKED tier = highest mystic_enchant_tiers
 *     row whose min_level <= level AND min_manastorm_depth <= deepest Realm cleared.
 *   - Live magnitude = the spell's DBC effect amount x the tier mult, applied via
 *     AuraEffect::ChangeAmount so both native stat auras AND the dummy-driven echo
 *     procs (which read GetAmount() in the dispatcher) scale uniformly. T1 mult=1.0
 *     is identity (no adjustment), preserving v1 behavior at the floor tier.
 *   - Socket cost scales by TIER (SocketCost = base * tier mult), charged only when
 *     a socket actually changes.
 */
#include "LoomEnchants.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "World.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <map>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool   g_enabled         = true;
    uint32 g_catalogLimit    = 6000;    // # of enchants streamed to the client
    uint32 g_socketCostBase  = 50000;   // copper to socket at tier 1 (scales x tier mult)
    bool   g_specBound       = false;   // true = per-active-spec loadout (see OnPlayerLogin note)
    uint32 g_catalystCostBase = 1;      // Mystic Catalysts to tier-up (x the tier you're leaving)
    uint32 g_essenceCost     = 1;       // Mystic Essences to target-craft one enchant

    constexpr uint32 NUM_GEAR = 12;     // 12 equip slots; 24 sockets = NUM_GEAR x {prefix,suffix}
    constexpr uint32 TIER_MAX = 5;      // mystic_enchant_tiers tops out at 5
    // Phase-3 deterministic-crafting currencies (real items; repurposed v1 gamble ids).
    constexpr uint32 ITEM_CATALYST = 97887;   // Mystic Catalyst — tier-up
    constexpr uint32 ITEM_ESSENCE  = 97888;   // Mystic Essence  — target-craft

    struct EnchantDef
    {
        uint32      spellId  = 0;
        std::string name;
        std::string desc;
        std::string quality  = "Common";
        uint32      maxStack = 1;
        std::string icon     = "INV_Misc_Gem_Variety_01";
        std::string affixType = "prefix";   // "prefix" (offense) | "suffix" (defense/utility)
        int32       baseMagnitude = 0;       // tier-1 magnitude (client preview = base x tier mult)
    };
    std::vector<EnchantDef>                  g_catalog;     // first g_catalogLimit are "active"
    std::unordered_map<uint32, EnchantDef>   g_byId;
    std::vector<uint32>                      g_active;      // active spellIds (sent)
    bool                                     g_loaded = false;

    struct TierRow { float mult = 1.0f; uint32 minLevel = 1; uint32 minDepth = 0; };
    std::map<uint32, TierRow>                g_tiers;       // tier -> gates (ordered ascending)
    bool                                     g_tiersLoaded = false;

    // An enchant spell must be a pure (aura) buff. Anything that mounts,
    // summons, teleports or morphs the player is junk data from the source
    // table and must never be castable through the apply path.
    bool IsSafeEnchantSpell(uint32 spellId)
    {
        SpellInfo const* info = sSpellMgr->GetSpellInfo(spellId);
        if (!info)
            return true;                  // bookkeeping-only id: nothing to cast
        // Mount / flight / shapeshift family. 78 (MOUNTED) + 201 (FLY) + 56
        // (TRANSFORM) alone leak mounts whose flying nature is carried only by a
        // speed aura (e.g. "Pathfinding" = aura 211) or a shapeshift — so reject
        // the WHOLE mount/flight-speed/shapeshift band, not just the headline three.
        if (info->HasAura(SPELL_AURA_MOUNTED) ||
            info->HasAura(SPELL_AURA_FLY) ||
            info->HasAura(SPELL_AURA_TRANSFORM) ||
            info->HasAura(SPELL_AURA_MOD_SHAPESHIFT) ||
            info->HasAura(SPELL_AURA_MOD_INCREASE_MOUNTED_SPEED) ||
            info->HasAura(SPELL_AURA_MOD_INCREASE_FLIGHT_SPEED) ||
            info->HasAura(SPELL_AURA_MOD_INCREASE_MOUNTED_FLIGHT_SPEED) ||
            info->HasAura(SPELL_AURA_MOD_FLIGHT_SPEED_ALWAYS) ||
            info->HasAura(SPELL_AURA_MOD_MOUNTED_FLIGHT_SPEED_ALWAYS) ||
            info->HasAura(SPELL_AURA_MOD_FLIGHT_SPEED_NOT_STACKING) ||
            info->HasAura(SPELL_AURA_MOD_FLIGHT_SPEED_MOUNTED_NOT_STACKING))
            return false;
        if (info->HasEffect(SPELL_EFFECT_SUMMON) ||
            info->HasEffect(SPELL_EFFECT_SUMMON_PET) ||
            info->HasEffect(SPELL_EFFECT_SUMMON_PLAYER) ||
            info->HasEffect(SPELL_EFFECT_TELEPORT_UNITS) ||
            info->HasEffect(SPELL_EFFECT_CHARGE))
            return false;
        return true;
    }

    void EnsureCatalog()
    {
        if (g_loaded)
            return;
        g_loaded = true;
        g_catalog.clear(); g_byId.clear(); g_active.clear();

        // Stock client Spell.dbc tops out at 80864; rows below that in
        // mod_loom_mystic_enchants are stock spells (glyphs/mounts) that leaked
        // in from the source dump — never offer those. Within the custom range,
        // enchants whose spell actually resolves on this server (harvested
        // spell_dbc rows → real auras) are preferred over bookkeeping-only ids.
        std::vector<EnchantDef> resolving, bookkeeping;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT spell_id, name, description, quality, max_stack, icon, affix_type, base_magnitude "
                "FROM mod_loom_mystic_enchants WHERE spell_id > 80864 ORDER BY spell_id"))
        {
            do
            {
                Field* f = r->Fetch();
                EnchantDef d;
                d.spellId       = f[0].Get<uint32>();
                d.name          = f[1].Get<std::string>();
                d.desc          = f[2].Get<std::string>();
                d.quality       = f[3].Get<std::string>();
                d.maxStack      = std::max<uint32>(1, f[4].Get<uint32>());
                d.icon          = f[5].Get<std::string>();
                d.affixType     = f[6].Get<std::string>();
                d.baseMagnitude = f[7].Get<int32>();
                if (d.affixType != "suffix")
                    d.affixType = "prefix";           // normalize anything non-suffix to prefix
                if (!IsSafeEnchantSpell(d.spellId))
                    continue;
                if (sSpellMgr->GetSpellInfo(d.spellId))
                    resolving.push_back(d);
                else
                    bookkeeping.push_back(d);
            } while (r->NextRow());
        }
        // Only offer enchants whose spell actually RESOLVES on this server — a
        // non-resolving (bookkeeping) id applies a no-op. Bookkeeping ids re-enter
        // the catalog automatically once their spell_dbc rows are imported.
        (void)bookkeeping;
        for (EnchantDef const& d : resolving)
        {
            if (uint32(g_active.size()) >= g_catalogLimit)
                break;
            g_catalog.push_back(d);
            g_byId[d.spellId] = d;
            g_active.push_back(d.spellId);
        }
        LOG_INFO("module", "mod-loom: mystic-enchant catalog loaded ({} active of "
                 "{} requested; {} resolve to real spells).",
                 uint32(g_active.size()), g_catalogLimit, uint32(resolving.size()));
    }

    // The deterministic tier ladder (mystic_enchant_tiers, world db). Loaded once.
    void EnsureTiers()
    {
        if (g_tiersLoaded)
            return;
        g_tiersLoaded = true;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT tier, mult, min_level, min_manastorm_depth FROM mystic_enchant_tiers ORDER BY tier"))
            do {
                Field* f = r->Fetch();
                TierRow t;
                uint32 tier = f[0].Get<uint32>();
                t.mult     = f[1].Get<float>();
                t.minLevel = f[2].Get<uint32>();
                t.minDepth = f[3].Get<uint32>();
                g_tiers[tier] = t;
            } while (r->NextRow());
        if (g_tiers.empty())              // fallback so socketing still works pre-SQL
            g_tiers[1] = TierRow{};
        LOG_INFO("module", "mod-loom: mystic-enchant tier ladder loaded ({} tiers).", uint32(g_tiers.size()));
    }

    float TierMult(uint32 tier)
    {
        auto it = g_tiers.find(tier);
        return it != g_tiers.end() ? it->second.mult : 1.0f;
    }

    // ── small helpers ────────────────────────────────────────────────────────
    uint32 Acct(Player* p) { return p->GetSession()->GetAccountId(); }
    uint8  CurSpec(Player* p) { return g_specBound ? p->GetActiveSpec() : uint8(0); }

    void Sanitize(std::string& s)
    {
        // protect the wire framing: bodies are split on , ; | and tabs
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    uint32 KnownStacks(uint32 account, uint32 spellId)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT stacks FROM account_loom_mystic_known WHERE account = {} AND spell_id = {}",
                account, spellId))
            return r->Fetch()[0].Get<uint32>();
        return 0;
    }

    // Highest tier this character has unlocked: BOTH the level gate AND the
    // Manastorm-depth gate (deepest Realm level cleared) must be met. Always >= 1.
    uint32 UnlockedTier(Player* p)
    {
        EnsureTiers();
        uint32 level = p->GetLevel();
        uint32 depth = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT GREATEST(max_solo, max_duo, max_trio, max_group) "
                "FROM character_manastorm_progress WHERE guid = {}", p->GetGUID().GetCounter()))
            depth = r->Fetch()[0].Get<uint32>();
        uint32 best = 1;
        for (auto const& kv : g_tiers)
            if (level >= kv.second.minLevel && depth >= kv.second.minDepth)
                best = std::max(best, kv.first);
        return best;
    }

    uint32 SocketCost(uint32 tier)
    {
        return uint32(std::lround(double(g_socketCostBase) * double(TierMult(tier))));
    }

    // Apply an enchant aura and scale every effect's magnitude by the tier mult.
    // ChangeAmount (NOT SetAmount) re-applies the effect so native stat auras
    // actually update; for the dummy-driven echo procs it sets the amount the
    // dispatcher reads via GetAmount(). mult==1.0 is identity (the T1 floor).
    void ApplyAura(Player* p, uint32 spellId, float mult)
    {
        if (!spellId)
            return;
        if (!sSpellMgr->GetSpellInfo(spellId))
            return;                       // enchant spell not on server — bookkeeping only
        if (!IsSafeEnchantSpell(spellId))
            return;                       // mount/summon/teleport junk — never cast
        if (p->HasAura(spellId))
            p->RemoveAura(spellId);       // drop the old instance so the re-scale is clean
        Aura* a = p->AddAura(spellId, p);
        if (!a)
            return;
        if (std::fabs(mult - 1.0f) < 0.0001f)
            return;                       // tier 1: leave the DBC base points as-is
        for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
            if (AuraEffect* eff = a->GetEffect(i))
                if (int32 base = eff->GetAmount())
                    eff->ChangeAmount(int32(std::lround(double(base) * double(mult))));
    }

    // ── outbound state pushes ──────────────────────────────────────────────────
    void SendCatalog(Player* p)
    {
        EnsureCatalog();
        std::string body;
        body.reserve(g_active.size() * 56);
        for (uint32 sid : g_active)
        {
            EnchantDef d = g_byId[sid];
            Sanitize(d.name); Sanitize(d.desc); Sanitize(d.quality); Sanitize(d.icon); Sanitize(d.affixType);
            body += std::to_string(d.spellId) + "," + d.name + "," + d.desc + "," +
                    d.quality + "," + std::to_string(d.maxStack) + "," + d.icon + "," +
                    d.affixType + "," + std::to_string(d.baseMagnitude) + ";";
        }
        Loom::Send(p, Loom::SS::SEND_ENCHANT_CATALOG, body);
    }

    void SendSlots(Player* p)
    {
        std::string body;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT equip_slot, affix_type, enchant_id, tier, locked FROM me_socketed "
                "WHERE guid = {} AND spec = {} ORDER BY equip_slot, affix_type",
                p->GetGUID().GetCounter(), CurSpec(p)))
            do {
                Field* f = r->Fetch();
                body += std::to_string(f[0].Get<uint32>()) + ":" + std::to_string(f[1].Get<uint32>()) + ":" +
                        std::to_string(f[2].Get<uint32>()) + ":" + std::to_string(f[3].Get<uint32>()) + ":" +
                        std::to_string(f[4].Get<uint32>()) + ";";
            } while (r->NextRow());
        Loom::Send(p, Loom::SS::SEND_MYSTIC_SLOTS, body);
    }

    void SendKnown(Player* p)
    {
        uint32 account  = Acct(p);
        uint32 unlocked = UnlockedTier(p);
        uint32 known    = 0;
        std::string list;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_id, stacks, tier FROM account_loom_mystic_known WHERE account = {}", account))
            do {
                Field* f = r->Fetch();
                // "<spell>:<stacks>:<maxTier>;" — maxTier = the per-enchant CRAFTED tier
                // (Catalyst raises it), clamped to the live UnlockedTier ceiling so the client
                // never offers an un-socketable tier.
                uint32 crafted = std::max<uint32>(1, f[2].Get<uint32>());
                uint32 recMax  = std::min(crafted, unlocked);
                list += std::to_string(f[0].Get<uint32>()) + ":" + std::to_string(f[1].Get<uint32>()) + ":" +
                        std::to_string(recMax) + ";";
                ++known;
            } while (r->NextRow());
        // header: "<unlockedTier>,<known>,<level>,<socketCostBase>,<catalyst>,<essence>|<spell>:<stacks>:<maxTier>;..."
        uint32 catalyst = p->GetItemCount(ITEM_CATALYST, false);
        uint32 essence  = p->GetItemCount(ITEM_ESSENCE,  false);
        std::string body = std::to_string(unlocked) + "," + std::to_string(known) + "," +
                           std::to_string(p->GetLevel()) + "," + std::to_string(g_socketCostBase) + "," +
                           std::to_string(catalyst) + "," + std::to_string(essence) + "|" + list;
        Loom::Send(p, Loom::SS::SEND_ENCHANT_KNOWN, body);
    }

    void PushAll(Player* p)
    {
        SendKnown(p);
        SendSlots(p);
    }

    // ── currency helpers ───────────────────────────────────────────────────────
    bool ChargeCopper(Player* p, uint32 copper)
    {
        if (!copper)
            return true;
        if (uint64(p->GetMoney()) < copper)
            return false;
        p->ModifyMoney(-int32(copper));
        return true;
    }

    // Spend `n` of a real currency item (Catalyst/Essence). Always GetItemCount-check
    // BEFORE DestroyItemCount (the proven Manastorm pattern) so we never destroy what
    // isn't there. n==0 is free.
    bool ChargeItem(Player* p, uint32 itemId, uint32 n)
    {
        if (!n)
            return true;
        if (p->GetItemCount(itemId, false) < n)
            return false;
        p->DestroyItemCount(itemId, n, true);
        return true;
    }

    // The account's CRAFTED tier for one enchant (account_loom_mystic_known.tier); 1 if
    // un-owned/un-backfilled. This is the per-enchant craft ceiling Catalyst walks up and
    // OnApply clamps the applied tier to.
    uint32 CraftedTier(uint32 account, uint32 spellId)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT tier FROM account_loom_mystic_known WHERE account = {} AND spell_id = {}",
                account, spellId))
            return std::max<uint32>(1, r->Fetch()[0].Get<uint32>());
        return 1;
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────
    void OnCatalogReq(Player* p, std::string const&) { if (p) SendCatalog(p); }
    void OnKnownReq  (Player* p, std::string const&) { if (p) PushAll(p); }

    // Apply (or re-tier) one or more sockets. Body: "<gear>:<affix>:<enchant>:<tier>;..."
    //   gear 1..12, affix 0|1, enchant = collection spell id, tier = requested tier.
    // Sockets are independent — per-token REPLACE preserves un-submitted sockets.
    void OnApply(Player* p, std::string const& body)
    {
        if (!p) return;
        EnsureCatalog(); EnsureTiers();
        uint32 account  = Acct(p);
        uint32 guid     = p->GetGUID().GetCounter();
        uint8  spec     = CurSpec(p);
        uint32 unlocked = UnlockedTier(p);
        bool   anyOk    = false;
        for (std::string const& tok : Loom::Split(body, ';'))
        {
            if (tok.empty())
                continue;
            std::vector<std::string> f = Loom::Split(tok, ':');
            if (f.size() < 3)
                continue;
            uint32 gear    = uint32(strtoul(f[0].c_str(), nullptr, 10));
            uint32 affix   = uint32(strtoul(f[1].c_str(), nullptr, 10));
            uint32 enchant = uint32(strtoul(f[2].c_str(), nullptr, 10));
            uint32 reqTier = f.size() > 3 ? uint32(strtoul(f[3].c_str(), nullptr, 10)) : 1;
            if (gear < 1 || gear > NUM_GEAR || affix > 1 || !enchant)
                continue;
            if (KnownStacks(account, enchant) == 0)             // must own it
                continue;
            auto it = g_byId.find(enchant);
            if (it == g_byId.end())                             // must be a real catalog enchant
                continue;
            uint32 defAffix = (it->second.affixType == "suffix") ? 1u : 0u;
            if (defAffix != affix)                              // affix must match the socket half
                continue;
            // applied tier is clamped by BOTH the content ceiling (UnlockedTier) and the
            // per-enchant crafted tier (Catalyst) — the .tier column is authoritative.
            uint32 crafted   = CraftedTier(account, enchant);
            uint32 applyTier = std::min({ std::max(reqTier, 1u), unlocked, crafted });

            uint32 curEnchant = 0, curTier = 0, curLocked = 0;
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT enchant_id, tier, locked FROM me_socketed "
                    "WHERE guid = {} AND spec = {} AND equip_slot = {} AND affix_type = {}",
                    guid, spec, gear, affix))
            {
                Field* rf = r->Fetch();
                curEnchant = rf[0].Get<uint32>();
                curTier    = rf[1].Get<uint32>();
                curLocked  = rf[2].Get<uint32>();
            }
            // a LOCKED socket refuses any change (swap or re-tier); unlock first.
            if (curLocked && (curEnchant != enchant || curTier != applyTier))
                continue;
            if (curEnchant == enchant && curTier == applyTier)  // no change -> no charge, no re-apply
            {
                anyOk = true;
                continue;
            }
            if (!ChargeCopper(p, SocketCost(applyTier)))        // tier-scaled socket cost
                continue;
            if (curEnchant && curEnchant != enchant)
                p->RemoveAura(curEnchant);
            CharacterDatabase.Execute(
                "REPLACE INTO me_socketed (guid, spec, equip_slot, affix_type, enchant_id, tier, locked) "
                "VALUES ({}, {}, {}, {}, {}, {}, {})", guid, spec, gear, affix, enchant, applyTier, curLocked);
            ApplyAura(p, enchant, TierMult(applyTier));
            anyOk = true;
        }
        Loom::Send(p, Loom::SS::SEND_MYSTIC_ENCHANT_APPLY_RESULT, anyOk ? "RE_APPLY_OK" : "RE_APPLY_FAIL");
        PushAll(p);
    }

    // Clear one socket. Body: "<gear>:<affix>".
    void OnDestroy(Player* p, std::string const& body)
    {
        if (!p) return;
        uint32 guid = p->GetGUID().GetCounter();
        uint8  spec = CurSpec(p);
        std::vector<std::string> f = Loom::Split(body, ':');
        if (f.size() < 2)
            return;
        uint32 gear  = uint32(strtoul(f[0].c_str(), nullptr, 10));
        uint32 affix = uint32(strtoul(f[1].c_str(), nullptr, 10));
        uint32 prev = 0, locked = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT enchant_id, locked FROM me_socketed "
                "WHERE guid = {} AND spec = {} AND equip_slot = {} AND affix_type = {}",
                guid, spec, gear, affix))
        {
            Field* rf = r->Fetch();
            prev   = rf[0].Get<uint32>();
            locked = rf[1].Get<uint32>();
        }
        if (locked)                                             // a locked socket can't be cleared
        {
            Loom::Send(p, Loom::SS::SEND_MYSTIC_ENCHANT_DESTROY_RESULT,
                       "RE_DESTROY_FAIL_LOCKED," + std::to_string(gear) + "," + std::to_string(affix));
            return;
        }
        if (prev)
            p->RemoveAura(prev);
        CharacterDatabase.Execute(
            "DELETE FROM me_socketed WHERE guid = {} AND spec = {} AND equip_slot = {} AND affix_type = {}",
            guid, spec, gear, affix);
        Loom::Send(p, Loom::SS::SEND_MYSTIC_ENCHANT_DESTROY_RESULT,
                   "RE_DESTROY_OK," + std::to_string(gear) + "," + std::to_string(affix));
        SendSlots(p);
    }

    // ── Phase 3: deterministic crafting ──────────────────────────────────────────
    // Mystic CATALYST tier-up. Body: "<enchant>". Raises the account-wide crafted tier
    // for an owned enchant by +1, capped at min(TIER_MAX, UnlockedTier). Spends Catalyst.
    // Does NOT touch any socket — the player re-applies (OnApply) to upgrade the live aura.
    void OnTierUp(Player* p, std::string const& body)
    {
        if (!p) return;
        EnsureCatalog(); EnsureTiers();
        uint32 account = Acct(p);
        uint32 enchant = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!enchant || KnownStacks(account, enchant) == 0)
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TIER_UP_RESULT, "0,notowned"); return; }
        if (g_byId.find(enchant) == g_byId.end())
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TIER_UP_RESULT, "0,notcatalog"); return; }
        uint32 curTier = CraftedTier(account, enchant);
        uint32 ceiling = std::min<uint32>(TIER_MAX, UnlockedTier(p));
        if (curTier >= ceiling)   // already at the global cap OR content not deep enough
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TIER_UP_RESULT, "0,atceiling"); return; }
        if (!ChargeItem(p, ITEM_CATALYST, g_catalystCostBase * curTier))
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TIER_UP_RESULT, "0,insufficient"); return; }
        CharacterDatabase.Execute(
            "UPDATE account_loom_mystic_known SET tier = {} WHERE account = {} AND spell_id = {}",
            curTier + 1, account, enchant);
        Loom::Send(p, Loom::SS::SEND_MYSTIC_TIER_UP_RESULT,
                   "1," + std::to_string(enchant) + "," + std::to_string(curTier + 1));
        SendKnown(p);
    }

    // Mystic ESSENCE target-craft. Body: "<enchant>". Deterministically learns a specific
    // resolving catalog enchant at tier 1 (the gamble's replacement — no RNG, no rarity cap).
    void OnTargetCraft(Player* p, std::string const& body)
    {
        if (!p) return;
        EnsureCatalog();
        uint32 account = Acct(p);
        uint32 enchant = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!enchant || g_byId.find(enchant) == g_byId.end())
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TARGET_CRAFT_RESULT, "0,notcatalog"); return; }
        if (!sSpellMgr->GetSpellInfo(enchant) || !IsSafeEnchantSpell(enchant))
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TARGET_CRAFT_RESULT, "0,nonresolving"); return; }
        if (KnownStacks(account, enchant) > 0)
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TARGET_CRAFT_RESULT, "0,known"); return; }
        if (!ChargeItem(p, ITEM_ESSENCE, g_essenceCost))
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_TARGET_CRAFT_RESULT, "0,insufficient"); return; }
        CharacterDatabase.Execute(
            "INSERT INTO account_loom_mystic_known (account, spell_id, stacks, tier) VALUES ({}, {}, 1, 1) "
            "ON DUPLICATE KEY UPDATE stacks = stacks", account, enchant);   // ODKU no-op defends the known race
        Loom::Send(p, Loom::SS::SEND_MYSTIC_TARGET_CRAFT_RESULT, "1," + std::to_string(enchant));
        SendKnown(p);
    }

    // LOCK/fracture a socket. Body: "<gear>:<affix>" (toggle) or "<gear>:<affix>:<0|1>" (set).
    // A locked socket refuses apply/destroy (see OnApply/OnDestroy guards). Free — a UX safety
    // toggle, not a sink. Fracture = simply unlock (explicit 0).
    void OnLockToggle(Player* p, std::string const& body)
    {
        if (!p) return;
        uint32 guid = p->GetGUID().GetCounter();
        uint8  spec = CurSpec(p);
        std::vector<std::string> f = Loom::Split(body, ':');
        if (f.size() < 2)
            return;
        uint32 gear  = uint32(strtoul(f[0].c_str(), nullptr, 10));
        uint32 affix = uint32(strtoul(f[1].c_str(), nullptr, 10));
        if (gear < 1 || gear > NUM_GEAR || affix > 1)
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_LOCK_RESULT, "0,range"); return; }
        uint32 curEnchant = 0, curLocked = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT enchant_id, locked FROM me_socketed "
                "WHERE guid = {} AND spec = {} AND equip_slot = {} AND affix_type = {}",
                guid, spec, gear, affix))
        {
            Field* rf = r->Fetch();
            curEnchant = rf[0].Get<uint32>();
            curLocked  = rf[1].Get<uint32>();
        }
        if (!curEnchant)   // can't lock an empty socket
        { Loom::Send(p, Loom::SS::SEND_MYSTIC_LOCK_RESULT, "0,empty"); return; }
        uint32 newLocked = (f.size() > 2) ? (strtoul(f[2].c_str(), nullptr, 10) ? 1u : 0u) : (curLocked ? 0u : 1u);
        CharacterDatabase.Execute(
            "UPDATE me_socketed SET locked = {} WHERE guid = {} AND spec = {} AND equip_slot = {} AND affix_type = {}",
            newLocked, guid, spec, gear, affix);
        Loom::Send(p, Loom::SS::SEND_MYSTIC_LOCK_RESULT,
                   "1," + std::to_string(gear) + "," + std::to_string(affix) + "," + std::to_string(newLocked));
        SendSlots(p);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomEnchantsPlayerScript : public PlayerScript
{
public:
    LoomEnchantsPlayerScript() : PlayerScript("LoomEnchantsPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureCatalog();
        EnsureTiers();
        // Re-apply the socketed enchant auras for this character's active spec,
        // each scaled to its persisted tier. NOTE: when Loom.Enchants.SpecBound=1
        // there is no in-session spec-change hook yet — switching specs leaves the
        // previous spec's auras until the next login or socket apply. Default is
        // a single shared loadout (spec=0) which is unaffected.
        uint8 spec = CurSpec(player);
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT enchant_id, tier FROM me_socketed WHERE guid = {} AND spec = {}",
                player->GetGUID().GetCounter(), spec))
            do {
                Field* f = r->Fetch();
                ApplyAura(player, f[0].Get<uint32>(), TierMult(f[1].Get<uint32>()));
            } while (r->NextRow());
        // The client also requests catalog/known on login; pushing here makes the
        // panel live even if a request races the load.
        SendCatalog(player);
        PushAll(player);
    }
};

class LoomEnchantsWorldScript : public WorldScript
{
public:
    LoomEnchantsWorldScript() : WorldScript("LoomEnchantsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled        = sConfigMgr->GetOption<bool>("Loom.Enchants.Enable", true) &&
                           sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_catalogLimit    = sConfigMgr->GetOption<uint32>("Loom.Enchants.CatalogLimit", 6000);
        g_socketCostBase  = sConfigMgr->GetOption<uint32>("Loom.Enchants.SocketCostBaseCopper", 50000);
        g_specBound       = sConfigMgr->GetOption<bool>("Loom.Enchants.SpecBound", false);
        g_catalystCostBase = sConfigMgr->GetOption<uint32>("Loom.Enchants.CatalystCostBase", 1);
        g_essenceCost     = sConfigMgr->GetOption<uint32>("Loom.Enchants.EssenceCost", 1);
        LOG_INFO("module", "mod-loom: mystic enchants {} (24-socket B+C, catalog limit {}, spec-bound {}).",
                 g_enabled ? "ENABLED" : "DISABLED", g_catalogLimit, g_specBound ? "on" : "off");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_ENCHANT_CATALOG,        OnCatalogReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_ENCHANT_KNOWN,          OnKnownReq);
        Loom::RegisterHandler(Loom::CS::REQUEST_APPLY_MYSTIC_ENCHANTS,  OnApply);
        Loom::RegisterHandler(Loom::CS::REQUEST_DESTROY_MYSTIC_ENCHANT, OnDestroy);
        // Phase 3 deterministic crafting (reuse the retired gamble opcode slots):
        Loom::RegisterHandler(Loom::CS::REQUEST_MYSTIC_TIER_UP,        OnTierUp);
        Loom::RegisterHandler(Loom::CS::REQUEST_MYSTIC_TARGET_CRAFT,   OnTargetCraft);
        Loom::RegisterHandler(Loom::CS::REQUEST_MYSTIC_LOCK_SOCKET,    OnLockToggle);
        // v1 gamble opcodes (2302/2307/2309) remain retired — no handler.
    }

    void OnStartup() override
    {
        if (g_enabled)
        {
            EnsureCatalog();
            EnsureTiers();
        }
    }
};

// ── GM command: .mystic learnall — learn every ACTIVE catalog enchant ─────────
class LoomEnchantsCommandScript : public CommandScript
{
public:
    LoomEnchantsCommandScript() : CommandScript("LoomEnchantsCommandScript") {}

    static bool HandleLearnAll(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        EnsureCatalog();
        uint32 account = p->GetSession()->GetAccountId();
        uint32 added = 0;
        for (uint32 sid : g_active)
        {
            CharacterDatabase.Execute(
                "INSERT IGNORE INTO account_loom_mystic_known (account, spell_id, stacks) "
                "VALUES ({}, {}, 1)", account, sid);
            ++added;
        }
        handler->PSendSysMessage(
            "|cff33ff99[Mystic]|r Learned all |cffffd700{}|r active mystic enchants for this account.", added);
        SendKnown(p);
        return true;
    }

    // .mystic grant <catalyst|essence> [count] — hand out crafting currency (test/seed).
    static bool HandleGrant(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        std::istringstream ss(args ? args : "");
        std::string which;
        uint32 count = 1;
        ss >> which >> count;
        if (count == 0)
            count = 1;
        std::transform(which.begin(), which.end(), which.begin(), ::tolower);
        uint32 item = 0;
        if (which == "catalyst")     item = ITEM_CATALYST;
        else if (which == "essence") item = ITEM_ESSENCE;
        else
        {
            handler->PSendSysMessage("Usage: .mystic grant <catalyst|essence> [count]");
            return true;
        }
        p->AddItem(item, count);
        handler->PSendSysMessage("|cff33ff99[Mystic]|r Granted |cffffd700{}|r x {}.", count, which.c_str());
        SendKnown(p);   // refresh the panel's currency readout
        return true;
    }

    Acore::ChatCommands::ChatCommandTable GetCommands() const override
    {
        using namespace Acore::ChatCommands;
        static ChatCommandTable mysticTable =
        {
            { "learnall", HandleLearnAll, SEC_GAMEMASTER, Console::No },
            { "grant",    HandleGrant,    SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "mystic", mysticTable },
        };
        return commandTable;
    }
};

void AddSC_loom_enchants()
{
    new LoomEnchantsPlayerScript();
    new LoomEnchantsWorldScript();
    new LoomEnchantsCommandScript();
}
