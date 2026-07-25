/*
 * CoffingQuest — mod-devastation
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The umbrella loader calls Addmod_devastationScripts() (name must match the
 * folder mod-devastation); keep that signature stable.
 */

void AddSC_devastation_core();
void AddSC_devastation_capstones();

void Addmod_devastationScripts()
{
    AddSC_devastation_core();
    AddSC_devastation_capstones();
}
