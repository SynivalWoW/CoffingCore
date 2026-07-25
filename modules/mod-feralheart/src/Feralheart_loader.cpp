/*
 * CoffingQuest — mod-feralheart
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The umbrella/module loader calls Addmod_feralheartScripts() (name must match
 * the module folder: mod-feralheart -> Addmod_feralheartScripts).
 */

void AddSC_feralheart_core();
void AddSC_feralheart_capstones();

void Addmod_feralheartScripts()
{
    AddSC_feralheart_core();
    AddSC_feralheart_capstones();
}
