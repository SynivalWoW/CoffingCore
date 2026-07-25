/*
 * CoffingQuest — mod-arrakoa
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The exported entry point MUST match the module folder name (mod-arrakoa).
 */

void AddSC_arrakoa_core();
void AddSC_arrakoa_capstones();

void Addmod_arrakoaScripts()
{
    AddSC_arrakoa_core();
    AddSC_arrakoa_capstones();
}
