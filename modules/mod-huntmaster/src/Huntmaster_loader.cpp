/*
 * CoffingQuest — mod-huntmaster
 * Module loader — AzerothCore auto-discovers this file.
 */

void AddSC_huntmaster_core();
void AddSC_huntmaster_capstones();
void AddSC_huntmaster_triple_pet();

void Addmod_huntmasterScripts()
{
    AddSC_huntmaster_core();
    AddSC_huntmaster_capstones();
    AddSC_huntmaster_triple_pet();
}
