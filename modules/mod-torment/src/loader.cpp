/*
 * mod-torment — loader.cpp
 *
 * AzerothCore module entry point. The function name is mandated by the folder
 * name (hyphens -> underscores): mod-torment -> Addmod_tormentScripts().
 * CollectSourceFiles() auto-globs src/; no CMakeLists.txt.
 *
 * Standalone hardmode/torment difficulty module, carved out of mod-loom for the
 * Next Journey relaunch. Shares the loom AAM0x9 transport (links against mod-loom,
 * which must be present).
 */

void AddSC_torment();

void Addmod_tormentScripts()
{
    AddSC_torment();
}
