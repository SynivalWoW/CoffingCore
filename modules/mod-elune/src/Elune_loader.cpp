/*
 * CoffingQuest — mod-elune
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles
 * (no CMakeLists.txt needed; the engine globs the module's src tree).
 *
 * The umbrella loader calls Addmod_eluneScripts() — the name MUST match the
 * folder (mod-elune).  Keep it.
 */

void AddSC_elune_core();
void AddSC_elune_capstones();

void Addmod_eluneScripts()
{
    AddSC_elune_core();
    AddSC_elune_capstones();
}
