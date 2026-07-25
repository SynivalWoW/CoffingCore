/*
 * mod-loom-loot — CoffingQuest Crafting Suite (WS5)
 *   See LoomCraft.h for architecture + ID namespacing.
 *
 * Verified core APIs (file:line at authoring time):
 *   - Spell::EffectDisEnchant      SpellEffects.cpp ~4434  (DisenchantID gate, LOOT_DISENCHANTING)
 *   - Spell::EffectProspecting     SpellEffects.cpp ~5477  (ITEM_FLAG_IS_PROSPECTABLE, count>=5, JC)
 *   - Spell::EffectMilling         SpellEffects.cpp ~5502  (ITEM_FLAG_IS_MILLABLE, count>=5, Inscription)
 *   - Player::UpdateGatherSkill    PlayerUpdates.cpp ~760  (skill-up for gather lines)
 *   - Player::UpdateSkillPro       Player.h:1945           (raw skill-up roll)
 *   - Player::UpdateCraftSkill     PlayerUpdates.cpp ~822  (skill-up by craft spell id)
 *   - Player::SetSkill             Player.h:2096
 *   - Player::GetSkillValue        Player.h:2099  / GetPureMaxSkillValue 2098
 *   - Player::AddItem              Player.h:1421  / Player.cpp:15699
 *   - Loot::FillLoot               LootMgr.h:377
 *   - LootStore::HaveLootFor       LootMgr.h:224
 *   - LootItem{itemid,count}       LootMgr.h:153
 *   - LootTemplates_Disenchant/Milling/Prospecting  LootMgr.h:418-423
 *   - ItemTemplate::HasFlag        ItemTemplate.h:825
 *   - RequiredDisenchantSkill/DisenchantID/RequiredSkillRank  ItemTemplate.h:684/690/638
 *   - ServerScript::CanPacketReceive ServerScript.h:74
 *   - OnPlayerBeforeSendChatMessage  PlayerScript.h:310 (fires for all chat, ChatHandler.cpp:350)
 *   - PlayerScript::OnPlayerCreateItem PlayerScript.h:429
 *   - SpellInfo::Reagent/ReagentCount  SpellInfo.h:397/398  (MAX_SPELL_REAGENTS)
 *   - CMSG_MESSAGECHAT opcode 0x095   Opcodes.h:179
 *   - addon whisper wire: type,lang,to,msg  ChatHandler.cpp:61-65,257-258
 */

#include "LoomCraft.h"
#include "mod_loom_loot.h"

#include "ScriptMgr.h"
#include "Chat.h"
#include "Player.h"
#include "Item.h"
#include "Bag.h"
#include "ItemTemplate.h"
#include "LootMgr.h"
#include "SpellMgr.h"
#include "SpellInfo.h"
#include "ScriptedGossip.h"
#include "Creature.h"
#include "WorldPacket.h"
#include "Opcodes.h"
#include "World.h"
#include "DBCStores.h"
#include "SharedDefines.h"
#include "Random.h"
#include <fmt/format.h>
#include <vector>
#include <string>
#include <cstring>

// ===========================================================================
// Small local helpers
// ===========================================================================

namespace
{
    // Local re-implementation of the core's translation-unit-local
    // SkillGainChance (PlayerUpdates.cpp:748, an inline not exported by any
    // header). Same band logic: grey/green/yellow/orange thresholds read from
    // the world config, scaled x10 to match UpdateSkillPro's chance domain.
    int32 LoomSkillGainChance(uint32 skillValue, uint32 grayLevel, uint32 greenLevel, uint32 yellowLevel)
    {
        if (skillValue >= grayLevel)
            return sWorld->getIntConfig(CONFIG_SKILL_CHANCE_GREY)   * 10;
        if (skillValue >= greenLevel)
            return sWorld->getIntConfig(CONFIG_SKILL_CHANCE_GREEN)  * 10;
        if (skillValue >= yellowLevel)
            return sWorld->getIntConfig(CONFIG_SKILL_CHANCE_YELLOW) * 10;
        return sWorld->getIntConfig(CONFIG_SKILL_CHANCE_ORANGE) * 10;
    }

    // Roll a loot template fully and hand every rolled item straight into the
    // player's bags via Player::AddItem. Returns total stacks granted. Used by
    // the disenchant / mill / prospect *-all handlers (which give mats directly
    // rather than via the loot window, because there is no client cast in
    // progress to drive SendLoot).
    uint32 RollTemplateIntoBags(Player* player, uint32 lootId, LootStore const& store, uint32 multiplier)
    {
        if (!player || lootId == 0)
            return 0;
        if (!store.HaveLootFor(lootId))
            return 0;

        uint32 granted = 0;
        for (uint32 pass = 0; pass < std::max<uint32>(1u, multiplier); ++pass)
        {
            Loot loot;
            // personal = true so quest/FFA partitioning is created for this player.
            loot.FillLoot(lootId, store, player, true, true);

            for (LootItem const& li : loot.items)
            {
                if (li.itemid == 0 || li.count == 0)
                    continue;
                if (player->AddItem(li.itemid, li.count))
                    ++granted;
            }
            // gold component (disenchant templates may carry none; harmless)
            if (loot.gold > 0)
                player->ModifyMoney(static_cast<int32>(loot.gold));
        }
        return granted;
    }

    // Try to up-skill a profession line by one proc-style roll. Mirrors the
    // core's UpdateGatherSkill path for the gather-style professions
    // (JC/Inscription/Enchanting) but is driven manually because we are not in
    // a spell cast. Returns true if a skill point was gained.
    bool TryGatherSkillUp(Player* player, uint32 skillLine, uint32 reqRank)
    {
        uint16 cur = player->GetSkillValue(skillLine);
        if (cur == 0)
            return false;
        // UpdateGatherSkill expects (skillId, currentValue, redLevel, mult).
        // redLevel == the item's required rank; the core derives the grey/green
        // bands from it (+25/+50/+100).
        return player->UpdateGatherSkill(skillLine, cur, reqRank, 1);
    }
}

// ===========================================================================
// Disenchant-all
// ===========================================================================
//
// Scan every bag slot. For each Uncommon+ item that has a DisenchantID:
//   - roll disenchant_loot_template, give the mats.
//   - SKILL RULE:
//       * Player has Enchanting (333) AND item's RequiredDisenchantSkill is
//         within up-skill range  -> +1 Enchanting (proc roll via UpdateSkillPro)
//       * Player's Enchanting already EXCEEDS the requirement
//         -> 2x mats + 20% of the item's SellPrice as gold (no skill-up)
//   - the source item is consumed (1 count) after a successful disenchant.
//
static void LoomCraft_DisenchantAll(Player* player)
{
    if (!player)
        return;

    bool   hasEnchanting = player->HasSkill(LoomCraft::SKILL_ENCHANTING);
    uint16 enchSkill     = hasEnchanting ? player->GetSkillValue(LoomCraft::SKILL_ENCHANTING) : 0;

    uint32 processed   = 0;
    uint32 matStacks   = 0;
    uint32 bonusGold   = 0;
    uint32 skillUps    = 0;

    // Collect candidates first (by item GUID — identity-stable across the bag
    // mutations that AddItem causes when handing out mats) so we never mutate
    // the bag while iterating it.
    struct Cand { ObjectGuid guid; uint32 disenchantId; uint32 reqSkill; uint32 sellPrice; };
    std::vector<Cand> cands;

    auto consider = [&](Item* item)
    {
        if (!item)
            return;
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return;
        if (proto->Quality < ITEM_QUALITY_UNCOMMON)
            return;
        if (proto->DisenchantID == 0)
            return;
        // Don't disenchant equipped/soulbound-by-equip gear the player is
        // wearing — we only walk bag slots, so equipped is already excluded.
        Cand c;
        c.guid       = item->GetGUID();
        c.disenchantId = proto->DisenchantID;
        c.reqSkill   = proto->RequiredDisenchantSkill; // 0xFFFFFFFF when N/A
        c.sellPrice  = proto->SellPrice;
        cands.push_back(c);
    };

    // Main backpack (bag 0, slots 23..38)
    for (uint8 slot = INVENTORY_SLOT_ITEM_START; slot < INVENTORY_SLOT_ITEM_END; ++slot)
        consider(player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot));

    // Equipped bags
    for (uint8 bag = INVENTORY_SLOT_BAG_START; bag < INVENTORY_SLOT_BAG_END; ++bag)
        if (Bag* pBag = player->GetBagByPos(bag))
            for (uint32 i = 0; i < pBag->GetBagSize(); ++i)
                consider(player->GetItemByPos(bag, i));

    for (Cand const& c : cands)
    {
        // RequiredDisenchantSkill of 0xFFFFFFFF means "not disenchantable here";
        // skip defensively (shouldn't happen because DisenchantID was set).
        uint32 reqSkill = (c.reqSkill == 0xFFFFFFFF) ? 0 : c.reqSkill;

        bool exceeds = hasEnchanting && enchSkill > reqSkill && reqSkill > 0;
        bool canSkillUp = hasEnchanting && !exceeds &&
                          (reqSkill == 0 || enchSkill <= reqSkill + 100);

        uint32 multiplier = exceeds ? 2u : 1u;

        // Re-fetch by GUID (identity-stable); the item must still exist.
        Item* src = player->GetItemByGuid(c.guid);
        if (!src)
            continue;

        uint32 got = RollTemplateIntoBags(player, c.disenchantId, LootTemplates_Disenchant, multiplier);
        if (got == 0)
            continue; // template empty / bags full — leave the item intact

        matStacks += got;
        ++processed;

        // Consume one of the source item (re-fetch in case mats filled slots).
        if (Item* live = player->GetItemByGuid(c.guid))
        {
            uint32 one = 1;
            player->DestroyItemCount(live, one, true);
        }

        if (exceeds)
        {
            // bonus gold = 20% of sell value
            uint32 g = static_cast<uint32>(c.sellPrice * 0.20f);
            if (g > 0)
            {
                player->ModifyMoney(static_cast<int32>(g));
                bonusGold += g;
            }
        }
        else if (canSkillUp)
        {
            // +1 Enchanting via proc-style roll, mirroring the craft path.
            // Use a generous chance so bulk disenchanting reliably advances the
            // skill the way single disenchants do (the core would roll per cast).
            uint16 maxSkill = player->GetPureMaxSkillValue(LoomCraft::SKILL_ENCHANTING);
            if (enchSkill < maxSkill)
            {
                uint32 gain = sWorld->getIntConfig(CONFIG_SKILL_GAIN_CRAFTING);
                int32 chance = LoomSkillGainChance(enchSkill,
                                                   reqSkill + 100,
                                                   reqSkill + 50,
                                                   reqSkill + 25);
                if (chance <= 0)
                    chance = 1;
                if (player->UpdateSkillPro(LoomCraft::SKILL_ENCHANTING, chance, gain))
                {
                    ++skillUps;
                    enchSkill = player->GetSkillValue(LoomCraft::SKILL_ENCHANTING);
                }
            }
        }
    }

    ChatHandler ch(player->GetSession());
    if (processed == 0)
    {
        ch.PSendSysMessage("|cffFFD700[Professions]|r No disenchantable (Uncommon+) items found in your bags.");
        return;
    }
    ch.PSendSysMessage("|cffFFD700[Disenchant All]|r Disenchanted |cff1eff00{}|r item(s), gained |cff00FF00{}|r material stack(s){}{}.",
        processed, matStacks,
        skillUps ? fmt::format(", |cff69CCF0+{} Enchanting|r", skillUps) : std::string(""),
        bonusGold ? fmt::format(", |cffffd700{}|r bonus", LoomLoot_FormatGold(bonusGold)) : std::string(""));
}

// ===========================================================================
// Mill-all / Prospect-all (shared body)
// ===========================================================================
//
// Both walk bags for stacks of >= 5 of a flagged trade good, roll the matching
// loot template, and apply the same skill-up-or-bonus rule via the gather
// skill (Inscription 773 / Jewelcrafting 755). Required rank comes from
// proto->RequiredSkillRank (the same field EffectMilling/Prospecting read).
//
static void LoomCraft_MillOrProspectAll(Player* player, bool milling)
{
    if (!player)
        return;

    uint32   skillLine = milling ? LoomCraft::SKILL_INSCRIPTION : LoomCraft::SKILL_JEWELCRAFTING;
    uint32   flag      = milling ? ITEM_FLAG_IS_MILLABLE : ITEM_FLAG_IS_PROSPECTABLE;
    LootStore const& store = milling ? LootTemplates_Milling : LootTemplates_Prospecting;
    const char* label  = milling ? "Mill All" : "Prospect All";
    const char* skName = milling ? "Inscription" : "Jewelcrafting";

    bool   hasSkill = player->HasSkill(skillLine);
    uint16 curSkill = hasSkill ? player->GetSkillValue(skillLine) : 0;

    struct Cand { ObjectGuid guid; uint32 entry; uint32 reqRank; uint32 sellPrice; };
    std::vector<Cand> cands;

    auto consider = [&](Item* item)
    {
        if (!item)
            return;
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return;
        if (!proto->HasFlag(static_cast<ItemFlags>(flag)))
            return;
        if (item->GetCount() < 5)
            return;
        Cand c;
        c.guid      = item->GetGUID();
        c.entry     = proto->ItemId;
        c.reqRank   = proto->RequiredSkillRank;
        c.sellPrice = proto->SellPrice;
        cands.push_back(c);
    };

    for (uint8 slot = INVENTORY_SLOT_ITEM_START; slot < INVENTORY_SLOT_ITEM_END; ++slot)
        consider(player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot));
    for (uint8 bag = INVENTORY_SLOT_BAG_START; bag < INVENTORY_SLOT_BAG_END; ++bag)
        if (Bag* pBag = player->GetBagByPos(bag))
            for (uint32 i = 0; i < pBag->GetBagSize(); ++i)
                consider(player->GetItemByPos(bag, i));

    uint32 processed = 0, matStacks = 0, skillUps = 0, bonusGold = 0;

    for (Cand const& c : cands)
    {
        // Re-fetch by GUID (identity-stable across AddItem bag mutations).
        Item* src = player->GetItemByGuid(c.guid);
        if (!src || src->GetCount() < 5)
            continue;

        // How many batches of 5 we can process from this stack.
        uint32 batches = src->GetCount() / 5;

        bool exceeds = hasSkill && curSkill > c.reqRank && c.reqRank > 0;

        for (uint32 b = 0; b < batches; ++b)
        {
            uint32 multiplier = exceeds ? 2u : 1u;
            uint32 got = RollTemplateIntoBags(player, c.entry, store, multiplier);
            if (got == 0)
                break; // template empty / bags full

            matStacks += got;
            ++processed;

            // consume 5 of the source
            if (Item* live = player->GetItemByGuid(c.guid))
            {
                uint32 five = 5;
                player->DestroyItemCount(live, five, true);
            }

            if (exceeds)
            {
                uint32 g = static_cast<uint32>((c.sellPrice * 5) * 0.20f);
                if (g > 0)
                {
                    player->ModifyMoney(static_cast<int32>(g));
                    bonusGold += g;
                }
            }
            else if (hasSkill)
            {
                uint16 maxSkill = player->GetPureMaxSkillValue(skillLine);
                if (curSkill < maxSkill && (c.reqRank == 0 || curSkill <= c.reqRank + 100))
                {
                    if (TryGatherSkillUp(player, skillLine, c.reqRank))
                    {
                        ++skillUps;
                        curSkill = player->GetSkillValue(skillLine);
                        exceeds = hasSkill && curSkill > c.reqRank && c.reqRank > 0;
                    }
                }
            }
        }
    }

    ChatHandler ch(player->GetSession());
    if (processed == 0)
    {
        ch.PSendSysMessage("|cffFFD700[Professions]|r No {}able stacks (>= 5) found in your bags.",
            milling ? "mill" : "prospect");
        return;
    }
    ch.PSendSysMessage("|cffFFD700[{}]|r Processed |cff1eff00{}|r batch(es), gained |cff00FF00{}|r material stack(s){}{}.",
        label, processed, matStacks,
        skillUps ? fmt::format(", |cff69CCF0+{} {}|r", skillUps, skName) : std::string(""),
        bonusGold ? fmt::format(", |cffffd700{}|r bonus", LoomLoot_FormatGold(bonusGold)) : std::string(""));
}

// ===========================================================================
// Public dispatch (called from the packet intercept + gossip)
// ===========================================================================

static void LoomCraft_Dispatch(Player* player, std::string const& cmd)
{
    if (!player)
        return;
    if (cmd == LoomCraft::CMD_DISENCHANT_ALL)
        LoomCraft_DisenchantAll(player);
    else if (cmd == LoomCraft::CMD_MILL_ALL)
        LoomCraft_MillOrProspectAll(player, true);
    else if (cmd == LoomCraft::CMD_PROSPECT_ALL)
        LoomCraft_MillOrProspectAll(player, false);
    else if (cmd == LoomCraft::CMD_PING)
        ChatHandler(player->GetSession()).PSendSysMessage("|cffFFD700[Professions]|r CoffingQuest crafting suite online.");
}

// ===========================================================================
// ServerScript — addon-message transport
//
// The client addon sends a self-whisper with LANG_ADDON; the 3.3.5 chat API
// packs the registered prefix and the payload into the message body as
// "<prefix>\t<payload>". We intercept CMSG_MESSAGECHAT in CanPacketReceive,
// read (type, lang) and — only for an addon-language WHISPER — read (to, msg)
// from a COPY of the packet (non-destructive), match our prefix, dispatch, and
// swallow the packet by returning false so it never broadcasts.
//
// We additionally watch OnPlayerBeforeSendChatMessage (which the core fires for
// every chat line at ChatHandler.cpp:350, including addon language) as a belt-
// and-braces fallback in case CanPacketReceive is short-circuited by another
// ServerScript: there we detect the same prefix and blank the message so the
// command never reaches public chat.
// ===========================================================================

class LoomCraftServerScript : public ServerScript
{
public:
    LoomCraftServerScript() : ServerScript("LoomCraftServerScript") {}

    bool CanPacketReceive(WorldSession* session, WorldPacket const& packet) override
    {
        if (!session)
            return true;
        if (packet.GetOpcode() != CMSG_MESSAGECHAT)
            return true;

        // Work on a copy so we never disturb the real read cursor.
        WorldPacket copy(packet);
        copy.rpos(0);

        if (copy.size() < 8)
            return true;

        uint32 type = 0, lang = 0;
        copy >> type;
        copy >> lang;

        if (lang != LANG_ADDON)
            return true;
        if (type != CHAT_MSG_WHISPER)
            return true;

        std::string to, msg;
        // For a WHISPER the body is: to (CString), msg (CString). For addon
        // language msg is read without UTF-8 validation.
        try
        {
            copy >> to;                       // ByteBuffer operator>> reads a CString
            msg = copy.ReadCString(false);
        }
        catch (...)
        {
            return true; // malformed — let the core handle/reject it
        }

        // Expect "<prefix>\t<command>".
        std::string const prefix = std::string(LoomCraft::ADDON_PREFIX) + "\t";
        if (msg.compare(0, prefix.size(), prefix) != 0)
            return true;

        std::string cmd = msg.substr(prefix.size());
        // Trim trailing whitespace/newlines the client may append.
        while (!cmd.empty() && (cmd.back() == '\n' || cmd.back() == '\r' || cmd.back() == ' '))
            cmd.pop_back();

        if (Player* player = session->GetPlayer())
            LoomCraft_Dispatch(player, cmd);

        // Swallow — this was a control message, not real chat.
        return false;
    }
};

// ===========================================================================
// PlayerScript — craft-doubler + safety chat blank
// ===========================================================================

class LoomCraftPlayerScript : public PlayerScript
{
public:
    LoomCraftPlayerScript() : PlayerScript("LoomCraftPlayerScript") {}

    // Belt-and-braces: if an addon control whisper still reaches the chat
    // pipeline, blank it so it cannot appear in public chat.
    void OnPlayerBeforeSendChatMessage(Player* /*player*/, uint32& /*type*/, uint32& lang, std::string& msg) override
    {
        if (lang != LANG_ADDON)
            return;
        std::string const prefix = std::string(LoomCraft::ADDON_PREFIX) + "\t";
        if (msg.compare(0, prefix.size(), prefix) == 0)
            msg.clear();
    }

    // Craft-doubler tome: when the marker passive is present, double the crafted
    // output (one extra AddItem of the same entry+count) and, 25% of the time,
    // refund all reagents read from the recipe SpellInfo.
    //
    // NOTE: OnPlayerCreateItem fires once per crafted result item. We have the
    // produced Item* and count, but not the source spell id directly — so we
    // recover the recipe by matching the produced entry against the player's
    // known CREATE_ITEM spells. This is robust for normal professions where a
    // recipe maps 1:1 to its product.
    void OnPlayerCreateItem(Player* player, Item* item, uint32 count) override
    {
        if (!g_LoomConfig.Enable || !player || !item)
            return;

        // Crafting auto-affix: scale affixes by the crafter's profession skill.
        // Runs BEFORE the craft-doubler early-return below so it applies to every
        // craft, not only crafts made while the doubler passive is known.
        TryCraftAutoAffix(player, item);

        if (!player->HasSpell(LoomCraft::SPELL_CRAFT_DOUBLER))
            return;

        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return;

        uint32 producedEntry = proto->ItemId;

        // Double the output.
        if (count == 0)
            count = 1;
        player->AddItem(producedEntry, count);

        // 25% reagent refund.
        if (urand(1u, 100u) > LoomCraft::CRAFT_REAGENT_REFUND_CHANCE)
            return;

        SpellInfo const* recipe = FindRecipeForProduct(player, producedEntry);
        if (!recipe)
            return;

        bool refundedAny = false;
        for (uint8 i = 0; i < MAX_SPELL_REAGENTS; ++i)
        {
            int32 reagent = recipe->Reagent[i];
            uint32 rCount  = recipe->ReagentCount[i];
            if (reagent <= 0 || rCount == 0)
                continue;
            if (player->AddItem(static_cast<uint32>(reagent), rCount))
                refundedAny = true;
        }

        if (refundedAny)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffFFD700[Artisan's Multiplication]|r Your craft yielded double, and the reagents were refunded!");
        else
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffFFD700[Artisan's Multiplication]|r Your craft yielded double output!");
    }

private:
    // Find a CREATE_ITEM recipe the player knows whose effect produces
    // `producedEntry`. Returns the SpellInfo for reagent lookup.
    static SpellInfo const* FindRecipeForProduct(Player* player, uint32 producedEntry)
    {
        for (auto const& spellPair : player->GetSpellMap())
        {
            if (!spellPair.second || !spellPair.second->Active)
                continue;
            SpellInfo const* info = sSpellMgr->GetSpellInfo(spellPair.first);
            if (!info)
                continue;
            for (uint8 e = 0; e < MAX_SPELL_EFFECTS; ++e)
            {
                if (info->Effects[e].Effect == SPELL_EFFECT_CREATE_ITEM &&
                    info->Effects[e].ItemType == producedEntry)
                    return info;
            }
        }
        return nullptr;
    }

    // True for the gear-crafting profession SkillLines we auto-affix from.
    // (Gathering/secondary lines like Mining/Cooking are excluded; Alchemy and
    // Enchanting produce no Armor/Container items so they never reach the gate
    // below, but listing only the gear lines keeps intent explicit.)
    static bool IsGearCraftingSkill(uint32 skillLine)
    {
        switch (skillLine)
        {
            case LoomCraft::SKILL_LEATHERWORKING: // 165 — leather/mail armor, some bags
            case LoomCraft::SKILL_TAILORING:      // 197 — cloth armor + bags
            case LoomCraft::SKILL_BLACKSMITHING:  // 164 — mail/plate armor
            case LoomCraft::SKILL_ENGINEERING:    // 202 — some armor + toolbox bags
            case LoomCraft::SKILL_JEWELCRAFTING:  // 755 — rings/necks (ITEM_CLASS_ARMOR)
            case LoomCraft::SKILL_INSCRIPTION:    // 773 — off-hands (ITEM_CLASS_ARMOR)
                return true;
            default:
                return false;
        }
    }

    // Resolve the profession SkillLine that produced `producedEntry` for this
    // crafter. The OnPlayerCreateItem hook does NOT carry the craft spell id, so
    // we recover the recipe (FindRecipeForProduct) and map it to its SkillLine via
    // SpellMgr's SkillLineAbility map. Returns 0 if not a known gear-crafting
    // recipe.
    static uint32 ResolveCraftSkillLine(Player* player, uint32 producedEntry)
    {
        SpellInfo const* recipe = FindRecipeForProduct(player, producedEntry);
        if (!recipe)
            return 0;

        SkillLineAbilityMapBounds bounds = sSpellMgr->GetSkillLineAbilityMapBounds(recipe->Id);
        for (auto it = bounds.first; it != bounds.second; ++it)
        {
            uint32 skillLine = it->second->SkillLine;
            if (IsGearCraftingSkill(skillLine))
                return skillLine;
        }
        return 0;
    }

    // CRAFTING AUTO-AFFIX
    //   When a player crafts profession armor/bags, auto-apply N affixes scaled
    //   by the crafter's CURRENT skill in that profession's SkillLine:
    //       N = min(5, floor(skill / 75))   (0 / 1 / 2 / 3 / 4 / 5 across 75-step
    //       bands; skill 1-74 -> 0, 375-450 -> 5).
    //   Only Armor(4) / Container(1, bags) items qualify. Uses the reusable
    //   LoomLoot_AddOneAffix primitive (random affix, cap-aware, persists +
    //   projects). Because the affix cap is governed by the ITEM's rarity tier
    //   (g_LoomConfig.TierAffixCount), a freshly crafted Normal-tier item caps at
    //   0 affixes — so we first STAMP the item to the lowest tier whose cap admits
    //   N (LoomLoot_StampTier must precede the adds so the rebuild sees the new
    //   tier). The per-tier cap remains authoritative: with default caps (max 3)
    //   N is effectively clamped to 3 unless an admin raises AffixCount.* .
    static void TryCraftAutoAffix(Player* player, Item* item)
    {
        if (!g_LoomConfig.AffixesEnable || !g_LoomConfig.CraftAutoApply)
            return;

        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return;

        // Gate by item class: only wearable armor and bags get affixed.
        if (proto->Class != ITEM_CLASS_ARMOR && proto->Class != ITEM_CLASS_CONTAINER)
            return;

        // Identify the craft's profession SkillLine (must be a gear-crafting line).
        uint32 skillLine = ResolveCraftSkillLine(player, proto->ItemId);
        if (skillLine == 0)
            return;

        // Read the crafter's CURRENT value in that line (incl. perm/temp bonus).
        uint16 skill = player->GetSkillValue(skillLine);

        // N = min(5, floor(skill / 75)).
        uint32 want = static_cast<uint32>(skill) / 75u;
        if (want > 5u)
            want = 5u;
        if (want == 0)
            return;

        // The affix cap is the ITEM's rarity-tier cap. A crafted item is Normal
        // (cap 0), so stamp it up to the lowest tier whose cap >= want; if none
        // reaches `want` (default caps top out at 3), stamp the highest tier and
        // let its cap clamp the count.
        LootTier stampTier = LOOM_TIER_SYLESTRIAL;
        for (uint8 t = LOOM_TIER_TITANFORGED; t < LOOM_TIER_MAX; ++t)
        {
            if (LoomLoot_GetTierAffixCap(static_cast<LootTier>(t)) >= want)
            {
                stampTier = static_cast<LootTier>(t);
                break;
            }
        }

        // Only raise the tier — never downgrade an item that somehow already
        // carries a higher tier (defensive; crafted items start at Normal).
        LootTier curTier = LoomLoot_GetItemTier(item);
        if (stampTier > curTier)
            LoomLoot_StampTier(item, player, stampTier);

        // Append up to `want` random affixes via the reusable primitive. Each add
        // is cap-aware (stops at the item-tier cap), dedupes stat types, persists
        // a loom_loot_item_affix_slots row, and rebuilds the item's PROP-slot
        // stat-enchant projection — so the affixes are saved with the item and
        // go live the moment it is equipped (no manual re-save/re-send needed).
        // Roll every affix at the stamped tier (the same tier that governs the
        // cap), mirroring the drop-roll path which uses one consistent tier for
        // all of an item's affixes — so affix magnitude scales with the tier the
        // skill earned. If an add fails because that exact tier's affix pool has
        // no distinct candidate left (sparse DB band), fall back to lower tiers
        // down to Heroic before giving up, so N affixes still land when the cap
        // allows them.
        uint32 applied = 0;
        for (uint32 n = 0; n < want; ++n)
        {
            std::string affixName;
            bool added = false;
            for (int t = static_cast<int>(stampTier); t >= LOOM_TIER_TITANFORGED && !added; --t)
                added = LoomLoot_AddOneAffix(player, item, static_cast<LootTier>(t), affixName);
            if (added)
                ++applied;
            else
                break;   // hit the item-tier cap or ran out of distinct stats
        }

        if (applied > 0)
            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffFFD700[Loom Crafting]|r Your artisan skill wove |cffffd700%u|r affix%s into the crafted %s.",
                applied, applied == 1 ? "" : "es", proto->Name1.c_str());
    }
};

// ===========================================================================
// Gossip NPC fallback (creature_template ScriptName = "npc_loom_professions")
// ===========================================================================

class npc_loom_professions : public CreatureScript
{
public:
    npc_loom_professions() : CreatureScript("npc_loom_professions") {}

    bool OnGossipHello(Player* player, Creature* creature) override
    {
        ClearGossipMenuFor(player);
        AddGossipItemFor(player, GOSSIP_ICON_INTERACT_1, "Disenchant all (Uncommon+) items in my bags", GOSSIP_SENDER_MAIN, 1001);
        AddGossipItemFor(player, GOSSIP_ICON_INTERACT_1, "Mill all (Inscription)", GOSSIP_SENDER_MAIN, 1002);
        AddGossipItemFor(player, GOSSIP_ICON_INTERACT_1, "Prospect all (Jewelcrafting)", GOSSIP_SENDER_MAIN, 1003);
        AddGossipItemFor(player, GOSSIP_ICON_CHAT, "Nevermind...", GOSSIP_SENDER_MAIN, 1000);
        SendGossipMenuFor(player, DEFAULT_GOSSIP_MESSAGE, creature->GetGUID());
        return true;
    }

    bool OnGossipSelect(Player* player, Creature* /*creature*/, uint32 /*sender*/, uint32 action) override
    {
        CloseGossipMenuFor(player);
        switch (action)
        {
            case 1001: LoomCraft_DisenchantAll(player); break;
            case 1002: LoomCraft_MillOrProspectAll(player, true); break;
            case 1003: LoomCraft_MillOrProspectAll(player, false); break;
            default: break;
        }
        return true;
    }
};

// ===========================================================================
// Registration
// ===========================================================================

void AddSC_loom_craft()
{
    new LoomCraftServerScript();
    new LoomCraftPlayerScript();
    new npc_loom_professions();
}
