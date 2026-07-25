// mod-guild-levels — module entry (Addmod_loom_guildScripts naming from CMake).

#include "Log.h"
#include "ScriptMgr.h"

void AddSC_guild_levels_scripts();
void AddSC_guild_levels_commands();

void Addmod_loom_guildScripts()
{
    LOG_INFO("module", "GuildLevels: registering scripts");
    AddSC_guild_levels_scripts();
    AddSC_guild_levels_commands();
}
