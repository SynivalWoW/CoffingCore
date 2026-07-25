/*
 * CoffingQuest — mod-windsaber
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 */

void AddSC_windsaber_core();
void AddSC_windsaber_capstones();

void Addmod_windsaberScripts()
{
    AddSC_windsaber_core();
    AddSC_windsaber_capstones();
}
