#include "LoomParagonGraph.h"
#include "LoomParagonLink.h"
#include "LoomSecondaryProgress.h"

#include "AscensionCoATalentData.h"
#include "AscensionSpecialization.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "LoomComm.h"
#include "LoomDualClass.h"
#include "LoomProgression.h"
#include "LoomSecondaryTalents.h"
#include "Map.h"
#include "Player.h"
#include "PlayerScript.h"
#include "QueryResult.h"
#include "SharedDefines.h"
#include "SpellInfo.h"
#include "UnitScript.h"
#include "World.h"
#include "WorldScript.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <limits>
#include <mutex>
#include <shared_mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
using namespace Loom::Paragon;
constexpr uint32 SnapshotOpcode = 2960;
constexpr uint32 BuyOpcode = 2961;
constexpr uint32 ResultOpcode = 2962;
constexpr std::size_t EffectCount = static_cast<std::size_t>(Effect::Count);
static_assert(Themes.size() == MAX_CLASSES && CLASS_DRUID == 11);

struct Loaded
{
    Ranks primary;
    Ranks secondary;
    uint8 secondaryClass = 0;
};

struct CachedProgress
{
    std::array<uint8, 2> classes{};
    std::array<std::array<unsigned, EffectCount>, 2> classBonuses{};
    std::array<unsigned, EffectCount> bonuses{};
};

std::shared_mutex progressMutex;
std::unordered_map<uint64, CachedProgress> active;
std::atomic<bool> schemaReady = false;

constexpr std::array<std::string_view, EffectCount> EffectLabels{
    "maximum health", "damage dealt to NPCs", "spell healing outside battlegrounds and arenas",
    "reduction to damage taken from NPCs", "Stamina from equipped gear",
    "your class primary stats from equipped gear"
};
constexpr std::array<std::string_view, EffectCount> EffectIcons{
    "Interface\\Icons\\Spell_Holy_DevotionAura", "Interface\\Icons\\Ability_Warrior_SavageBlow",
    "Interface\\Icons\\Spell_Holy_Renew", "Interface\\Icons\\INV_Shield_05",
    "Interface\\Icons\\Spell_Holy_WordFortitude", "Interface\\Icons\\Spell_Holy_MagicalSentry"
};

std::optional<Ranks> ReadRanks(Player const* player, uint8 classId)
{
    if (!schemaReady.load() || !SupportedClass(classId))
        return std::nullopt;

    QueryResult result = CharacterDatabase.Query(
        "SELECT purpose, COUNT(*) FROM loom_progress_debit WHERE actor_guid = {} "
        "AND purpose LIKE '{}%' GROUP BY purpose UNION ALL SELECT '', 0",
        player->GetGUID().GetCounter(), Prefix(classId));
    if (!result)
        return std::nullopt;

    Ranks ranks{};
    std::array<uint32, Nodes.size() + 1> masks{};
    std::array<unsigned, Nodes.size() + 1> endlessCount{};
    std::array<unsigned, Nodes.size() + 1> endlessMin{};
    std::array<unsigned, Nodes.size() + 1> endlessMax{};
    do
    {
        Field* fields = result->Fetch();
        std::string const purpose = fields[0].Get<std::string>();
        if (purpose.empty())
            continue;
        if (fields[1].Get<uint64>() != 1)
            return std::nullopt;

        std::optional<ParsedPurpose> const parsed = ParsePurpose(classId, purpose);
        if (!parsed)
            return std::nullopt;
        Node const& node = *FindNode(parsed->slot);
        ranks[node.slot] = std::max(ranks[node.slot], static_cast<uint16>(parsed->rank));
        if (parsed->endless)
        {
            if (!endlessCount[node.slot])
                endlessMin[node.slot] = parsed->rank;
            else
                endlessMin[node.slot] = std::min(endlessMin[node.slot], parsed->rank);
            endlessMax[node.slot] = std::max(endlessMax[node.slot], parsed->rank);
            ++endlessCount[node.slot];
        }
        else
            masks[node.slot] |= 1u << (parsed->rank - 1);
    } while (result->NextRow());

    for (Node const& node : Nodes)
    {
        if (IsEndless(node))
        {
            if (!EndlessRanksContiguous(endlessCount[node.slot], endlessMin[node.slot], endlessMax[node.slot]))
                return std::nullopt;
        }
        else if (masks[node.slot] != (1u << ranks[node.slot]) - 1u)
            return std::nullopt;
    }
    return ValidRanks(classId, ranks) ? std::optional<Ranks>{ranks} : std::nullopt;
}

std::optional<Loaded> ReadBoth(Player const* player)
{
    std::optional<Ranks> primary = ReadRanks(player, player->getClass());
    if (!primary)
        return std::nullopt;

    Loaded loaded;
    loaded.primary = *primary;
    std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
    if (secondary)
    {
        std::optional<Ranks> ranks = ReadRanks(player, *secondary);
        if (!ranks)
            return std::nullopt;
        loaded.secondaryClass = *secondary;
        loaded.secondary = *ranks;
    }

    // A historical 4+2 state exceeds the character-wide board cap. Keep the
    // primary board usable and hide the invalid secondary set until it is
    // repaired, instead of disabling every Paragon effect for the character.
    if (loaded.secondaryClass && !ValidCombinedRanks(player->getClass(), loaded.primary,
        loaded.secondaryClass, loaded.secondary))
    {
        LOG_ERROR("module.loom", "Ignoring Loom Paragon secondary ranks for {}: combined board cap exceeded",
            player->GetGUID().ToString());
        loaded.secondaryClass = 0;
        loaded.secondary = {};
    }
    return loaded;
}

std::array<unsigned, EffectCount> GetBonuses(Ranks const& ranks, uint8 level)
{
    std::array<unsigned, EffectCount> bonuses{};
    for (Node const& node : Nodes)
        if (level >= node.minLevel)
            bonuses[static_cast<std::size_t>(node.effect)] += ranks[node.slot] * node.basisPoints;
    return bonuses;
}

void Remember(Player* player, Loaded const& loaded)
{
    CachedProgress cached;
    cached.classes = {player->getClass(), loaded.secondaryClass};
    cached.classBonuses[0] = GetBonuses(loaded.primary, player->GetLevel());
    if (loaded.secondaryClass)
        cached.classBonuses[1] = GetBonuses(loaded.secondary, player->GetLevel());
    for (std::size_t index = 0; index < EffectCount; ++index)
        cached.bonuses[index] = cached.classBonuses[0][index] + cached.classBonuses[1][index];
    {
        std::unique_lock lock(progressMutex);
        active.insert_or_assign(player->GetGUID().GetRawValue(), cached);
    }
    player->UpdateAllStats();
}

unsigned Bonus(Player const* player, Effect effect)
{
    if (!player)
        return 0;
    std::shared_lock lock(progressMutex);
    auto const found = active.find(player->GetGUID().GetRawValue());
    return found != active.end() && found->second.classes[0] == player->getClass()
        ? found->second.bonuses[static_cast<std::size_t>(effect)] : 0;
}

uint64 SelectedBalance(Loom::WalletSnapshot const& wallet)
{
    return wallet.mode == Loom::WalletMode::Account ? wallet.accountBalance : wallet.characterBalance;
}

std::optional<Stats> ToStat(uint32 itemMod)
{
    switch (itemMod)
    {
        case ITEM_MOD_STRENGTH: return STAT_STRENGTH;
        case ITEM_MOD_AGILITY: return STAT_AGILITY;
        case ITEM_MOD_STAMINA: return STAT_STAMINA;
        case ITEM_MOD_INTELLECT: return STAT_INTELLECT;
        case ITEM_MOD_SPIRIT: return STAT_SPIRIT;
        default: return std::nullopt;
    }
}

uint32 ToItemMod(Stats stat)
{
    switch (stat)
    {
        case STAT_STRENGTH: return ITEM_MOD_STRENGTH;
        case STAT_AGILITY: return ITEM_MOD_AGILITY;
        case STAT_STAMINA: return ITEM_MOD_STAMINA;
        case STAT_INTELLECT: return ITEM_MOD_INTELLECT;
        case STAT_SPIRIT: return ITEM_MOD_SPIRIT;
        default: return 0;
    }
}

std::array<bool, MAX_STATS> StatSetFromPrimary(std::array<uint8, 3> const& primary)
{
    std::array<bool, MAX_STATS> stats{};
    for (uint8 itemMod : primary)
        if (std::optional<Stats> stat = ToStat(itemMod); stat && *stat != STAT_STAMINA)
            stats[*stat] = true;
    return stats;
}

std::array<bool, MAX_STATS> ClassPrimaryStatSet(uint8 classId)
{
    std::array<bool, MAX_STATS> stats{};
    for (AscensionCompatData::CoASpecialization const& spec : AscensionCompatData::CoASpecializations)
    {
        if (spec.ClassId != classId)
            continue;
        for (uint8 itemMod : spec.PrimaryStats)
            if (std::optional<Stats> stat = ToStat(itemMod); stat && *stat != STAT_STAMINA)
                stats[*stat] = true;
    }
    return stats;
}

std::array<uint8, 3> NativePrimaryStats(Player const* player, uint8 classId)
{
    if (!player || classId != player->getClass())
        return {};

    // Native WotLK classes keep their primary stat in the active talent tab;
    // CoA's custom specialization table only covers classes 12..32.
    uint32 const tab = const_cast<Player*>(player)->GetSpec(
        static_cast<int8>(player->GetActiveSpec()));
    switch (tab)
    {
        case TALENT_TREE_WARRIOR_ARMS:
        case TALENT_TREE_WARRIOR_FURY:
        case TALENT_TREE_WARRIOR_PROTECTION:
        case TALENT_TREE_PALADIN_PROTECTION:
        case TALENT_TREE_PALADIN_RETRIBUTION:
        case TALENT_TREE_DEATH_KNIGHT_BLOOD:
        case TALENT_TREE_DEATH_KNIGHT_FROST:
        case TALENT_TREE_DEATH_KNIGHT_UNHOLY:
            return { ITEM_MOD_STRENGTH, 0, 0 };
        case TALENT_TREE_PALADIN_HOLY:
        case TALENT_TREE_PRIEST_DISCIPLINE:
        case TALENT_TREE_PRIEST_HOLY:
        case TALENT_TREE_PRIEST_SHADOW:
        case TALENT_TREE_SHAMAN_ELEMENTAL:
        case TALENT_TREE_SHAMAN_RESTORATION:
        case TALENT_TREE_MAGE_ARCANE:
        case TALENT_TREE_MAGE_FIRE:
        case TALENT_TREE_MAGE_FROST:
        case TALENT_TREE_WARLOCK_AFFLICTION:
        case TALENT_TREE_WARLOCK_DEMONOLOGY:
        case TALENT_TREE_WARLOCK_DESTRUCTION:
        case TALENT_TREE_DRUID_BALANCE:
        case TALENT_TREE_DRUID_RESTORATION:
            return { ITEM_MOD_INTELLECT, 0, 0 };
        case TALENT_TREE_HUNTER_BEAST_MASTERY:
        case TALENT_TREE_HUNTER_MARKSMANSHIP:
        case TALENT_TREE_HUNTER_SURVIVAL:
        case TALENT_TREE_ROGUE_ASSASSINATION:
        case TALENT_TREE_ROGUE_COMBAT:
        case TALENT_TREE_ROGUE_SUBTLETY:
        case TALENT_TREE_SHAMAN_ENHANCEMENT:
        case TALENT_TREE_DRUID_FERAL_COMBAT:
            return { ITEM_MOD_AGILITY, 0, 0 };
        default:
            return {};
    }
}

std::array<bool, MAX_STATS> PrimaryStatSet(Player const* player, uint8 classId)
{
    if (player)
    {
        std::array<uint8, 3> primary{};
        if (classId == player->getClass())
        {
            if (uint32 const specId = GetAscensionActiveSpecialization(player))
            {
                for (AscensionCompatData::CoASpecialization const& spec : AscensionCompatData::CoASpecializations)
                    if (spec.ClassId == classId && spec.SpecId == specId)
                    {
                        primary = spec.PrimaryStats;
                        break;
                    }
            }
            if (!primary[0])
                primary = NativePrimaryStats(player, classId);
        }
        else
        {
            uint32 const specId = Loom::DualClass::GetSecondaryTalentSpec(player);
            if (specId)
            {
                for (AscensionCompatData::CoASpecialization const& spec : AscensionCompatData::CoASpecializations)
                    if (spec.ClassId == classId && spec.SpecId == specId)
                    {
                        primary = spec.PrimaryStats;
                        break;
                    }
            }
        }

        std::array<bool, MAX_STATS> const active = StatSetFromPrimary(primary);
        if (std::any_of(active.begin(), active.end(), [](bool selected) { return selected; }))
            return active;
    }
    return ClassPrimaryStatSet(classId);
}

std::string_view StatName(Stats stat)
{
    switch (stat)
    {
        case STAT_STRENGTH: return "Strength";
        case STAT_AGILITY: return "Agility";
        case STAT_STAMINA: return "Stamina";
        case STAT_INTELLECT: return "Intellect";
        case STAT_SPIRIT: return "Spirit";
        default: return "primary";
    }
}

std::string PrimaryStatNames(Player const* player, uint8 classId)
{
    std::array<bool, MAX_STATS> const stats = PrimaryStatSet(player, classId);
    std::string names;
    for (uint8 index = STAT_STRENGTH; index < MAX_STATS; ++index)
    {
        if (!stats[index])
            continue;
        if (!names.empty())
            names += "/";
        names += StatName(Stats(index));
    }
    return names.empty() ? "primary stats" : names;
}

uint64 EnchantedStat(Player* player, Item* item, uint32 itemMod)
{
    int32 const randomProperty = item->GetItemRandomPropertyId();
    ItemRandomSuffixEntry const* suffix = randomProperty < 0
        ? sItemRandomSuffixStore.LookupEntry(uint32(-int64(randomProperty))) : nullptr;
    uint64 total = 0;
    for (uint8 slot = 0; slot < MAX_ENCHANTMENT_SLOT; ++slot)
    {
        uint32 const enchantId = item->GetEnchantmentId(EnchantmentSlot(slot));
        if (!enchantId)
            continue;
        SpellItemEnchantmentEntry const* enchant = sSpellItemEnchantmentStore.LookupEntry(enchantId);
        if (!enchant || enchant->requiredLevel > player->GetLevel())
            continue;
        if (enchant->requiredSkill && enchant->requiredSkillValue > player->GetSkillValue(enchant->requiredSkill))
            continue;
        if (enchant->EnchantmentCondition &&
            !player->EnchantmentFitsRequirements(enchant->EnchantmentCondition, -1))
            continue;
        for (uint8 effect = 0; effect < MAX_SPELL_ITEM_ENCHANTMENT_EFFECTS; ++effect)
        {
            if (enchant->type[effect] != ITEM_ENCHANTMENT_TYPE_STAT || enchant->spellid[effect] != itemMod)
                continue;
            uint64 amount = enchant->amount[effect];
            if (!amount && suffix)
                for (uint8 index = 0; index < MAX_ITEM_ENCHANTMENT_EFFECTS; ++index)
                    if (suffix->Enchantment[index] == enchantId)
                    {
                        amount = uint64(suffix->AllocationPct[index]) * item->GetItemSuffixFactor() / 10000u;
                        break;
                    }
            total += amount;
        }
    }
    return total;
}

uint64 EquippedStat(Player* player, uint32 itemMod)
{
    uint64 total = 0;
    for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (!item || item->IsBroken())
            continue;
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            continue;
        for (uint8 index = 0; index < proto->StatsCount && index < MAX_ITEM_PROTO_STATS; ++index)
            if (proto->ItemStat[index].ItemStatType == itemMod && proto->ItemStat[index].ItemStatValue > 0)
                total += uint64(proto->ItemStat[index].ItemStatValue);
        total += EnchantedStat(player, item, itemMod);
    }
    return total;
}

void ApplyGearPercent(Player* player, uint32 itemMod, unsigned basisPoints)
{
    if (!player || !basisPoints)
        return;
    uint64 const equipped = EquippedStat(player, itemMod);
    if (!equipped)
        return;
    uint64 const delta = equipped * basisPoints / 10000u;
    if (!delta)
        return;
    std::optional<Stats> const stat = ToStat(itemMod);
    if (!stat)
        return;
    uint64 const value = uint64(std::max<int32>(0, int32(player->GetStat(*stat))));
    player->SetStat(*stat, int32(std::min<uint64>(value + delta, std::numeric_limits<int32>::max())));
}

void ApplyGearStat(Player* player, uint8 classId, Stats stat,
    std::array<bool, MAX_STATS> const& primaryStats, unsigned staminaBasisPoints,
    unsigned primaryBasisPoints)
{
    if (!classId || !SupportedClass(classId))
        return;
    if (stat == STAT_STAMINA)
    {
        ApplyGearPercent(player, ITEM_MOD_STAMINA, staminaBasisPoints);
        return;
    }
    if (!primaryBasisPoints || !primaryStats[stat])
        return;
    ApplyGearPercent(player, ToItemMod(stat), primaryBasisPoints);
}

bool IsMaxLevel(Player const* player)
{
    return player->GetLevel() >= sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
}

bool Unlocked(Player const* player, Loaded const& loaded)
{
    if (!IsMaxLevel(player))
        return false;
    if (!loaded.secondaryClass)
        return true;
    return Loom::SecondaryProgress::IsMaxLevel(player, loaded.secondaryClass);
}

std::string EffectDescription(Node const& node, uint8 classId, Player const* player)
{
    std::string value = std::to_string(node.basisPoints / 100);
    if (unsigned const fraction = node.basisPoints % 100)
    {
        value += '.';
        value += char('0' + fraction / 10);
        if (fraction % 10)
            value += char('0' + fraction % 10);
    }
    value += "% ";
    if (node.effect == Effect::Primary)
        value += PrimaryStatNames(player, classId) + " from equipped gear";
    else
        value += EffectLabels[static_cast<std::size_t>(node.effect)];
    value += " per rank. Requires level " + std::to_string(node.minLevel) + '.';
    if (node.effect == Effect::Stamina || node.effect == Effect::Primary)
        value += " Only equipped items contribute; the bonus is recalculated whenever stats rebuild.";
    if (IsEndless(node))
        value += " No rank cap; every rank costs more than the last.";
    if (IsOath(node))
        value += " Permanently selects this Ascendance path.";
    return value;
}

void SendSnapshot(Player* player, Loaded const& loaded, Loom::WalletSnapshot const& wallet,
    bool requestSecondary)
{
    bool const useSecondary = requestSecondary && loaded.secondaryClass;
    uint8 const selected = useSecondary ? loaded.secondaryClass : player->getClass();
    Ranks const& ranks = useSecondary ? loaded.secondary : loaded.primary;
    unsigned const branch = ActiveBranch(ranks);
    uint64 const balance = SelectedBalance(wallet);
    bool const unlocked = Unlocked(player, loaded);
    bool const combinedCapped = loaded.secondaryClass &&
        BoardsUsed(loaded.primary, loaded.secondary) >= MaxBoards;
    uint8 secondaryLevel = 0;
    uint8 secondaryMaxLevel = 0;
    if (loaded.secondaryClass)
    {
        Loom::SecondaryProgress::Snapshot const progress = Loom::SecondaryProgress::Read(
            player, loaded.secondaryClass).value_or(
                Loom::SecondaryProgress::Snapshot{loaded.secondaryClass, 0, 0, 0, 0});
        secondaryLevel = progress.level;
        secondaryMaxLevel = progress.maxLevel;
    }
    std::string body = "3\t" + std::to_string(selected) + '\t' + std::to_string(player->getClass()) + '\t' +
        std::to_string(loaded.secondaryClass) + '\t' + std::to_string(static_cast<uint8>(wallet.mode)) + '\t' +
        std::to_string(balance) + '\t' + std::to_string(branch) + '\t' + (unlocked ? "1" : "0") + '\t' +
        std::to_string(secondaryLevel) + '\t' + std::to_string(secondaryMaxLevel);
    body.reserve(9000);
    for (Node const& node : Nodes)
    {
        if (!AvailableForClass(node, selected))
            continue;
        body += '\n' + std::to_string(NodeId(selected, node.slot)) + '\t' +
            std::to_string(static_cast<uint8>(node.tree)) + '\t' + std::to_string(node.branch) + '\t' +
            std::to_string(node.parent ? NodeId(selected, node.parent) : 0) + '\t' +
            std::to_string(node.x) + '\t' + std::to_string(node.y) + '\t' +
            std::to_string(ranks[node.slot]) + '\t' + std::to_string(node.maxRank) + '\t' +
            std::to_string(Cost(node, ranks[node.slot])) + '\t';
        std::string_view state = Availability(node, ranks, branch, player->GetLevel(), balance, unlocked);
        if (combinedCapped && node.tree == Tree::Paragon && !node.parent && !ranks[node.slot] &&
            state != "level" && state != "capped")
            state = "boards";
        body += state;
        body += '\t' + Name(selected, node) + '\t' + EffectDescription(node, selected, player) + '\t';
        body += EffectIcons[static_cast<std::size_t>(node.effect)];
    }
    Loom::Send(player, SnapshotOpcode, body);
}

void SendResult(Player* player, std::string_view code)
{
    Loom::Send(player, ResultOpcode, std::string(code));
}

void HandleSnapshot(Player* player, std::string const& body)
{
    bool const secondary = body == "s";
    if (!body.empty() && body != "p" && body != "s")
        return;
    if (std::optional<Loaded> const loaded = ReadBoth(player))
        SendSnapshot(player, *loaded, Loom::ReadWallet(player), secondary);
    else
        Loom::Send(player, SnapshotOpcode, "error");
}

void HandleBuy(Player* player, std::string const& body)
{
    std::optional<BuyRequest> const request = ParseBuy(body);
    if (!request || !SupportedClass(request->id / 100))
    {
        SendResult(player, "request");
        return;
    }

    uint8 const requestedClass = request->id / 100;
    if (!player->IsInWorld() || !player->IsAlive() || player->IsInCombat() ||
        player->IsInFlight() || player->IsBeingTeleported() || player->InBattleground())
    {
        SendResult(player, "busy");
        return;
    }

    std::optional<Loaded> loaded = ReadBoth(player);
    if (!loaded)
    {
        SendResult(player, "error");
        return;
    }

    bool const secondary = requestedClass == loaded->secondaryClass && requestedClass != player->getClass();
    if (requestedClass != player->getClass() && !secondary)
    {
        SendResult(player, "request");
        return;
    }
    Node const* node = FindNode(request->id % 100);
    if (!node || !AvailableForClass(*node, requestedClass) ||
        (IsEndless(*node) ? request->expectedRank >= EndlessCeiling : request->expectedRank >= node->maxRank))
    {
        SendResult(player, "request");
        return;
    }

    Ranks const& ranks = secondary ? loaded->secondary : loaded->primary;
    Ranks const& otherRanks = secondary ? loaded->primary : loaded->secondary;
    uint8 const otherClass = secondary ? player->getClass() : loaded->secondaryClass;
    std::string const operation(request->operation);
    std::string const purpose = Purpose(requestedClass, *node, request->expectedRank + 1);
    auto finish = [&](Loaded const& state, std::string_view status)
    {
        SendResult(player, status);
        SendSnapshot(player, state, Loom::ReadWallet(player), secondary);
    };

    if (Loom::HasDebitReceipt(player, operation, purpose))
    {
        Remember(player, *loaded);
        finish(*loaded, "ok");
        return;
    }
    if (ranks[node->slot] != request->expectedRank)
    {
        finish(*loaded, "stale");
        return;
    }
    Loom::WalletSnapshot const wallet = Loom::ReadWallet(player);
    bool const unlocked = Unlocked(player, *loaded);
    std::string_view const available = Availability(*node, ranks, ActiveBranch(ranks),
        player->GetLevel(), SelectedBalance(wallet), unlocked);
    // The level gate is the primary blocker. Only once it is open does the
    // five-board limit outrank funds/prerequisites for an unused root.
    if (available == "level")
    {
        finish(*loaded, available);
        return;
    }
    if (loaded->secondaryClass && BoardsUsed(loaded->primary, loaded->secondary) >= MaxBoards &&
        node->tree == Tree::Paragon && !node->parent && !ranks[node->slot])
    {
        finish(*loaded, "boards");
        return;
    }
    if (available != "ready")
    {
        finish(*loaded, available);
        return;
    }
    if (!CanAddRank(requestedClass, ranks, *node, otherClass, otherRanks))
    {
        finish(*loaded, "boards");
        return;
    }

    Loom::DebitResult const debit = Loom::TryDebit(player, Cost(*node, request->expectedRank), operation, purpose);
    loaded = ReadBoth(player);
    if (!loaded)
    {
        SendResult(player, "error");
        return;
    }
    Ranks const& afterRanks = secondary ? loaded->secondary : loaded->primary;

    std::string_view code = "error";
    if ((debit == Loom::DebitResult::Spent || debit == Loom::DebitResult::AlreadyApplied) &&
        afterRanks[node->slot] > request->expectedRank)
        code = "ok";
    else if (afterRanks[node->slot] != request->expectedRank)
        code = "stale";
    else if (node->tree == Tree::Ascendance && ActiveBranch(afterRanks) && ActiveBranch(afterRanks) != node->branch)
        code = "branch";
    else if (debit == Loom::DebitResult::InsufficientFunds)
        code = "funds";
    else if (debit == Loom::DebitResult::Conflict)
        code = "conflict";
    Remember(player, *loaded);
    finish(*loaded, code);
}

class LoomParagonWorld final : public WorldScript
{
public:
    LoomParagonWorld() : WorldScript("loom_paragon_schema", {WORLDHOOK_ON_STARTUP}) { }

    void OnStartup() override
    {
        QueryResult result = CharacterDatabase.Query(
            "SELECT COUNT(*) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() "
            "AND TABLE_NAME = 'loom_progress_debit' AND INDEX_NAME = 'uq_loom_tree_rank_slot' "
            "AND NON_UNIQUE = 0 AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'actor_guid') "
            "OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'loom_tree_slot'))");
        QueryResult secondary = CharacterDatabase.Query(
            "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() "
            "AND TABLE_NAME = 'loom_secondary_progress'");
        schemaReady.store(result && result->Fetch()[0].Get<uint64>() == 2 &&
            secondary && secondary->Fetch()[0].Get<uint64>() == 1);
        if (!schemaReady.load())
            LOG_ERROR("module.loom", "Loom Paragon disabled: apply rev_20261116_02_loom_paragon_receipts.sql "
                "and rev_20261203_01_loom_secondary_progress.sql, then restart");
    }
};

class LoomParagonPlayer final : public PlayerScript
{
public:
    LoomParagonPlayer() : PlayerScript("loom_paragon_player", {PLAYERHOOK_ON_LOGIN, PLAYERHOOK_ON_LOGOUT,
        PLAYERHOOK_ON_LEVEL_CHANGED, PLAYERHOOK_ON_AFTER_UPDATE_STATS, PLAYERHOOK_ON_AFTER_UPDATE_STAT,
        PLAYERHOOK_ON_AFTER_UPDATE_MAX_HEALTH, PLAYERHOOK_ON_AFTER_SPEC_SLOT_CHANGED}) { }

    void OnPlayerLogin(Player* player) override
    {
        if (!schemaReady.load())
            return;
        Forget(player);
        if (std::optional<Loaded> const loaded = ReadBoth(player))
            Remember(player, *loaded);
        else
            LOG_ERROR("module.loom", "Paragon receipt load failed for character {}", player->GetGUID().GetCounter());
    }

    void OnPlayerLogout(Player* player) override
    {
        Forget(player);
    }

    void OnPlayerLevelChanged(Player* player, uint8) override
    {
        if (std::optional<Loaded> const loaded = ReadBoth(player))
        {
            Remember(player, *loaded);
            SendSnapshot(player, *loaded, Loom::ReadWallet(player), false);
        }
    }

    void OnPlayerAfterSpecSlotChanged(Player* player, uint8) override
    {
        if (!Cached(player))
            return;
        if (std::optional<Loaded> const loaded = ReadBoth(player))
        {
            Remember(player, *loaded);
            SendSnapshot(player, *loaded, Loom::ReadWallet(player), false);
        }
    }

    void OnPlayerAfterUpdateStats(Player* player) override
    {
        std::optional<CachedProgress> const cached = Cached(player);
        if (!cached)
            return;
        for (std::size_t classIndex = 0; classIndex < 2; ++classIndex)
        {
            uint8 const classId = cached->classes[classIndex];
            std::array<bool, MAX_STATS> const primaryStats = PrimaryStatSet(player, classId);
            for (uint8 index = STAT_STRENGTH; index < MAX_STATS; ++index)
                ApplyGearStat(player, classId, Stats(index), primaryStats,
                    cached->classBonuses[classIndex][static_cast<std::size_t>(Effect::Stamina)],
                    cached->classBonuses[classIndex][static_cast<std::size_t>(Effect::Primary)]);
        }
    }

    void OnPlayerAfterUpdateStat(Player* player, Stats stat) override
    {
        std::optional<CachedProgress> const cached = Cached(player);
        if (!cached)
            return;
        for (std::size_t classIndex = 0; classIndex < 2; ++classIndex)
        {
            uint8 const classId = cached->classes[classIndex];
            ApplyGearStat(player, classId, stat, PrimaryStatSet(player, classId),
                cached->classBonuses[classIndex][static_cast<std::size_t>(Effect::Stamina)],
                cached->classBonuses[classIndex][static_cast<std::size_t>(Effect::Primary)]);
        }
    }

    void OnPlayerAfterUpdateMaxHealth(Player* player, float& value) override
    {
        if (unsigned const basisPoints = Bonus(player, Effect::Health))
            value = std::min(value * (1.0f + float(basisPoints) / 10000.0f), 4294967040.0f);
    }

private:
    static std::optional<CachedProgress> Cached(Player* player)
    {
        std::shared_lock lock(progressMutex);
        auto const found = active.find(player->GetGUID().GetRawValue());
        if (found == active.end() || found->second.classes[0] != player->getClass())
            return std::nullopt;
        return found->second;
    }

    static void Forget(Player* player)
    {
        std::unique_lock lock(progressMutex);
        active.erase(player->GetGUID().GetRawValue());
    }
};

bool IsPvEMap(Unit const* unit)
{
    Map const* map = unit->FindMap();
    return map && !map->IsBattlegroundOrArena();
}

uint32 AdjustDamage(Unit* target, Unit* source, uint32 amount, uint32 maximum, SpellInfo const* spell = nullptr)
{
    if (!amount || !target || !source || source == target || !IsPvEMap(target) ||
        (spell && spell->AscensionInheritsResolvedAmount))
        return amount;
    if (Player* player = source->ToPlayer(); player && !target->GetCharmerOrOwnerPlayerOrPlayerItself())
        return Scale(amount, Bonus(player, Effect::Damage), maximum);
    if (Player* player = target->ToPlayer(); player && !source->GetCharmerOrOwnerPlayerOrPlayerItself())
        return Scale(amount, Bonus(player, Effect::Mitigation), maximum, true);
    return amount;
}

class LoomParagonCombat final : public UnitScript
{
public:
    LoomParagonCombat() : UnitScript("loom_paragon_combat", true, {UNITHOOK_MODIFY_MELEE_DAMAGE,
        UNITHOOK_MODIFY_SPELL_DAMAGE_TAKEN, UNITHOOK_MODIFY_PERIODIC_DAMAGE_AURAS_TICK,
        UNITHOOK_ON_BEFORE_HEAL_ABSORB}) { }

    void ModifyMeleeDamage(Unit* target, Unit* attacker, uint32& amount) override
    {
        amount = AdjustDamage(target, attacker, amount, std::numeric_limits<uint32>::max());
    }

    void ModifySpellDamageTaken(Unit* target, Unit* attacker, int32& amount, SpellInfo const* spell) override
    {
        if (amount > 0)
            amount = static_cast<int32>(AdjustDamage(target, attacker, amount, std::numeric_limits<int32>::max(), spell));
    }

    void ModifyPeriodicDamageAurasTick(Unit* target, Unit* attacker, uint32& amount, SpellInfo const* spell) override
    {
        if (spell && !spell->IsPositive() && !spell->HasAura(SPELL_AURA_PERIODIC_DAMAGE_PERCENT))
            amount = AdjustDamage(target, attacker, amount, std::numeric_limits<uint32>::max(), spell);
    }

    void OnBeforeHealAbsorb(HealInfo& heal) override
    {
        SpellInfo const* spell = heal.GetSpellInfo();
        Unit* healer = heal.GetHealer();
        if (spell && spell->SpellFamilyName != SPELLFAMILY_POTION && !spell->AscensionInheritsResolvedAmount &&
            healer && IsPvEMap(healer))
            if (unsigned const basisPoints = Bonus(healer->ToPlayer(), Effect::Healing))
                heal.SetHeal(Scale(heal.GetHeal(), basisPoints, std::numeric_limits<int32>::max()));
    }
};
}

void OnSecondaryChanged(Player* player)
{
    if (!player)
        return;
    Loom::SecondaryProgress::Flush(player);
    if (std::optional<Loaded> const loaded = ReadBoth(player))
    {
        Remember(player, *loaded);
        SendSnapshot(player, *loaded, Loom::ReadWallet(player), false);
    }
    std::optional<uint8> const secondary = Loom::DualClass::GetSecondaryClass(player);
    Loom::SecondaryProgress::Send(player, secondary.value_or(0));
}

namespace Loom::Paragon
{
void RefreshSnapshot(Player* player)
{
    if (!player || !schemaReady.load())
        return;
    if (std::optional<Loaded> const loaded = ReadBoth(player))
        SendSnapshot(player, *loaded, Loom::ReadWallet(player), false);
}
}

void OnSecondarySpecChanged(Player* player)
{
    if (!player || !schemaReady.load())
        return;
    if (std::optional<Loaded> const loaded = ReadBoth(player))
    {
        Remember(player, *loaded);
        SendSnapshot(player, *loaded, Loom::ReadWallet(player), false);
    }
}

void Addmod_loom_paragonScripts()
{
    Loom::DualClass::SetSecondaryChangedHandler(OnSecondaryChanged);
    Loom::DualClass::SetSecondaryTalentSpecChangedHandler(OnSecondarySpecChanged);
    Loom::RegisterHandler(SnapshotOpcode, HandleSnapshot);
    Loom::RegisterHandler(BuyOpcode, HandleBuy);
    new LoomParagonWorld();
    new LoomParagonPlayer();
    new LoomParagonCombat();
    AddSC_loom_secondary_progress();
}
