/*
 * CoffingQuest — mod-lichbane
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The umbrella ModulesScriptLoader calls Addmod_lichbaneScripts() (the name
 * is derived from the module folder "mod-lichbane").
 */

void AddSC_lichbane_core();
void AddSC_lichbane_capstones();

void Addmod_lichbaneScripts()
{
    AddSC_lichbane_core();
    AddSC_lichbane_capstones();
}
