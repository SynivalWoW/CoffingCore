// modules/mod-guild-village/src/guild_village_crossfaction.cpp
//
// CoffingQuest cross-faction guildhub (Option A, module-scoped):
// make stock service NPCs spawned on the guild village map friendly to BOTH
// factions (faction template 35) so mixed Alliance+Horde guilds can use every
// trainer / profession master / vendor / auctioneer / battlemaster the module
// spawns through village upgrades.
//
// Scope guards:
//  - Only the guild village map (LoomStronghold.Default.Map, default 37).
//  - Only creatures with a non-zero npcflag (service NPCs). Farmable mob packs
//    and the four village bosses have npcflag=0 and stay hostile.
//  - The module's own custom entry band (987400-987454) is skipped entirely:
//    its service NPCs (steward, material vendors, guards) already ship
//    faction 35 in world/base SQL, while its farm mobs / bosses must remain
//    attackable by both factions.
//  - Player-controlled summons (pets/guardians/totems) keep their owner faction.
//  - Config gated: LoomStronghold.CrossFaction.Enable (default 1).
//
// This is a runtime-only change: creature_template rows in acore_world are NOT
// modified, so capital-city copies of the same trainers keep stock factions.

#include "Configuration/Config.h"
#include "Creature.h"
#include "CreatureData.h"
#include "ScriptMgr.h"
#include "gv_common.h"

namespace
{
    constexpr uint32 GV_CUSTOM_ENTRY_FIRST = 987400;
    constexpr uint32 GV_CUSTOM_ENTRY_LAST  = 987454;
    constexpr uint32 FACTION_FRIENDLY_TO_ALL = 35;

    uint32 VillageMapId()
    {
        return sConfigMgr->GetOption<uint32>("LoomStronghold.Default.Map", 37);
    }
}

class GuildVillageCrossFaction : public AllCreatureScript
{
public:
    GuildVillageCrossFaction() : AllCreatureScript("GuildVillageCrossFaction") { }

    void OnCreatureAddWorld(Creature* creature) override
    {
        if (!creature || !GuildVillage::CrossFactionEnabled())
            return;

        if (creature->GetMapId() != VillageMapId())
            return;

        // Player-controlled units keep their owner's faction
        if (creature->IsPet() || creature->IsSummon() || creature->IsTotem())
            return;

        CreatureTemplate const* tmpl = creature->GetCreatureTemplate();
        if (!tmpl)
            return;

        // Module-owned band: service NPCs already faction 35; farm mobs and
        // bosses must stay hostile to both factions
        if (tmpl->Entry >= GV_CUSTOM_ENTRY_FIRST && tmpl->Entry <= GV_CUSTOM_ENTRY_LAST)
            return;

        // Only service NPCs (trainer/vendor/banker/auctioneer/battlemaster/...);
        // npcflag=0 creatures (mobs) stay untouched
        if (!tmpl->npcflag)
            return;

        creature->SetFaction(FACTION_FRIENDLY_TO_ALL);
    }
};

void RegisterGuildVillageCrossFaction()
{
    new GuildVillageCrossFaction();
}
