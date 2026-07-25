/*
 * mod-dualclass — DualClassSigilScript.cpp
 *
 * The "Sigil of the Second Self" affix (mod-loom-loot effectKind 8) grants a carrier aura
 * 611006 with two ADD_PCT_MODIFIER effects (SPELLMOD_COST + SPELLMOD_COOLDOWN, amount −X%).
 * A spell modifier normally only affects spells sharing its SpellFamily + a flag96 mask —
 * but the dual-class signature CLONES span every off-class and share no family. This
 * GlobalScript force-affects the Sigil mod onto exactly this character's signature set:
 * SpellInfo::IsAffectedBySpellMod treats the spell as affected when this hook returns FALSE
 * (before the family/mask test). Returning the default TRUE leaves every other spellmod
 * untouched. No core edit.
 */

#include "ScriptMgr.h"
#include "Player.h"            // struct SpellModifier { op, type, value, mask, spellId, ownerAura }
#include "SpellInfo.h"
#include "SpellAuras.h"

// Cross-module (mod-dualclass's own export, forward-declared to avoid the header): is spellId
// one of this character's cloned dual-class signatures? Defined in DualClassInfoApi.cpp.
bool DualClassInfo_IsSignature(uint32 guidLow, uint32 spellId);

namespace
{
    // mod-loom-loot's Sigil carrier spell id (611xxx affix-effect band). Hardcoded here to
    // avoid pulling mod_loom_loot.h into mod-dualclass; kept in sync with LoomAffixEffects.cpp.
    constexpr uint32 SPELL_AFFIX_SIGIL = 611006;
}

class DualClass_SigilScript : public GlobalScript
{
public:
    DualClass_SigilScript() : GlobalScript("DualClass_SigilScript") {}

    bool OnIsAffectedBySpellModCheck(SpellInfo const* /*affectSpell*/, SpellInfo const* checkSpell,
                                     SpellModifier const* mod) override
    {
        if (!mod || mod->spellId != SPELL_AFFIX_SIGIL || !checkSpell)
            return true;   // not our Sigil mod -> default family/mask test, unchanged
        Unit* owner = mod->ownerAura ? mod->ownerAura->GetUnitOwner() : nullptr;
        Player* p = owner ? owner->ToPlayer() : nullptr;
        if (p && DualClassInfo_IsSignature(p->GetGUID().GetCounter(), checkSpell->Id))
            return false;  // FORCE-affect: Sigil cuts this signature's cost & cooldown
        return true;
    }
};

void AddDualClassSigilScripts()
{
    new DualClass_SigilScript();
}
