/*
 * mod-loom — LoomSurgePerks.cpp   (the 6 SURGE perks — Arcane / Crusader's / Divine / Fel / Nature's / Storm)
 *
 * USER SPEC (confirmed: "passive cost cut + separate instant chance"): each Surge perk grants TWO effects,
 * both carried on ONE passive proc carrier the perk learns (effect_spell_id, EquippedItemClass=-1):
 *
 *   (A) PASSIVE resource-cost reduction that scales to NO cost at rank 10. This is NOT handled in this file —
 *       it is the carrier's EFFECT_0, a SPELL_AURA_MOD_POWER_COST_SCHOOL_PCT (=72) aura, base amount -10,
 *       MiscValue = school mask ALL (127). LoomPerks::ApplyPerkSpells drives it via its legacy base*rank path
 *       (no Phase-1 numeric override on these perks), so rank r => -10*r % (rank 10 = -100% = free). Authored
 *       in mod_loom_perk_surge_world.sql (gen_perk_surge_carriers.py). Pure DBC + the existing engine —
 *       integer-clean, reversible on respec (ApplyPerkSpells RemoveAuras + re-AddAura on every recompute).
 *
 *   (B) SEPARATE 2.5%/rank chance (cap 25% at rank 10) on the class's ABILITY USE to trigger an INSTANT cast.
 *       This IS this file: the carrier's EFFECT_1 is a DUMMY proc bound to loom_perk_surge below. On a class
 *       ability (spell-cast proc flags), CheckProc rolls 25*rank permille (2.5%*rank). On success HandleProc
 *       applies the "instant" self-buff:
 *         * CASTER classes (all 6 current Surges are mana casters) -> SPELL_INSTANT_CAST (250456 "Surge of
 *           Power"): a Presence-of-Mind-style SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK (=65) at -100 (cast time
 *           -100% = instant), 10s. The loom_perk_surge_instant PlayerScript removes it after the NEXT cast
 *           that actually HAD a cast time -> "next cast instant".
 *         * MELEE / no-cast classes -> SPELL_OFFGCD_BUFF (250457 "Surge of Momentum"): a brief no-GCD buff
 *           the player's next ability reads to skip the global cooldown. ──────────────────────────────────
 *           Per spec, for melee/no-cast classes "instant" means the next ability is OFF-GCD. As of 2026-06-24
 *           the 3 melee Hazard classes that had NO Surge now do: Furious Surge (9640029/Warrior, carrier
 *           250465), Hunter's Surge (9640030/Hunter, 250466), Runic Surge (9640031/DK, 250467) — authored by
 *           gen_perk_surge_melee_carriers.py, same structure as the casters, MOD_POWER_COST_SCHOOL_PCT cost
 *           cut + the SAME loom_perk_surge proc routed (by PickInstantBuff) to 250457. The off-GCD CONSUMPTION
 *           is implemented below by loom_perk_surge_offgcd (PlayerScript): when 250457 is up, the next ability
 *           with a global cooldown has its GCD cancelled (immediate + a 0ms deferred cancel that covers the
 *           instant-ability case where Spell::prepare() triggers the GCD AFTER OnPlayerSpellCast), then 250457
 *           is consumed (one-shot, recursion-safe).
 *
 * Each carrier gates on LoomPerks_GetRank at proc time (self-healing for respec — rank 0 -> CheckProc fails,
 * and ApplyPerkSpells has already stripped the carrier aura). Mirrors LoomSlowPerks / LoomBespokePerks /
 * LoomHunterPerks exactly. Registered in loader.cpp as AddSC_loom_surge_perks().
 */
#include "CharmInfo.h"
#include "Config.h"
#include "EventProcessor.h"
#include "Log.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "Spell.h"
#include "SpellAuraDefines.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellScript.h"
#include "Unit.h"

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids (class read from the Hazard allocation; all 6 are mana CASTERS) ──
    constexpr uint32 PERK_ARCANE   = 9640003;   // Arcane Surge    -> Mage    (128)
    constexpr uint32 PERK_CRUSADER = 9640008;   // Crusader's Surge-> Paladin (2)
    constexpr uint32 PERK_DIVINE   = 9640010;   // Divine Surge    -> Priest  (16)
    constexpr uint32 PERK_FEL      = 9640013;   // Fel Surge       -> Warlock (256)
    constexpr uint32 PERK_NATURE   = 9640016;   // Nature's Surge  -> Druid   (1024)
    constexpr uint32 PERK_STORM    = 9640019;   // Storm Surge     -> Shaman  (64)

    // ── NEW melee Surge perks (authored 2026-06-24 — gen_perk_surge_melee_carriers.py) ──
    //    The 3 melee/no-cast Hazard classes got no caster Surge. These route the proc to the OFF-GCD buff.
    constexpr uint32 PERK_FURIOUS  = 9640029;   // Furious Surge   -> Warrior      (1)
    constexpr uint32 PERK_HUNTERS  = 9640030;   // Hunter's Surge  -> Hunter       (4)
    constexpr uint32 PERK_RUNIC    = 9640031;   // Runic Surge     -> Death Knight (32)

    // ── custom carriers (authored in mod_loom_perk_surge_world.sql, EquippedItemClass=-1) ──
    constexpr uint32 SPELL_ARCANE_CARRIER   = 250450;
    constexpr uint32 SPELL_CRUSADER_CARRIER = 250451;
    constexpr uint32 SPELL_DIVINE_CARRIER   = 250452;
    constexpr uint32 SPELL_FEL_CARRIER      = 250453;
    constexpr uint32 SPELL_NATURE_CARRIER   = 250454;
    constexpr uint32 SPELL_STORM_CARRIER    = 250455;
    // ── NEW melee carriers (mod_loom_perk_surge_melee_world.sql) ──
    constexpr uint32 SPELL_FURIOUS_CARRIER  = 250465;
    constexpr uint32 SPELL_HUNTERS_CARRIER  = 250466;
    constexpr uint32 SPELL_RUNIC_CARRIER    = 250467;

    // ── the two shared "instant" buffs ─────────────────────────────────────────────
    constexpr uint32 SPELL_INSTANT_CAST = 250456;   // caster: next cast-time spell is instant (Presence-of-Mind style)
    constexpr uint32 SPELL_OFFGCD_BUFF  = 250457;   // melee: next ability off-GCD (FLAGGED — no melee Surge donor yet)

    // ── config (Loom.Perks.Surge.*) ────────────────────────────────────────────────
    bool   g_enabled            = true;
    uint32 g_instantPermillePer = 25;   // 25 permille = 2.5% per rank (rank10 = 250 = 25.0%)

    // Map a carrier spell id back to its perk id (the rank gate reads the perk, not the carrier).
    uint32 PerkForCarrier(uint32 spellId)
    {
        switch (spellId)
        {
            case SPELL_ARCANE_CARRIER:   return PERK_ARCANE;
            case SPELL_CRUSADER_CARRIER: return PERK_CRUSADER;
            case SPELL_DIVINE_CARRIER:   return PERK_DIVINE;
            case SPELL_FEL_CARRIER:      return PERK_FEL;
            case SPELL_NATURE_CARRIER:   return PERK_NATURE;
            case SPELL_STORM_CARRIER:    return PERK_STORM;
            case SPELL_FURIOUS_CARRIER:  return PERK_FURIOUS;
            case SPELL_HUNTERS_CARRIER:  return PERK_HUNTERS;
            case SPELL_RUNIC_CARRIER:    return PERK_RUNIC;
            default:                     return 0;
        }
    }

    // Route the "instant" buff by the player's class: casters get the next-cast-instant buff; melee/no-cast
    // classes get the off-GCD buff. (All 6 EXISTING Surge perks are casters; the melee branch is reachable
    // only if a melee Surge donor is added later — see the MELEE INTERPRETATION FLAG in the file header.)
    uint32 PickInstantBuff(Player* p)
    {
        switch (p->getClass())
        {
            case CLASS_WARRIOR:        // Furious Surge (9640029)
            case CLASS_ROGUE:
            case CLASS_HUNTER:         // Hunter's Surge (9640030) — FOCUS abilities, treated as off-GCD
            case CLASS_DEATH_KNIGHT:   // Runic Surge (9640031)
                return SPELL_OFFGCD_BUFF;   // pure melee/ranged-physical / no real cast bar -> off-GCD
            default:
                return SPELL_INSTANT_CAST;  // mana/cast classes (Mage/Pal/Priest/Warlock/Druid/Shaman)
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  loom_perk_surge — the shared proc AuraScript bound to all 6 carriers (EFFECT_1 DUMMY)
    // ════════════════════════════════════════════════════════════════════════════
    class loom_perk_surge : public AuraScript
    {
        PrepareAuraScript(loom_perk_surge);

        bool CheckProc(ProcEventInfo& /*eventInfo*/)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return false;
            uint32 const perkId = PerkForCarrier(GetId());
            if (!perkId)
                return false;
            uint8 const rank = LoomPerks_GetRank(p, perkId);
            if (!rank)
                return false;
            // Already empowered? don't waste a proc refreshing an unconsumed buff.
            if (p->HasAura(SPELL_INSTANT_CAST) || p->HasAura(SPELL_OFFGCD_BUFF))
                return false;
            // 2.5% per rank => 25 permille * rank, rolled out of 1000.
            uint32 const permille = g_instantPermillePer * uint32(rank);
            return urand(1, 1000) <= permille;
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
        {
            PreventDefaultAction();   // the DUMMY effect never triggers/does anything itself
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return;
            p->CastSpell(p, PickInstantBuff(p), true);   // self-buff (instant-cast or off-GCD)
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_surge::CheckProc);
            // Carrier EFFECT_1 is the DUMMY (EffectAura=4); EFFECT_0 is the cost-cut aura (handled by the engine).
            OnEffectProc += AuraEffectProcFn(loom_perk_surge::HandleProc, EFFECT_1, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  loom_perk_surge_instant — consume the caster "next cast instant" buff after one real cast
    // ════════════════════════════════════════════════════════════════════════════
    // The buff (250456) is SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK -100, applied during the next Spell::prepare
    // BEFORE OnPlayerSpellCast fires (m_casttime is computed earlier in prepare), so the buffed cast already
    // benefited. We remove the buff here so it lasts exactly one cast-time spell ("next cast instant"). We only
    // consume on a spell whose BASE cast time was > 0 (don't waste the buff on an already-instant ability), and
    // never on the buff's own application or a triggered/passive cast.
    class loom_perk_surge_instant : public PlayerScript
    {
    public:
        loom_perk_surge_instant() : PlayerScript("loom_perk_surge_instant") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell)
                return;
            if (!player->HasAura(SPELL_INSTANT_CAST))
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!si || si->Id == SPELL_INSTANT_CAST)
                return;
            // Only "spend" the buff on a spell that genuinely had a cast time at base (so the player feels the
            // instant). CalcCastTime(nullptr) gives the un-hasted base cast time (uint32), unaffected by the
            // -100% buff. == 0 => already instant, don't waste the buff.
            if (si->CalcCastTime(nullptr) == 0)
                return;
            player->RemoveAurasDueToSpell(SPELL_INSTANT_CAST);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  loom_perk_surge_offgcd — consume the melee "next ability off-GCD" buff (250457) on one ability
    // ════════════════════════════════════════════════════════════════════════════
    // The off-GCD buff (250457 'Surge of Momentum') makes the player's NEXT ability ignore the global
    // cooldown. The GCD itself is set by Spell::TriggerGlobalCooldown(), which AzerothCore fires at the END
    // of Spell::prepare() — i.e. AFTER OnPlayerSpellCast runs (for instant abilities prepare()->cast(true)->
    // OnPlayerSpellCast happens, THEN prepare() triggers the GCD; for cast-time abilities the GCD is already
    // set by the time cast()/OnPlayerSpellCast runs). To cover BOTH cases with NO core edit we:
    //   1) cancel the GCD now (handles cast-time abilities whose GCD is already in the manager), and
    //   2) schedule a 0ms deferred cancel on the player's own EventProcessor that runs on the very next world
    //      update tick — by then prepare() has fully returned and the GCD for an instant ability IS in the
    //      manager, so the deferred cancel clears it. The deferred event lives on m_Events (owned by the
    //      player), so it is safe to capture the Player* (the processor is torn down with the player and the
    //      event runs the same tick, before any further player action).
    // One-shot: the buff is removed immediately, so exactly one ability is made off-GCD. We only spend on a
    // real ability that actually HAS a global cooldown (StartRecoveryTime > 0) and never on the buff itself
    // or a triggered/passive cast.
    class loom_perk_surge_offgcd : public PlayerScript
    {
    public:
        loom_perk_surge_offgcd() : PlayerScript("loom_perk_surge_offgcd") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell)
                return;
            if (!player->HasAura(SPELL_OFFGCD_BUFF))
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!si || si->Id == SPELL_OFFGCD_BUFF)
                return;
            // Only spend on an ability that genuinely incurs a global cooldown (so the buff isn't wasted on a
            // GCD-free ability). StartRecoveryTime is the spell's base GCD in ms; 0 => no GCD to skip.
            if (si->StartRecoveryTime == 0)
                return;

            // Consume the buff up front -> exactly one ability is made off-GCD (recursion-safe: the buff is
            // already gone before the deferred cancel / any chained cast can re-enter this hook).
            player->RemoveAurasDueToSpell(SPELL_OFFGCD_BUFF);

            // (1) cancel the GCD already in the manager (cast-time abilities: GCD set during prepare()).
            player->GetGlobalCooldownMgr().CancelGlobalCooldown(si);

            // (2) deferred cancel on the next tick (instant abilities: GCD is triggered AFTER this hook, at the
            //     tail of Spell::prepare()). Capturing si is safe — SpellInfo objects are long-lived singletons.
            player->m_Events.AddEventAtOffset([player, si]()
            {
                player->GetGlobalCooldownMgr().CancelGlobalCooldown(si);
            }, Milliseconds(0));
        }
    };

    // ── config ────────────────────────────────────────────────────────────────────
    class LoomSurgePerksWorldScript : public WorldScript
    {
    public:
        LoomSurgePerksWorldScript() : WorldScript("LoomSurgePerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_instantPermillePer = sConfigMgr->GetOption<uint32>("Loom.Perks.Surge.InstantPermillePerRank", 25);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
void AddSC_loom_surge_perks()
{
    new LoomSurgePerksWorldScript();
    new loom_perk_surge_instant();
    new loom_perk_surge_offgcd();
    RegisterSpellScript(loom_perk_surge);
}
