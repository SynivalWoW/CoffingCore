/*
 * CoffingQuest — mod-evoker
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 */

void AddSC_evoker_core();
void AddSC_evoker_capstones();

void Addmod_evokerScripts()
{
    AddSC_evoker_core();
    AddSC_evoker_capstones();
}
