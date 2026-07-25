/*
 * CoffingQuest — mod-tower-of-souls — loader.cpp
 *
 * AzerothCore module entry point. The function name is mandated by the folder
 * name (hyphens -> underscores): mod-tower-of-souls -> Addmod_loom_vigilScripts().
 * CollectSourceFiles() auto-globs src/ (and subdirs); this module ships no
 * CMakeLists.txt, matching the project's other modules (e.g. mod-loom).
 *
 * Tower of Souls: an endless, Gears-of-War "Horde"-style wave-defense mode.
 * Phased per-group runs just outside Icecrown Citadel (relocating to Ulduar
 * after wave 25). See LoomVigil.cpp for the full design header.
 */

void AddSC_tower_of_souls();  // wave engine + `.tower` command + persistence

void Addmod_loom_vigilScripts()
{
    AddSC_tower_of_souls();
}
