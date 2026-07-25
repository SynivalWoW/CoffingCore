/*
 * CoffingQuest — mod-ascendance
 * Module loader — AzerothCore auto-discovers this file via CollectSourceFiles.
 * The entry-point name MUST match the module folder: Addmod_ascendanceScripts.
 */

void AddSC_ascendance();
void AddSC_ascendance_capstones();

void Addmod_ascendanceScripts()
{
    AddSC_ascendance();
    AddSC_ascendance_capstones();
}
