/*
 * CoffingQuest — mod-ursoc
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles
 * and the generated ModulesLoader calls Addmod_ursocScripts() (folder name
 * mod-ursoc -> Addmod_ursocScripts, hyphens dropped).
 */

void AddSC_ursoc_core();
void AddSC_ursoc_capstones();

void Addmod_ursocScripts()
{
    AddSC_ursoc_core();
    AddSC_ursoc_capstones();
}
