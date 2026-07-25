/*
 * mod-loom-paragon — loader.cpp
 *
 * AzerothCore module entry point. The function name is mandated by the folder
 * name (hyphens -> underscores):  mod-loom-paragon -> Addmod_loom_paragonScripts().
 * CollectSourceFiles() auto-globs src/*.cpp; this module ships no CMakeLists.txt.
 */

void AddSC_mod_loom_paragon();
void AddSC_mod_loom_paragon_guild_hub();

void Addmod_loom_paragonScripts()
{
    AddSC_mod_loom_paragon();
    AddSC_mod_loom_paragon_guild_hub();
}
