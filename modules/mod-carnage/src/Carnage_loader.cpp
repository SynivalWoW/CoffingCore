/*
 * CoffingQuest — mod-carnage
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 */

void AddSC_carnage_core();
void AddSC_carnage_capstones();

void Addmod_carnageScripts()
{
    AddSC_carnage_core();
    AddSC_carnage_capstones();
}
