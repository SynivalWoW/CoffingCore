/*
 * mod-loom — LoomPerkEffects.cpp   (see LoomPerkEffects.h)
 *
 * The FIRST instances of the perk-effect engine: real, per-rank C++ mechanics for perks whose
 * behaviour cannot be a static Spell.dbc aura. Both scripts gate on LoomPerks_GetRank at the moment
 * their event fires — which is self-healing for respec (rank -> 0 makes the gate fail and the effect
 * simply stops; Armor Mastery additionally tears its stat bonus down via LoomPerkEffects_Recompute).
 *
 *   Armor Mastery (perk 9640004) — PlayerScript. Inspects worn armor on login / equip: if every
 *       FILLED class-armor slot shares one subclass the player gets the FULL per-rank bonus, otherwise
 *       HALF. Bonus = +armor% (of current armor) + parry/block/hit rating, applied through the
 *       REVERSIBLE core stat APIs (HandleStatFlatModifier / ApplyRatingMod) and tracked per-player so
 *       each recompute cleanly reverses the prior grant before re-applying (no rank^2 compounding, no
 *       AddPct(+x)/AddPct(-x) asymmetry). Rank 10 = capstone armor%. Pure C++, no authored spells.
 *
 *   Double Strike (9610029) / Double Shot (9610030) — AuraScript proc on a passive DUMMY carrier
 *       (250071 / 250072, DBC ProcFlags authored in mod_loom_perk_effects_world.sql, learned via
 *       ApplyPerkSpells when the perk has a rank). Rank-scaled chance to grant ONE extra auto-attack
 *       (Windfury-style), with the mandatory extra-attack recursion guard. Rank-10 capstone (config-
 *       gated, default OFF) can fire one free known instant offensive ability on its own short ICD.
 *
 * Future perks: passive stat perks ride a rank-scaled aura through ApplyPerkSpells (no C++ needed).
 * Gear-aware or proc perks copy one of these two scripts (gate on rank, scale by rank, and remember
 * the respec teardown seam for anything that holds live stat state).
 */
#include "LoomPerkEffects.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "Timer.h"
#include "Unit.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <unordered_map>
#include <vector>

// Exported by LoomPerks.cpp — reads the account's live rank for this perk (no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

// Exported by LoomPerks.cpp — the CUMULATIVE per-rank NUMERIC magnitude for `perkId` at the account's
// current rank ('pct' rows are PERMILLE x10: 15 => +1.5%), plus its kind via outKind. Drives the generic
// marker-perk stat applier below (the 27 class-design perks whose effect spells are pure DUMMY auras).
int64 LoomPerks_GetRankAmount(Player const* player, uint32 perkId, std::string* outKind);

// Exported by LoomHunterPerks.cpp — re-applies the 3 Hunter perks' live state (reversible ledgers + pet
// carrier + capstones). Chained from LoomPerkEffects_Recompute so the existing rank-up/respec/login/equip
// seam drives the Hunter perks too, exactly as it already drives Armor Mastery.
void LoomHunterPerks_Recompute(Player* player);

// Exported by LoomResourcePerks.cpp — re-applies the reversible state of the 3 Resource perks (Soulrending
// exact cost-% + capstone demon buff + owner stat-share). Same login/equip/rank-up/respec seam.
void LoomResourcePerks_Recompute(Player* player);

// Exported by LoomElementalPerks.cpp — re-applies the reversible state of the 3 Elemental perks (Elemental
// Conflux's exact +%FFN spell-damage override; Tidewarden/Beacon are proc/marker/hook). Same seam.
void LoomElementalPerks_Recompute(Player* player);

// Exported by LoomFormPerks.cpp — re-applies the reversible state of the 3 Form perks (Windsaber speed buff +
// Carnage bleed-damage buff, both form-gated). Same login/equip/rank-up/respec seam.
void LoomFormPerks_Recompute(Player* player);

namespace
{
    // ── catalog perk ids ──────────────────────────────────────────────────────────
    constexpr uint32 PERK_ARMOR_MASTERY = 9640004;
    constexpr uint32 PERK_DOUBLE_STRIKE = 9610029;
    constexpr uint32 PERK_DOUBLE_SHOT   = 9610030;

    // Proc carriers authored in mod_loom_perk_effects_world.sql (passive DUMMY aura + DBC ProcFlags).
    constexpr uint32 SPELL_DOUBLE_STRIKE = 250071;   // melee auto + melee ability proc flags
    constexpr uint32 SPELL_DOUBLE_SHOT   = 250072;   // ranged auto + ranged ability proc flags

    // ── config (Loom.Perks.*) ─────────────────────────────────────────────────────
    bool   g_enabled            = true;
    float  g_amArmorPctPerRank  = 1.0f;     // +% armor per rank, ranks 1-9
    float  g_amArmorPctCapstone = 100.0f;   // rank-10 armor %
    int32  g_amRatingPerRank    = 10;       // parry + block + hit rating points granted per rank
    float  g_amMixedMult        = 0.5f;     // bonus multiplier when worn armor subclasses are mixed
    uint32 g_dsChancePerRank    = 10;       // Double Strike/Shot: +% extra-attack chance per rank
    bool   g_capstoneEnable     = false;    // rank-10 free-ability cast (opt-in until tuned in-game)
    uint32 g_capstoneChance     = 10;       // % chance a procced extra attack fires a free ability
    uint32 g_capstoneIcdMs      = 3000;

    // Marker-perk stat applier: rating points granted per 1% of the perk's intended stat. The marker perks
    // store '+X% rating' in PERMILLE; this converts a fractional percent into a deterministic, exactly
    // reversible RATING-points grant (1.5% * 14 = 21 points), the same design Armor Mastery / Hunter use.
    float  g_statMapRatingPerPct = 14.0f;
    // Spell-power perks have no fractional-capable WotLK percent aura, so '+X% spell damage/healing' is
    // realised as a reversible flat SPELL POWER proxy = pct * max(GetBaseSpellPowerBonus(), floor). The floor
    // keeps a low-gear caster from getting a near-zero bonus before they have spell power on gear.
    int32  g_statMapSpellPowerFloor = 200;

    // Marker-perk stat map (loaded from mod_loom_perk_stat_map at startup) + per-player applied ledger. The
    // applier itself (RecomputeMarkerPerks) lives further down; these declarations sit up here so the shared
    // OnPlayerLogout cleanup in LoomArmorMasteryScript can erase the ledger.
    enum MarkerOpKind : uint8 { OP_RATING = 0, OP_STAT = 1, OP_SPELLPOWER = 2 };
    enum MarkerBasis  : uint8 { BASIS_PCT = 0, BASIS_AP = 1, BASIS_STR = 2, BASIS_ARMOR = 3 };
    struct MarkerOp
    {
        uint8 kind    = OP_RATING;   // MarkerOpKind
        int32 cr      = 0;           // CombatRating (OP_RATING)
        int32 unitmod = 0;           // UnitMods      (OP_STAT)
        uint8 basis   = BASIS_PCT;   // MarkerBasis   (OP_STAT live basis)
    };
    std::unordered_map<uint32, std::vector<MarkerOp>> g_markerMap;            // perk_id -> ops
    // guid -> (perkId<<8 | opIdx) -> EXACT applied amount (reversed before each re-apply; no compounding).
    std::unordered_map<uint32, std::unordered_map<uint32, int32>> g_markerApplied;

    // Armor Mastery applied-amount ledger so a recompute reverses the EXACT prior grant. Cleared on
    // logout: the runtime stat mods die with the Player object, so a fresh login must start at zero.
    struct AmApplied { int32 armor = 0; int32 rating = 0; };
    std::unordered_map<uint32, AmApplied> g_amApplied;     // key = player guid counter

    // Double-attack capstone per-(player, perk) ICD timestamp.
    std::unordered_map<uint64, uint32> g_capstoneIcd;      // key = guid << 8 | perkBit

    // ════════════════════════════════════════════════════════════════════════════
    //  Armor Mastery
    // ════════════════════════════════════════════════════════════════════════════
    void RecomputeArmorMastery(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();

        // 1) Reverse any prior grant (apply = false with the EXACT stored amounts).
        auto it = g_amApplied.find(guid);
        if (it != g_amApplied.end())
        {
            AmApplied const& prev = it->second;
            if (prev.armor)
                player->HandleStatFlatModifier(UNIT_MOD_ARMOR, TOTAL_VALUE, float(prev.armor), false);
            if (prev.rating)
            {
                player->ApplyRatingMod(CR_PARRY,     prev.rating, false);
                player->ApplyRatingMod(CR_BLOCK,     prev.rating, false);
                player->ApplyRatingMod(CR_HIT_MELEE, prev.rating, false);
            }
            g_amApplied.erase(it);
        }

        uint8 const rank = g_enabled ? LoomPerks_GetRank(player, PERK_ARMOR_MASTERY) : 0;
        if (rank)
        {
            // 2) Is every FILLED class-armor slot the same subclass? (cloak/shirt/tabard/jewelry are
            //    excluded — cloak & shirt are always CLOTH regardless of class, which would falsely
            //    read a plate wearer as "mixed".)
            static uint8 const slots[] = {
                EQUIPMENT_SLOT_HEAD,  EQUIPMENT_SLOT_SHOULDERS, EQUIPMENT_SLOT_CHEST, EQUIPMENT_SLOT_WAIST,
                EQUIPMENT_SLOT_LEGS,  EQUIPMENT_SLOT_FEET,      EQUIPMENT_SLOT_WRISTS, EQUIPMENT_SLOT_HANDS };
            int32  subclass = -1;
            uint32 filled   = 0;
            bool   uniform  = true;
            for (uint8 s : slots)
            {
                Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, s);
                if (!item)
                    continue;                                   // empty slot does NOT break uniformity
                ItemTemplate const* t = item->GetTemplate();
                if (!t || t->Class != ITEM_CLASS_ARMOR)
                    continue;
                ++filled;
                if (subclass < 0)
                    subclass = int32(t->SubClass);
                else if (int32(t->SubClass) != subclass)
                    uniform = false;
            }
            float const mult = (filled > 0 && uniform) ? 1.0f : g_amMixedMult;

            // 3) Compute + apply reversible bonuses, scaled by rank (rank 10 = capstone armor %).
            float const armorPct = (rank >= 10) ? g_amArmorPctCapstone : (g_amArmorPctPerRank * float(rank));
            int32 const baseArmor = int32(player->GetArmor());   // our own contribution was removed in (1)
            int32 const armorAmt  = int32(float(baseArmor) * (armorPct / 100.0f) * mult);
            int32 const ratingAmt = int32(float(g_amRatingPerRank) * float(rank) * mult);

            if (armorAmt)
                player->HandleStatFlatModifier(UNIT_MOD_ARMOR, TOTAL_VALUE, float(armorAmt), true);
            if (ratingAmt)
            {
                player->ApplyRatingMod(CR_PARRY,     ratingAmt, true);
                player->ApplyRatingMod(CR_BLOCK,     ratingAmt, true);
                player->ApplyRatingMod(CR_HIT_MELEE, ratingAmt, true);
            }
            g_amApplied[guid] = AmApplied{ armorAmt, ratingAmt };
        }

        player->UpdateArmor();   // ApplyRatingMod self-recalculates; the flat armor mod needs this
    }

    class LoomArmorMasteryScript : public PlayerScript
    {
    public:
        LoomArmorMasteryScript() : PlayerScript("LoomArmorMasteryScript") {}

        void OnPlayerLogin(Player* player) override
        {
            if (g_enabled)
                RecomputeArmorMastery(player);   // fully in-world here (CanModifyStats() is true)
        }

        void OnPlayerEquip(Player* player, Item* /*it*/, uint8 /*bag*/, uint8 /*slot*/, bool /*update*/) override
        {
            // Skip the bulk equip pass during login load (ranks/stats not settled yet); OnPlayerLogin
            // does the initial apply once the character is in-world.
            if (g_enabled && player && player->IsInWorld())
                RecomputeArmorMastery(player);
        }

        void OnPlayerLogout(Player* player) override
        {
            if (!player)
                return;
            uint32 const guid = player->GetGUID().GetCounter();
            g_amApplied.erase(guid);
            g_markerApplied.erase(guid);   // marker-perk stat mods die with the Player object — start fresh next login
            g_capstoneIcd.erase((uint64(guid) << 8) | 0u);   // melee + ranged capstone ICD entries
            g_capstoneIcd.erase((uint64(guid) << 8) | 1u);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  Marker-perk PRIMARY-STAT applier (the 27 class-design perks 9650042-47 / 9650051-71)
    // ════════════════════════════════════════════════════════════════════════════
    // Those perks bind effect spells 250001-250030, which are pure DUMMY auras: the engine's per-rank
    // ChangeAmount on them is a no-op, so the perks did NOTHING. Here each perk's PRIMARY stat is applied
    // EXACTLY and reversibly (mirrors RecomputeArmorMastery): reverse the EXACT stored prior grant, then read
    // the perk's CUMULATIVE per-rank magnitude (mod_loom_perk_ranks.effect_amount, PERMILLE for 'pct'),
    // convert PERMILLE -> fraction (15 => 0.015 = 1.5%), and apply it as a reversible RATING / flat-stat /
    // spell-power grant. Fractional percents are honoured exactly because the grant is a float-computed
    // points/flat amount, never an integer-percent aura.
    //
    // The per-perk stat map is DATA: loaded at startup from mod_loom_perk_stat_map (generated by
    // out/perks/gen_perks.py from _marker_auras.json), so retuning which stat a marker carries needs no
    // recompile. C++-driven perks (Double Strike/Shot 9610029/30, Armor Mastery 9640004, Hunter slice
    // 9650048-50) are NOT in that table — their mechanics live in dedicated C++ above / in LoomHunterPerks.
    bool LoadMarkerMap()
    {
        g_markerMap.clear();
        QueryResult r = WorldDatabase.Query(
            "SELECT perk_id, op_index, kind, cr, unitmod, basis FROM mod_loom_perk_stat_map "
            "ORDER BY perk_id, op_index");
        if (!r)
            return false;
        do
        {
            Field* f = r->Fetch();
            MarkerOp op;
            uint32 pid = f[0].Get<uint32>();
            op.kind    = uint8(f[2].Get<uint32>());
            op.cr      = f[3].Get<int32>();
            op.unitmod = f[4].Get<int32>();
            op.basis   = uint8(f[5].Get<uint32>());
            g_markerMap[pid].push_back(op);
        } while (r->NextRow());
        return true;
    }

    // Reverse one op's stored grant (apply=false) using the EXACT amount last applied.
    void ApplyMarkerOp(Player* player, MarkerOp const& op, int32 amount, bool apply)
    {
        if (!amount)
            return;
        switch (op.kind)
        {
            case OP_RATING:
                player->ApplyRatingMod(CombatRating(op.cr), amount, apply);
                break;
            case OP_STAT:
                player->HandleStatFlatModifier(UnitMods(op.unitmod), TOTAL_VALUE, float(amount), apply);
                break;
            case OP_SPELLPOWER:
                player->ApplySpellPowerBonus(amount, apply);
                break;
            default:
                break;
        }
    }

    // Compute the amount THIS op should apply at the given fraction (e.g. 0.015 for +1.5%). The basis is read
    // live AFTER the prior grant has been reversed, so it is clean (no self-compounding) — identical to how
    // RecomputeArmorMastery reads GetArmor() post-teardown.
    int32 MarkerOpAmount(Player* player, MarkerOp const& op, double frac)
    {
        if (frac == 0.0)
            return 0;
        switch (op.kind)
        {
            case OP_RATING:
                // fractional percent -> deterministic, reversible rating POINTS (1.5% * 14 = 21).
                return int32(std::lround(frac * 100.0 * double(g_statMapRatingPerPct)));
            case OP_STAT:
            {
                double basisVal = 0.0;
                switch (op.basis)
                {
                    case BASIS_AP:    basisVal = double(player->GetTotalAttackPowerValue(BASE_ATTACK)); break;
                    case BASIS_STR:   basisVal = double(player->GetStat(STAT_STRENGTH)); break;
                    case BASIS_ARMOR: basisVal = double(player->GetArmor()); break;
                    default:          basisVal = 0.0; break;
                }
                return int32(std::lround(frac * basisVal));
            }
            case OP_SPELLPOWER:
            {
                double sp = double(std::max<int32>(int32(player->GetBaseSpellPowerBonus()), g_statMapSpellPowerFloor));
                return int32(std::lround(frac * sp));
            }
            default:
                return 0;
        }
    }

    void RecomputeMarkerPerks(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();

        // 1) reverse every prior grant EXACTLY (apply=false with the stored amounts).
        auto pit = g_markerApplied.find(guid);
        if (pit != g_markerApplied.end())
        {
            for (auto const& kv : pit->second)
            {
                uint32 const perkId = kv.first >> 8;
                uint32 const opIdx  = kv.first & 0xFFu;
                auto mit = g_markerMap.find(perkId);
                if (mit != g_markerMap.end() && opIdx < mit->second.size())
                    ApplyMarkerOp(player, mit->second[opIdx], kv.second, false);
            }
            g_markerApplied.erase(pit);
        }

        if (!g_enabled)
        {
            player->UpdateAllStats();
            return;
        }

        // 2) re-apply at the CURRENT rank for every mapped perk the player holds.
        std::unordered_map<uint32, int32> applied;
        for (auto const& mkv : g_markerMap)
        {
            uint32 const perkId = mkv.first;
            std::string kind;
            int64 const permille = LoomPerks_GetRankAmount(player, perkId, &kind);   // 0 when unallocated
            if (permille == 0 || kind != "pct")
                continue;
            double const frac = double(permille) / 1000.0;   // 15 (permille) -> 0.015 = 1.5%
            for (uint32 opIdx = 0; opIdx < mkv.second.size(); ++opIdx)
            {
                MarkerOp const& op = mkv.second[opIdx];
                int32 const amt = MarkerOpAmount(player, op, frac);
                if (!amt)
                    continue;
                ApplyMarkerOp(player, op, amt, true);
                applied[(perkId << 8) | opIdx] = amt;
            }
        }
        if (!applied.empty())
            g_markerApplied[guid] = std::move(applied);

        player->UpdateAllStats();   // flat stat mods need a stat refresh; ApplyRatingMod self-recalculates
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Double Strike / Double Shot — extra-attack proc
    // ════════════════════════════════════════════════════════════════════════════
    uint32 PerkForCarrier(uint32 spellId)
    {
        return spellId == SPELL_DOUBLE_SHOT ? PERK_DOUBLE_SHOT : PERK_DOUBLE_STRIKE;
    }

    // Rank-10 capstone: small chance to fire one free, known, instant, offensive ability at the
    // current victim, on its own short ICD. Config-gated (default OFF) until the candidate predicate
    // is tuned in-game — the core extra-attack proc works without it.
    void TryCapstoneCast(Player* p, uint32 carrierSpellId)
    {
        if (!g_capstoneEnable)
            return;
        Unit* victim = p->GetVictim();
        if (!victim || !p->IsValidAttackTarget(victim))
            return;

        uint64 const key = (uint64(p->GetGUID().GetCounter()) << 8) | (carrierSpellId == SPELL_DOUBLE_SHOT ? 1u : 0u);
        uint32 const now = getMSTime();
        auto icd = g_capstoneIcd.find(key);
        if (icd != g_capstoneIcd.end() && getMSTimeDiff(icd->second, now) < g_capstoneIcdMs)
            return;

        std::vector<uint32> cands;
        for (auto const& kv : p->GetSpellMap())
        {
            if (kv.second->State == PLAYERSPELL_REMOVED || !kv.second->Active)
                continue;
            SpellInfo const* si = sSpellMgr->GetSpellInfo(kv.first);
            if (!si || si->IsPassive() || si->IsPositive())
                continue;
            if (si->CalcCastTime() > 0)                                 // instant only
                continue;
            if (p->HasSpellCooldown(kv.first))
                continue;
            if (si->CheckExplicitTarget(p, victim) != SPELL_CAST_OK)
                continue;
            cands.push_back(kv.first);
        }
        if (cands.empty())
            return;
        p->CastSpell(victim, cands[urand(0, uint32(cands.size()) - 1)], true);
        g_capstoneIcd[key] = now;
    }

    class loom_perk_double_attack : public AuraScript
    {
        PrepareAuraScript(loom_perk_double_attack);

        bool CheckProc(ProcEventInfo& /*eventInfo*/)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return false;
            // The granted extra attack itself re-fires the proc flags -> mandatory recursion guard.
            if (p->GetLastExtraAttackSpell() == GetId())
                return false;
            uint8 rank = LoomPerks_GetRank(p, PerkForCarrier(GetId()));
            if (!rank)
                return false;
            uint32 chance = g_dsChancePerRank * uint32(rank);
            return roll_chance_i(int32(std::min<uint32>(chance, 100)));
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return;
            p->SetLastExtraAttackSpell(GetId());
            p->AddExtraAttacks(1);

            if (LoomPerks_GetRank(p, PerkForCarrier(GetId())) >= 10 && roll_chance_i(int32(g_capstoneChance)))
                TryCapstoneCast(p, GetId());
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_double_attack::CheckProc);
            OnEffectProc += AuraEffectProcFn(loom_perk_double_attack::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  config
    // ════════════════════════════════════════════════════════════════════════════
    class LoomPerkEffectsWorldScript : public WorldScript
    {
    public:
        LoomPerkEffectsWorldScript() : WorldScript("LoomPerkEffectsWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_amArmorPctPerRank  = sConfigMgr->GetOption<float>("Loom.Perks.ArmorMastery.ArmorPctPerRank", 1.0f);
            g_amArmorPctCapstone = sConfigMgr->GetOption<float>("Loom.Perks.ArmorMastery.ArmorPctCapstone", 100.0f);
            g_amRatingPerRank    = sConfigMgr->GetOption<int32>("Loom.Perks.ArmorMastery.RatingPerRank", 10);
            g_amMixedMult        = sConfigMgr->GetOption<float>("Loom.Perks.ArmorMastery.MixedMultiplier", 0.5f);
            g_dsChancePerRank    = sConfigMgr->GetOption<uint32>("Loom.Perks.DoubleAttack.ChancePerRank", 10);
            g_capstoneEnable     = sConfigMgr->GetOption<bool>("Loom.Perks.DoubleAttack.Capstone.Enable", false);
            g_capstoneChance     = sConfigMgr->GetOption<uint32>("Loom.Perks.DoubleAttack.Capstone.Chance", 10);
            g_capstoneIcdMs      = sConfigMgr->GetOption<uint32>("Loom.Perks.DoubleAttack.Capstone.IcdMs", 3000);
            g_statMapRatingPerPct    = sConfigMgr->GetOption<float>("Loom.Perks.StatMap.RatingPerPct", 14.0f);
            g_statMapSpellPowerFloor = sConfigMgr->GetOption<int32>("Loom.Perks.StatMap.SpellPowerFloor", 200);
        }

        // The world DB is available here (config-load runs before it). Load the marker-perk stat map once.
        void OnStartup() override
        {
            bool const ok = LoadMarkerMap();
            LOG_INFO("module", "mod-loom: perk marker stat-map loaded {} perks ({}).",
                     uint32(g_markerMap.size()), ok ? "table present" : "mod_loom_perk_stat_map MISSING — markers inert");
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
void LoomPerkEffects_Recompute(Player* player)
{
    RecomputeArmorMastery(player);
    RecomputeMarkerPerks(player);         // the 27 class-design marker perks (reversible per-rank stat ledger)
    LoomHunterPerks_Recompute(player);   // the 3 Hunter perks share this login/equip/rank-up/respec seam
    LoomResourcePerks_Recompute(player); // the 3 Resource perks (Soulrending ledgers) share the same seam
    LoomElementalPerks_Recompute(player);// the 3 Elemental perks (Conflux +%FFN override) share the same seam
    LoomFormPerks_Recompute(player);     // the 3 Form perks (Windsaber/Carnage form-gated reversible buffs)
}

bool LoomPerks_HasArmorMastery(Player const* player)
{
    return player && LoomPerks_GetRank(player, PERK_ARMOR_MASTERY) > 0;
}

void AddSC_loom_perk_effects()
{
    new LoomArmorMasteryScript();
    new LoomPerkEffectsWorldScript();
    RegisterSpellScript(loom_perk_double_attack);
}
