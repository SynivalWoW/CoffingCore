/*
 * mod-loom-loot — loader.cpp
 *
 * AzerothCore module entry point. The function name is mandated by the
 * folder name (hyphens converted to underscores):
 *
 *   Folder:   mod-loom-loot
 *   Function: Addmod_loom_lootScripts()
 *
 * cmake's CollectSourceFiles() picks up every .cpp under src/ automatically;
 * this module ships NO CMakeLists.txt of its own.
 */

#include "ScriptMgr.h"
#include "mod_loom_loot.h"

void Addmod_loom_lootScripts()
{
    AddSC_mod_loom_loot();
}
