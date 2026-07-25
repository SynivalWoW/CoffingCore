/*
 * mod-loom — LoomEchoEffects.h
 *
 * The data-driven effect engine for Shattered Reflections (Echoes). LoomEchoes.cpp owns the
 * roll/grant/apply loop (it AddAura()s each granted echo spell). Most echo spells are DUMMY auras whose
 * behaviour lived in Ebonhold's server (absent from the harvested client data), so this engine
 * RECONSTRUCTS that behaviour generically:
 *
 *   - One AuraScript ("loom_echo_effect") is bound (spell_script_names) to every echo that has a spec
 *     row in `mod_loom_echo_effects`. The same class handles BOTH proc echoes (DUMMY aura + DBC
 *     ProcFlags -> CheckProc/HandleProc) and periodic echoes (PERIODIC_DUMMY aura + DBC AuraInterval ->
 *     HandlePeriodic).
 *   - Magnitude is read from the aura itself: aurEff->GetAmount() (the per-tier base point, e.g. Rend
 *     the Weak Common=2, Rare=20) x the stack count, then multiplied by the spec's scaling k-factors
 *     (k_ap*AP + k_sp*SP + k_maxhp*MaxHP + k_proc*procAmount + k_stat*Stat + k_flat). So one formula
 *     covers "2% of attack power", "6% SP + 3% AP", "deal 50", "10% of the damage done", etc.
 *
 * The spec is pure DATA (one row per echo), so reconstructing the remaining echoes is authoring rows,
 * not C++. See out/gen_echo_worksheet.py for the source tooltips.
 */
#ifndef MOD_LOOM_ECHO_EFFECTS_H
#define MOD_LOOM_ECHO_EFFECTS_H

void AddSC_loom_echo_effects();

#endif
