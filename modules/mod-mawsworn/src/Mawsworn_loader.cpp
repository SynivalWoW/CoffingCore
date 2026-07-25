/*
 * CoffingQuest — mod-mawsworn
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 *
 * The umbrella loader calls Addmod_mawswornScripts() (name MUST match the
 * module folder: mod-mawsworn -> Addmod_mawswornScripts).
 */

void AddSC_mawsworn_core();
void AddSC_mawsworn_capstones();

void Addmod_mawswornScripts()
{
    AddSC_mawsworn_core();
    AddSC_mawsworn_capstones();
}
