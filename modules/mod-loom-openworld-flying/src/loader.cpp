/*
 * mod-loom-openworld-flying — loader.cpp
 *
 * AzerothCore module entry point. The loader function name is mandated by the
 * module folder name with hyphens replaced by underscores:
 *     mod-loom-openworld-flying  ->  Addmod_loom_openworld_flyingScripts()
 *
 * CollectSourceFiles() auto-globs src/*.cpp, so this module ships NO
 * CMakeLists.txt. Each .cpp exposes one AddSC_* function that we call here.
 */

void AddSC_mod_loom_openworld_flying();

void Addmod_loom_openworld_flyingScripts()
{
    AddSC_mod_loom_openworld_flying();
}
