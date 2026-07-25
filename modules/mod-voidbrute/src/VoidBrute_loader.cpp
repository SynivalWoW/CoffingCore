/*
 * CoffingQuest — mod-voidbrute
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The entry point name MUST match the module folder: mod-voidbrute ->
 * Addmod_voidbruteScripts().
 */

void AddSC_voidbrute_core();
void AddSC_voidbrute_capstones();

void Addmod_voidbruteScripts()
{
    AddSC_voidbrute_core();
    AddSC_voidbrute_capstones();
}
