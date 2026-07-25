/*
 * mod-dualclass — dualclass_loader.cpp
 * Module entry point. AzerothCore's CollectSourceFiles auto-discovers
 * this and its sibling .cpp files — NO CMakeLists.txt required or
 * provided, per standing convention.
 *
 * AddDualClassScripts() is the function name declared in loader.h,
 * which is what the top-level generated script_loader.cpp calls to
 * pull this module's scripts into the worldserver binary. Per AC
 * convention (confirmed against official create-a-module doc): the
 * function name is Add + <unique module identifier> + Scripts.
 *
 * The Add*Scripts() functions below are forward-declared here and
 * implemented in their respective files; this keeps the registration
 * surface in one place for easy auditing of what the module loads.
 */

void AddDualClassPlayerScripts();
void AddDualClassCommandScripts();
void AddDualClassAddonCommScripts();
void AddDualClassCacheExporterScripts();
void AddDualClassActivationScripts();   // player-facing, attunement-gated unlock (DESTRUCTIVE)
void AddDualClassSigilScripts();        // "Sigil of the Second Self" affix force-affect GlobalScript

// NOTE: the generated ModulesLoader derives this name from the module DIRECTORY
// (mod-dualclass -> Addmod_dualclassScripts), not from a doc convention.
void Addmod_dualclassScripts()
{
    AddDualClassPlayerScripts();
    AddDualClassCommandScripts();
    AddDualClassAddonCommScripts();
    AddDualClassCacheExporterScripts();
    AddDualClassActivationScripts();
    AddDualClassSigilScripts();
}
