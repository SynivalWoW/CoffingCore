/*
 * mod-loom-loot — Jack of All Trades (JoAT) scripts
 *
 * JoAT is now the "Jack of All Trades" UTILITY PERK (perk_id 9640028, account-wide) — see JoAT.h.
 * Rank comes from mod-loom's Perks system; this file only delivers the rank-driven effects:
 *   1. Material drop  — a PlayerScript on OnPlayerLootItem grants bonus TRADE_GOODS by rank.
 *   2. Bonus affix    — applied inside LoomLoot_RollAndPersistAffixes (the JoAT::AffixBonusChance
 *                       hook in mod_loom_loot.cpp); not here.
 *   3. Passive gold   — a WorldScript grants gold every 10 minutes by rank.
 *
 * ".joat get" reports the caller's current (perk-derived) JoAT effects. There is no ".joat set":
 * the perk is bought/ranked in the Perks panel. No characters-DB rank table, no Spell.dbc dependency.
 *
 * Registered from AddSC_loom_joat(), which AddSC_mod_loom_loot() calls.
 */

#include "JoAT.h"
#include "ScriptMgr.h"
#include "Chat.h"
#include "Player.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "ObjectAccessor.h"
#include "WorldSession.h"
#include "Random.h"
#include "SharedDefines.h"

using namespace Acore::ChatCommands;

// ── passive gold (10-minute tick) ────────────────────────────────────────────
class JoAT_WorldScript : public WorldScript
{
public:
    JoAT_WorldScript() : WorldScript("JoAT_WorldScript") {}

    void OnUpdate(uint32 diff) override
    {
        _timer += diff;
        if (_timer < TEN_MINUTES_MS)
            return;
        _timer -= TEN_MINUTES_MS;

        for (auto const& pair : ObjectAccessor::GetPlayers())
        {
            Player* player = pair.second;
            if (!player || !player->IsInWorld())
                continue;
            if (uint32 gold = JoAT::GoldPer10Min(player))
                player->ModifyMoney(int32(gold) * 10000);   // gold -> copper
        }
    }

private:
    static constexpr uint32 TEN_MINUTES_MS = 10u * 60u * 1000u;
    uint32 _timer = 0;
};

// ── material fortune ──────────────────────────────────────────────────────────
class JoAT_PlayerScript : public PlayerScript
{
public:
    JoAT_PlayerScript() : PlayerScript("JoAT_PlayerScript") {}

    void OnPlayerLootItem(Player* player, Item* item, uint32 count, ObjectGuid /*lootguid*/) override
    {
        if (!player || !item || !item->IsInWorld())
            return;

        ItemTemplate const* proto = item->GetTemplate();
        if (!proto || proto->Class != ITEM_CLASS_TRADE_GOODS)
            return;

        float const mult = JoAT::MaterialMult(player);
        if (mult <= 1.0f || count == 0)
            return;

        // bonus = count * (mult - 1), with the fractional part rolled as a chance.
        float const bonusF = float(count) * (mult - 1.0f);
        uint32 bonus = uint32(bonusF);
        if (frand(0.0f, 1.0f) < (bonusF - float(bonus)))
            ++bonus;

        if (bonus)
            player->AddItem(item->GetEntry(), bonus);
    }
};

// ── inspect command (.joat get) ──────────────────────────────────────────────
class JoAT_CommandScript : public CommandScript
{
public:
    JoAT_CommandScript() : CommandScript("JoAT_CommandScript") {}

    static bool HandleJoatGet(ChatHandler* handler, char const* /*args*/)
    {
        Player* target = handler->getSelectedPlayer();
        if (!target)
            target = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!target)
        {
            handler->SendSysMessage("No valid target.");
            handler->SetSentErrorMessage(true);
            return false;
        }

        uint8 r = JoAT::RankOf(target);
        if (!r)
        {
            handler->PSendSysMessage("%s has no Jack of All Trades perk rank.", target->GetName().c_str());
            return true;
        }

        JoAT::RankRow const& row = JoAT::TABLE[r - 1];
        handler->PSendSysMessage("%s — Jack of All Trades rank %u: +%u%% materials, +%u%% bonus-affix chance, %u gold / 10 min.",
            target->GetName().c_str(), uint32(r), uint32(row.matPct), uint32(row.affixPct), row.goldPer10Min);
        return true;
    }

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable joatTable =
        {
            { "get", HandleJoatGet, SEC_PLAYER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "joat", joatTable },
        };
        return commandTable;
    }
};

void AddSC_loom_joat()
{
    new JoAT_WorldScript();
    new JoAT_PlayerScript();
    new JoAT_CommandScript();
}
