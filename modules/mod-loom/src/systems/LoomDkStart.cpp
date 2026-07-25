/*
 * mod-loom — LoomDkStart.cpp   (see LoomDkStart.h)
 *
 * Death Knight level-1 start. Instead of the Blizzard level-55 Acherus intro, a freshly created DK is
 * relocated on FIRST LOGIN by this module (fully gated by Loom.DkStart.Enable — NO persistent DB change):
 *   - teleported to its RACE's normal level-1 newbie zone. The coords are read from a NON-DK class that
 *     race can be (GetRaceNewbieInfo), so this does NOT depend on rewriting the class-6 playercreateinfo
 *     rows — the feature stays cleanly gated (when off, a new DK is the vanilla level-55 Acherus char).
 *   - reset to LEVEL 1 (precedent: LoomPrestige) — a level-1 DK correctly gets 0 talent points,
 *   - given 4 Runecloth Bags equipped into the bag slots (AddItem would drop them loose),
 *   - equipped with the no-XP heirloom-SCALING DK set (95xxx, mod_loom_dk_heirlooms_world.sql:
 *     scales with level like heirlooms but the +XP equip spells are omitted).
 *
 * Runs ONCE per character (flag table character_loom_dkstart, written only AFTER a successful, saved
 * grant — a crash mid-grant leaves no flag so the next login retries rather than stranding a half-
 * converted level-55 DK). Gated by Loom.DkStart.Enable.
 */
#include "LoomDkStart.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "World.h"
#include "WorldSession.h"

namespace
{
    bool   g_enabled  = true;
    uint32 g_bagItem  = 14156;     // Runecloth Bag (14-slot)
    uint32 g_bagCount = 4;

    // the no-XP heirloom DK set authored in mod_loom_dk_heirlooms_world.sql (95xxx band)
    constexpr uint32 DK_SET[] = { 95001, 95002, 95003, 95004, 95005, 95006, 95007, 95008,
                                  95011, 95012, 95013, 95014, 95015, 95016, 95020 };
    constexpr uint32 HEARTHSTONE          = 6948;
    constexpr uint32 SPELL_BLOOD_PRESENCE = 48266;   // cast at creation via playercreateinfo_cast_spell
    constexpr uint32 SPELL_DEATH_GATE     = 50977;   // GetStartPosition() flings holders to Ebon Hold

    // The race's NORMAL level-1 newbie-zone start, read from any NON-DK class that race can be (all
    // non-DK classes of a race share the newbie start; Blood Elf has no Warrior, so we try several).
    // This keeps the relocation self-sufficient — no class-6 playercreateinfo rewrite needed.
    PlayerInfo const* GetRaceNewbieInfo(uint8 race)
    {
        static const uint8 refClasses[] = { CLASS_WARRIOR, CLASS_PALADIN, CLASS_HUNTER, CLASS_ROGUE,
                                             CLASS_PRIEST, CLASS_SHAMAN, CLASS_MAGE, CLASS_WARLOCK, CLASS_DRUID };
        for (uint8 c : refClasses)
            if (PlayerInfo const* pi = sObjectMgr->GetPlayerInfo(race, c))
                return pi;
        return nullptr;
    }

    void GiveDkStart(Player* player)
    {
        // 1) Defensive Acherus cleanup.
        player->RemoveAurasDueToSpell(SPELL_BLOOD_PRESENCE);
        if (player->HasSpell(SPELL_DEATH_GATE))
            player->removeSpell(SPELL_DEATH_GATE, SPEC_MASK_ALL, false);
        player->SetPhaseMask(1, true);

        // 2) Strip whatever the DK was created wearing (the Acherus CharStartOutfit blues + runeblade).
        for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
            if (player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot))
                player->DestroyItem(INVENTORY_SLOT_BAG_0, slot, true);

        // 3) Reset to a real level-1 character (precedent: LoomPrestige.cpp).
        player->SetLevel(1);
        player->SetUInt32Value(PLAYER_XP, 0);
        player->InitStatsForLevel(true);
        player->UpdateAllStats();
        player->SetFullHealth();

        // 4) Equip the Runecloth Bags into EMPTY bag slots (skip occupied -> safe if the grant ever
        //    re-runs; AddItem would drop them loose so we only equip-into-empty).
        for (uint32 i = 0; i < g_bagCount && i < 4; ++i)
        {
            uint8 bagSlot = uint8(INVENTORY_SLOT_BAG_START + i);
            if (player->GetItemByPos(INVENTORY_SLOT_BAG_0, bagSlot))
                continue;                                   // slot already holds a bag
            uint16 dest;
            if (player->CanEquipNewItem(bagSlot, dest, g_bagItem, false) == EQUIP_ERR_OK)
                player->EquipNewItem(dest, g_bagItem, true);
        }

        // 5) Equip the no-XP heirloom DK set (NULL_SLOT -> core FindEquipSlot picks the slot; the
        //    2 rings / 2 trinkets auto-resolve). Skip any piece already worn (re-run safe).
        for (uint32 entry : DK_SET)
        {
            if (player->HasItemCount(entry, 1, true))
                continue;
            uint16 dest;
            if (player->CanEquipNewItem(NULL_SLOT, dest, entry, false) == EQUIP_ERR_OK)
                player->EquipNewItem(dest, entry, true);
            else
                player->AddItem(entry, 1);                  // fallback to bag
        }

        // 6) Hearthstone last (loose in the backpack).
        if (!player->HasItemCount(HEARTHSTONE, 1))
            player->AddItem(HEARTHSTONE, 1);

        // 7) Homebind + teleport to the race's level-1 newbie zone (from a non-DK class; flat
        //    PlayerInfo fields verified vs Player.h:321).
        if (PlayerInfo const* info = GetRaceNewbieInfo(player->getRace()))
        {
            player->TeleportTo(info->mapId, info->positionX, info->positionY, info->positionZ, info->orientation);
            player->SetHomebind(WorldLocation(info->mapId, info->positionX, info->positionY, info->positionZ, info->orientation), info->areaId);
        }

        player->SaveToDB(false, false);
        LOG_INFO("module", "mod-loom: DK-start granted to {} (guid {}).",
                 player->GetName(), player->GetGUID().GetCounter());
    }
}

class LoomDkStartPlayerScript : public PlayerScript
{
public:
    LoomDkStartPlayerScript() : PlayerScript("LoomDkStartPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        if (player->getClass() != CLASS_DEATH_KNIGHT)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        if (CharacterDatabase.Query("SELECT 1 FROM character_loom_dkstart WHERE guid = {}", guid))
            return;   // already processed this character

        GiveDkStart(player);   // does the grant + an explicit SaveToDB

        // Flag the character as done ONLY after the grant has been saved, committed SYNCHRONOUSLY:
        // a crash between the grant's SaveToDB and this write leaves no flag, so the next login simply
        // re-grants (idempotent: empty-slot bag guard + already-worn gear guard) instead of stranding
        // a half-converted level-55 DK behind a flag that blocks retry.
        CharacterDatabase.DirectExecute("INSERT IGNORE INTO character_loom_dkstart (guid) VALUES ({})", guid);
    }
};

class LoomDkStartWorldScript : public WorldScript
{
public:
    LoomDkStartWorldScript() : WorldScript("LoomDkStartWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled  = sConfigMgr->GetOption<bool>("Loom.DkStart.Enable", true) &&
                     sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_bagItem  = sConfigMgr->GetOption<uint32>("Loom.DkStart.BagItem", 14156);
        g_bagCount = sConfigMgr->GetOption<uint32>("Loom.DkStart.BagCount", 4);
        if (g_bagCount > 4)
        {
            LOG_WARN("module", "mod-loom: Loom.DkStart.BagCount {} > 4 (only 4 bag slots exist) -- capping at 4.", g_bagCount);
            g_bagCount = 4;
        }
        LOG_INFO("module", "mod-loom: dk-start {} (bag {} x{}).",
                 g_enabled ? "ENABLED" : "DISABLED", g_bagItem, g_bagCount);
        if (!g_enabled)
            return;
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_dkstart` ("
            "`guid` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }
};

void AddSC_loom_dkstart()
{
    new LoomDkStartPlayerScript();
    new LoomDkStartWorldScript();
}
