/*
 * CoffingQuest — mod-gronnwalker
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 */

void AddSC_gronnwalker_core();
void AddSC_gronnwalker_capstones();

void Addmod_gronnwalkerScripts()
{
    AddSC_gronnwalker_core();
    AddSC_gronnwalker_capstones();
}
