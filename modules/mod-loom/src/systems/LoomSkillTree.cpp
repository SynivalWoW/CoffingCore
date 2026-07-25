/*
 * mod-loom — LoomSkillTree.cpp
 *
 * The Paragon skill tree: Ebonhold's "Soul Ash" passive tree (643 nodes,
 * treeId 0) reskinned to Rune Embers, served over the AAM0x9 transport.
 *
 * Node data is loaded from the world DB (mod_loom_skilltree_*, generated from
 * TalentDatabase.lua by _tools/convert_talentdb.py). Per-character loadouts
 * live in the characters DB (character_loom_skilltree_*). The currency is the
 * shared Rune Ember wallet (LoomEconomy): spendable = lifetime - committed.
 *
 * Validation mirrors the client exactly:
 *   - cost(node, rank) = soulPointsCosts[rank]           (per-rank, not cumulative)
 *   - a node may hold rank r only if every parent (link a->b => a parent of b)
 *     is allocated AND at its own max rank, unless the node isStart.
 *
 * Wire formats (from skillTree.lua / skillTree_service.lua):
 *   SS SEND_LOADOUTS body:
 *     "<sel>,<spendable>,<committed>,<maxPerm>_<lo>;<lo>;..."
 *     <lo> = "<id>,<name>,<spendable>,<node>:<rank>,<node>:<rank>,..."
 *   CS REQUEST_CREATE_LOADOUT body: "<name>,<spendable>,<node>:<rank>,..."
 *   CS REQUEST_LOADOUT_UPDATE body: "<id>|<name>|<node>:<rank>,..."
 *   SS SEND_SKILL_TREE_UPDATE_SPELL_CAST_RESULT body: "0" | "1"
 *   SS SEND_PLAYER_UPDATED_COMMITTED_SOUL_POINTS body: "<spendable>,<committed>"
 */
#include "LoomSkillTree.h"
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellMgr.h"
#include <cstdlib>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// Symmetric ownership predicate DEFINED at global (external) scope in LoomPerks.cpp.
// MUST be declared here at global scope — NOT inside the anonymous namespace below — or
// the call would resolve to an internal-linkage `(anonymous namespace)::LoomPerks_OwnsSpell`
// that is never defined in this TU (link error / dead guard). Declaring it globally makes the
// reference bind to the real external definition across translation units.
bool LoomPerks_OwnsSpell(uint32 spell);

namespace
{
    bool g_enabled = true;

    struct NodeDef
    {
        bool permanent = false;
        bool isStart = false;
        uint32 reqClass = 0;          // 0 = any; else a class mask (folded talent trees)
        std::vector<uint64> costs;    // [0] = rank 1
        std::vector<uint32> spells;   // [0] = rank 1
        std::vector<uint32> parents;  // parent node ids (a in link a->b)
    };

    std::unordered_map<uint32, NodeDef> g_nodes;
    std::unordered_set<uint32> g_allSpells;   // every spell any node can grant

    uint32 MaxRank(NodeDef const& n)
    {
        return uint32(n.costs.size());
    }

    uint64 RankCost(NodeDef const& n, uint32 rank)
    {
        if (rank == 0 || n.costs.empty())
            return 0;
        if (rank <= n.costs.size())
            return n.costs[rank - 1];
        return n.costs.back();
    }

    // Cumulative embers locked into a node held at `rank` (sum of ranks 1..r).
    uint64 NodeCommitted(NodeDef const& n, uint32 rank)
    {
        uint64 sum = 0;
        for (uint32 r = 1; r <= rank; ++r)
            sum += RankCost(n, r);
        return sum;
    }

    void LoadNodeData()
    {
        g_nodes.clear();
        g_allSpells.clear();

        // Self-heal the account-wide Worldsoul table. It ships as a db-characters
        // `base` SQL file, which AzerothCore only applies on a FRESH characters DB
        // — an already-installed realm (the account-wide tree was added later) never
        // gets it, so PersistAccountWorldsoul/LoadAccountWorldsoul silently fail and
        // tree-0 (Worldsoul) allocations never persist. Creating it here guarantees
        // the table exists regardless of SQL-updater timing.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_skilltree_worldsoul` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`node_id` INT UNSIGNED NOT NULL,"
            "`rank` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account`, `node_id`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        if (QueryResult r = WorldDatabase.Query(
                "SELECT node_id, permanent, is_start, req_class FROM mod_loom_skilltree_nodes"))
        {
            do
            {
                Field* f = r->Fetch();
                NodeDef& n = g_nodes[f[0].Get<uint32>()];
                n.permanent = f[1].Get<uint8>() != 0;
                n.isStart = f[2].Get<uint8>() != 0;
                n.reqClass = f[3].Get<uint32>();
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT node_id, `rank`, spell_id, cost FROM "
                "mod_loom_skilltree_node_ranks ORDER BY node_id, `rank`"))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 nodeId = f[0].Get<uint32>();
                auto it = g_nodes.find(nodeId);
                if (it == g_nodes.end())
                    continue;
                uint32 spell = f[2].Get<uint32>();
                it->second.spells.push_back(spell);
                it->second.costs.push_back(f[3].Get<uint64>());
                if (spell)
                    g_allSpells.insert(spell);
            } while (r->NextRow());
        }

        if (QueryResult r = WorldDatabase.Query(
                "SELECT a, b FROM mod_loom_skilltree_links"))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 a = f[0].Get<uint32>();
                uint32 b = f[1].Get<uint32>();
                auto it = g_nodes.find(b);
                if (it != g_nodes.end())
                    it->second.parents.push_back(a);
            } while (r->NextRow());
        }

        LOG_INFO("module", "mod-loom: skill tree loaded {} nodes, {} grantable spells.",
                 uint32(g_nodes.size()), uint32(g_allSpells.size()));
    }

    // ── per-character loadout model ─────────────────────────────────────────
    struct Loadout
    {
        uint32 id = 0;
        std::string name = "Loadout";
        bool active = false;
        std::unordered_map<uint32, uint32> ranks; // node_id -> rank (>0)
    };

    std::string Sanitize(std::string s)
    {
        // Strip protocol delimiters AND SQL-hazard chars (names go into queries).
        for (char& c : s)
            if (c == ',' || c == ';' || c == '_' || c == '|' || c == '\t' ||
                c == '\'' || c == '"' || c == '\\')
                c = ' ';
        if (s.size() > 60)
            s.resize(60);
        if (s.empty())
            s = "Loadout";
        return s;
    }

    bool IsAccountNode(uint32 nodeId);   // fwd decl: used by LoadLoadouts, defined below

    std::vector<Loadout> LoadLoadouts(uint32 guid)
    {
        std::vector<Loadout> out;
        std::unordered_map<uint32, size_t> indexById;

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT loadout_id, name, is_active FROM "
                "character_loom_skilltree_loadouts WHERE guid = {} ORDER BY loadout_id",
                guid))
        {
            do
            {
                Field* f = r->Fetch();
                Loadout lo;
                lo.id = f[0].Get<uint32>();
                lo.name = f[1].Get<std::string>();
                lo.active = f[2].Get<uint8>() != 0;
                indexById[lo.id] = out.size();
                out.push_back(std::move(lo));
            } while (r->NextRow());
        }

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT loadout_id, node_id, `rank` FROM "
                "character_loom_skilltree_ranks WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                auto it = indexById.find(f[0].Get<uint32>());
                if (it == indexById.end())
                    continue;
                uint32 rank = f[2].Get<uint32>();
                uint32 nodeId = f[1].Get<uint32>();
                // Per-character loadouts hold ONLY class-tree ranks; the shared
                // tree-0 (account) ranks are overlaid separately. (This also drops
                // any pre-migration tree-0 rows still in the per-char table.)
                if (rank > 0 && !IsAccountNode(nodeId))
                    out[it->second].ranks[nodeId] = rank;
            } while (r->NextRow());
        }
        return out;
    }

    uint64 ComputeCommitted(std::unordered_map<uint32, uint32> const& ranks)
    {
        uint64 sum = 0;
        for (auto const& kv : ranks)
        {
            auto it = g_nodes.find(kv.first);
            if (it != g_nodes.end())
                sum += NodeCommitted(it->second, kv.second);
        }
        return sum;
    }

    // ── account-wide Worldsoul (tree-0) plumbing ─────────────────────────────
    // Tree-0 nodes (req_class == 0) are shared across all of an account's
    // characters; the class 4th/5th-trees (req_class != 0, node_id >= 9000000)
    // stay per-character. Both spend from the now-account-wide ember wallet.
    bool IsAccountNode(uint32 nodeId)
    {
        auto it = g_nodes.find(nodeId);
        return it != g_nodes.end() && it->second.reqClass == 0;
    }

    std::unordered_map<uint32, uint32> LoadAccountWorldsoul(uint32 account)
    {
        std::unordered_map<uint32, uint32> m;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT node_id, `rank` FROM account_loom_skilltree_worldsoul WHERE account = {}", account))
            do { Field* f = r->Fetch(); uint32 rk = f[1].Get<uint32>(); if (rk) m[f[0].Get<uint32>()] = rk; } while (r->NextRow());
        return m;
    }

    void PersistAccountWorldsoul(uint32 account, std::unordered_map<uint32, uint32> const& accNodes)
    {
        // DirectExecute (synchronous) — the shared tree-0 nodes the Worldsoul panel
        // commits. SendState() reads account_loom_skilltree_worldsoul right after this;
        // an async write races that read and the node reverts on the client. Sync it.
        CharacterDatabase.DirectExecute("DELETE FROM account_loom_skilltree_worldsoul WHERE account = {}", account);
        for (auto const& kv : accNodes)
            CharacterDatabase.DirectExecute(
                "INSERT INTO account_loom_skilltree_worldsoul (account, node_id, `rank`) VALUES ({}, {}, {})",
                account, kv.first, kv.second);
    }

    // Overlay the account's shared tree-0 ranks into every loadout so the client
    // (and committed math) sees the shared Worldsoul on top of each per-char build.
    void OverlayAccountWorldsoul(std::vector<Loadout>& los, std::unordered_map<uint32, uint32> const& acc)
    {
        for (Loadout& l : los)
            for (auto const& kv : acc)
                l.ranks[kv.first] = kv.second;
    }

    // Class-tree (node_id >= 9000000) commitment in the ACTIVE loadouts of the
    // account's OTHER characters — so the shared wallet can't be overspent across
    // alts (each alt's spendable nets out everyone's class spend + the shared tree-0).
    uint64 OtherCharsClassCommitted(uint32 account, uint32 excludeGuid)
    {
        uint64 sum = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT r.node_id, r.`rank` FROM character_loom_skilltree_ranks r "
                "JOIN character_loom_skilltree_loadouts lo ON lo.guid = r.guid "
                "  AND lo.loadout_id = r.loadout_id AND lo.is_active = 1 "
                "JOIN characters c ON c.guid = r.guid "
                "WHERE c.account = {} AND r.guid <> {} AND r.node_id >= 9000000",
                account, excludeGuid))
            do
            {
                Field* f = r->Fetch();
                auto it = g_nodes.find(f[0].Get<uint32>());
                if (it != g_nodes.end())
                    sum += NodeCommitted(it->second, f[1].Get<uint32>());
            } while (r->NextRow());
        return sum;
    }

    // Split a full incoming build into account tree-0 vs per-character class subsets.
    void SplitBuild(std::unordered_map<uint32, uint32> const& ranks,
                    std::unordered_map<uint32, uint32>& accountOut,
                    std::unordered_map<uint32, uint32>& classOut)
    {
        for (auto const& kv : ranks)
            (IsAccountNode(kv.first) ? accountOut : classOut)[kv.first] = kv.second;
    }

    // Account-wide committed for a build this character proposes: shared tree-0 +
    // this char's class + the other alts' active class (so the shared wallet can't
    // be overspent). `ranks` is the full incoming build (tree-0 + class merged).
    uint64 ProposedCommitted(Player* player, std::unordered_map<uint32, uint32> const& ranks)
    {
        return ComputeCommitted(ranks) +
               OtherCharsClassCommitted(player->GetSession()->GetAccountId(),
                                        player->GetGUID().GetCounter());
    }

    // Validate a full build: every node exists, rank within bounds, and the
    // parent-maxed prerequisite chain holds. Returns false on the first fault.
    bool ValidateBuild(std::unordered_map<uint32, uint32> const& ranks, uint32 classMask)
    {
        for (auto const& kv : ranks)
        {
            auto it = g_nodes.find(kv.first);
            if (it == g_nodes.end())
                return false;
            NodeDef const& n = it->second;
            uint32 rank = kv.second;
            if (rank == 0 || rank > MaxRank(n))
                return false;
            // Class gate: folded talent nodes carry a class mask; reject any that
            // don't match the player's class (0 = universal, e.g. the Rune Ember tree).
            if (n.reqClass != 0 && (classMask & n.reqClass) == 0)
                return false;
            if (n.isStart)
                continue;
            if (n.parents.empty())
                return false;
            for (uint32 parentId : n.parents)
            {
                auto pit = g_nodes.find(parentId);
                if (pit == g_nodes.end())
                    return false;
                auto pr = ranks.find(parentId);
                uint32 prank = (pr == ranks.end()) ? 0 : pr->second;
                if (prank == 0 || prank < MaxRank(pit->second))
                    return false;
            }
        }
        return true;
    }

    // (The Perks ownership predicate is forward-declared at GLOBAL scope above this
    //  anonymous namespace so it binds to the real external definition in LoomPerks.cpp.)

    // Apply the granted spells for a build to the player (guarded: custom
    // spells absent from the DBC are skipped until ported).
    void ApplyBuildSpells(Player* player,
                          std::unordered_map<uint32, uint32> const& ranks)
    {
        std::unordered_set<uint32> desired;
        for (auto const& kv : ranks)
        {
            auto it = g_nodes.find(kv.first);
            if (it == g_nodes.end())
                continue;
            uint32 rank = kv.second;
            if (rank >= 1 && rank <= it->second.spells.size())
            {
                uint32 spell = it->second.spells[rank - 1];
                if (spell)
                    desired.insert(spell);
            }
        }

        for (uint32 spell : g_allSpells)
        {
            if (!sSpellMgr->GetSpellInfo(spell))
            {
                // A node spell that the player wants but the server has no
                // SpellInfo for: the player paid embers (rank persisted) yet the
                // effect can't apply. This is the #1 cause of "buying a Worldsoul
                // node doesn't do anything" — almost always a spell_dbc row that
                // was never authored (e.g. the Windsaber/Carnage form apexes
                // 240001/241001) or a Spell.dbc that isn't deployed to the server
                // DataDir yet. Log it so the gap is attributable from the worldserver
                // log instead of failing silently.
                if (desired.count(spell))
                    LOG_WARN("module",
                             "mod-loom: skilltree node spell {} desired for {} but has no "
                             "server SpellInfo (missing spell_dbc row / undeployed Spell.dbc) — "
                             "rank persisted but effect NOT applied.",
                             spell, player->GetName());
                continue;
            }
            bool want = desired.count(spell) != 0;
            bool have = player->HasSpell(spell);
            if (want && !have)
                player->learnSpell(spell);
            else if (!want && have)
            {
                // ARBITRATION: if the Perks system owns this spell (a perk effect granted it),
                // do NOT strip it — that would unlearn the other system's grant on every login
                // (the flip-flop bug). The tree only manages spells Perks does not own.
                if (::LoomPerks_OwnsSpell(spell))
                    continue;
                player->removeSpell(spell, SPEC_MASK_ALL, false);
            }
        }
    }

    Loadout const* ActiveOf(std::vector<Loadout> const& los)
    {
        for (Loadout const& l : los)
            if (l.active)
                return &l;
        return los.empty() ? nullptr : &los.front();
    }

    std::string EncodeRanks(std::unordered_map<uint32, uint32> const& ranks)
    {
        std::string s;
        for (auto const& kv : ranks)
        {
            if (!s.empty())
                s += ",";
            s += std::to_string(kv.first) + ":" + std::to_string(kv.second);
        }
        return s;
    }

    // Build + push SEND_LOADOUTS for a player.
    void SendState(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 acct = player->GetSession()->GetAccountId();
        std::vector<Loadout> los = LoadLoadouts(guid);                 // per-char class ranks
        auto accWorldsoul = LoadAccountWorldsoul(acct);                // shared tree-0 ranks
        // A character that never created a per-character class loadout has an EMPTY
        // `los`. The Worldsoul tree is account-wide, so such an alt must STILL see the
        // shared tree-0 nodes another character bought. Without a loadout to overlay
        // them onto, the SEND_LOADOUTS body would carry zero loadouts and the client
        // would render NOTHING allocated (resetAllNodeRanks) — the "alt doesn't show
        // bought Worldsoul" bug. Synthesize a display-only loadout (id 0, which the
        // client treats as the default tree-0 loadout) to carry the overlaid shared
        // ranks. It is never persisted; an Apply from it routes through the normal
        // create/update path.
        if (los.empty())
        {
            Loadout shared;
            shared.id = 0;
            shared.name = "Worldsoul";
            shared.active = true;
            los.push_back(std::move(shared));
        }
        OverlayAccountWorldsoul(los, accWorldsoul);                    // merge tree-0 into each
        Loom::Economy::Wallet wallet = Loom::Economy::Get(guid);
        uint64 accTree0   = ComputeCommitted(accWorldsoul);
        uint64 otherClass = OtherCharsClassCommitted(acct, guid);      // other alts' active class spend

        Loadout const* active = ActiveOf(los);
        // committed = shared tree-0 + THIS char's active class + OTHER alts' active class.
        uint64 committed = (active ? ComputeCommitted(active->ranks) : accTree0) + otherClass;
        uint64 spendable = wallet.lifetime > committed
                               ? wallet.lifetime - committed : 0;
        uint32 selId = active ? active->id : 0;

        std::string body = std::to_string(selId) + "," +
                           std::to_string(spendable) + "," +
                           std::to_string(committed) + "," +
                           std::to_string(wallet.maxPermanent) + "_";

        bool first = true;
        for (Loadout const& l : los)
        {
            uint64 cCommitted = ComputeCommitted(l.ranks) + otherClass;
            uint64 cSpend = wallet.lifetime > cCommitted
                                ? wallet.lifetime - cCommitted : 0;
            if (!first)
                body += ";";
            first = false;
            body += std::to_string(l.id) + "," + l.name + "," +
                    std::to_string(cSpend);
            std::string r = EncodeRanks(l.ranks);
            if (!r.empty())
                body += "," + r;
        }

        Loom::Send(player, Loom::SS::SEND_LOADOUTS, body);
    }

    void SendCommitted(Player* player, uint64 spendable, uint64 committed)
    {
        Loom::Send(player, Loom::SS::SEND_PLAYER_UPDATED_COMMITTED_SOUL_POINTS,
                   std::to_string(spendable) + "," + std::to_string(committed));
    }

    void SendCastResult(Player* player, bool ok)
    {
        Loom::Send(player, Loom::SS::SEND_SKILL_TREE_UPDATE_SPELL_CAST_RESULT,
                   ok ? "1" : "0");
    }

    // Parse "<node>:<rank>,<node>:<rank>,..." into a ranks map.
    std::unordered_map<uint32, uint32> ParseRanks(std::string const& csv)
    {
        std::unordered_map<uint32, uint32> ranks;
        for (std::string const& pair : Loom::Split(csv, ','))
        {
            if (pair.empty())
                continue;
            size_t colon = pair.find(':');
            if (colon == std::string::npos)
                continue;
            uint32 node = uint32(strtoul(pair.substr(0, colon).c_str(), nullptr, 10));
            uint32 rank = uint32(strtoul(pair.substr(colon + 1).c_str(), nullptr, 10));
            if (node && rank)
                ranks[node] = rank;
        }
        return ranks;
    }

    void PersistRanks(uint32 guid, uint32 loadoutId,
                      std::unordered_map<uint32, uint32> const& ranks)
    {
        // DirectExecute (synchronous): the apply path calls SendState() immediately
        // after persisting, and SendState re-reads these rows. An async Execute here
        // races that read — SendState then pushes the PRE-write state and the client
        // reverts the node ("reverts unless you double-click"). Sync write closes the
        // window. (Same read-after-write fix as VoidStorage/Torment.)
        CharacterDatabase.DirectExecute(
            "DELETE FROM character_loom_skilltree_ranks WHERE guid = {} AND "
            "loadout_id = {}", guid, loadoutId);
        for (auto const& kv : ranks)
        {
            CharacterDatabase.DirectExecute(
                "INSERT INTO character_loom_skilltree_ranks "
                "(guid, loadout_id, node_id, `rank`) VALUES ({}, {}, {}, {})",
                guid, loadoutId, kv.first, kv.second);
        }
    }

    uint32 NextLoadoutId(uint32 guid)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COALESCE(MAX(loadout_id), 0) + 1 FROM "
                "character_loom_skilltree_loadouts WHERE guid = {}", guid))
            return r->Fetch()[0].Get<uint32>();
        return 1;
    }

    // ── 5 reserved spec loadouts (slots 1..5) ────────────────────────────────
    // loadout_id 1..5 ARE the spec slots (1:1, never re-indexed by position).
    // Each holds a full unified build: per-char class ranks here + the shared
    // account-wide Worldsoul tree-0 overlaid by the server. Save/select reuse
    // the existing create/update/select opcodes; only rename is a new opcode.
    constexpr uint32 kReservedSpecSlots = 5;

    // Guarantee the five reserved spec rows exist for this character (safety net
    // alongside the SQL base migration — covers brand-new characters created after
    // the migration ran). Idempotent: INSERT IGNORE on the (guid, loadout_id) PK.
    // Activates reserved slot 1 only if the character has no active loadout, so an
    // existing selection is never overridden.
    void EnsureReservedSpecs(uint32 guid)
    {
        for (uint32 slot = 1; slot <= kReservedSpecSlots; ++slot)
            CharacterDatabase.DirectExecute(
                "INSERT IGNORE INTO character_loom_skilltree_loadouts "
                "(guid, loadout_id, name, is_active) VALUES ({}, {}, 'Spec {}', 0)",
                guid, slot, slot);

        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM character_loom_skilltree_loadouts "
                "WHERE guid = {} AND is_active = 1", guid))
        {
            if (r->Fetch()[0].Get<uint64>() == 0)
                CharacterDatabase.DirectExecute(
                    "UPDATE character_loom_skilltree_loadouts SET is_active = 1 "
                    "WHERE guid = {} AND loadout_id = 1", guid);
        }
    }

    // ── handlers ────────────────────────────────────────────────────────────
    void OnRequestLoadouts(Player* player, std::string const& /*body*/)
    {
        SendState(player);
    }

    void OnCreateLoadout(Player* player, std::string const& body)
    {
        uint32 guid = player->GetGUID().GetCounter();
        // "<name>,<spendable>,<node>:<rank>,..."
        std::vector<std::string> parts = Loom::Split(body, ',');
        if (parts.size() < 2)
            return;
        std::string name = Sanitize(parts[0]);

        std::unordered_map<uint32, uint32> ranks;
        for (size_t i = 2; i < parts.size(); ++i)
        {
            size_t colon = parts[i].find(':');
            if (colon == std::string::npos)
                continue;
            uint32 node = uint32(strtoul(parts[i].substr(0, colon).c_str(), nullptr, 10));
            uint32 rank = uint32(strtoul(parts[i].substr(colon + 1).c_str(), nullptr, 10));
            if (node && rank)
                ranks[node] = rank;
        }

        uint64 lifetime = Loom::Economy::Get(guid).lifetime;     // account wallet
        if (!ValidateBuild(ranks, player->getClassMask()) || ProposedCommitted(player, ranks) > lifetime)
        {
            SendCastResult(player, false);
            return;
        }

        std::unordered_map<uint32, uint32> accSub, classSub;
        SplitBuild(ranks, accSub, classSub);

        uint32 id = NextLoadoutId(guid);
        CharacterDatabase.Execute(
            "UPDATE character_loom_skilltree_loadouts SET is_active = 0 WHERE guid = {}",
            guid);
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_skilltree_loadouts "
            "(guid, loadout_id, name, is_active) VALUES ({}, {}, '{}', 1)",
            guid, id, name);
        // Defense-in-depth vs the cross-tree wipe: each Persist* below does a
        // DELETE-all-then-insert on its layer. A submission carrying only ONE
        // layer (the other map empty) would otherwise WIPE the unsent layer.
        // Skip the empty layer here. Fully CLEARING one layer must go through the
        // Reset path (OnResetSkillTree), NOT an empty Apply.
        if (!accSub.empty())
            PersistAccountWorldsoul(player->GetSession()->GetAccountId(), accSub);  // shared tree-0
        else
            LOG_WARN("module", "mod-loom: skilltree apply skipped empty worldsoul layer for {} — use Reset to clear a tree", player->GetName());
        if (!classSub.empty())
            PersistRanks(guid, id, classSub);                                       // per-char class
        else
            LOG_WARN("module", "mod-loom: skilltree apply skipped empty class layer for {} — use Reset to clear a tree", player->GetName());
        ApplyBuildSpells(player, ranks);
        SendCastResult(player, true);
        SendState(player);
    }

    void OnUpdateLoadout(Player* player, std::string const& body)
    {
        uint32 guid = player->GetGUID().GetCounter();
        // "<id>|<name>|<node>:<rank>,..."
        std::vector<std::string> parts = Loom::Split(body, '|');
        if (parts.size() < 3)
        {
            SendCastResult(player, false);
            return;
        }
        uint32 loadoutId = uint32(strtoul(parts[0].c_str(), nullptr, 10));
        std::string name = Sanitize(parts[1]);
        std::unordered_map<uint32, uint32> ranks = ParseRanks(parts[2]);

        uint64 lifetime = Loom::Economy::Get(guid).lifetime;     // account wallet
        uint64 committed = ProposedCommitted(player, ranks);
        if (!ValidateBuild(ranks, player->getClassMask()) || committed > lifetime)
        {
            // Diagnostic: say WHY the apply was refused so in-game "apply does
            // not save" reports are attributable straight from the worldserver log.
            LOG_WARN("module", "mod-loom: skilltree UPDATE rejected for {} ({} nodes) — {} (committed {} vs lifetime {}).",
                     player->GetName(), uint32(ranks.size()),
                     ValidateBuild(ranks, player->getClassMask()) ? "over budget" : "build validation failed",
                     committed, lifetime);
            SendCastResult(player, false);
            return;
        }

        std::unordered_map<uint32, uint32> accSub, classSub;
        SplitBuild(ranks, accSub, classSub);

        // ensure the loadout row exists (create on first update if needed)
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_skilltree_loadouts "
            "(guid, loadout_id, name, is_active) VALUES ({}, {}, '{}', 1) "
            "ON DUPLICATE KEY UPDATE name = VALUES(name)",
            guid, loadoutId, name);
        CharacterDatabase.Execute(
            "UPDATE character_loom_skilltree_loadouts SET is_active = "
            "IF(loadout_id = {}, 1, 0) WHERE guid = {}", loadoutId, guid);
        // Defense-in-depth vs the cross-tree wipe: each Persist* below does a
        // DELETE-all-then-insert on its layer. A submission carrying only ONE
        // layer (the other map empty) would otherwise WIPE the unsent layer.
        // Skip the empty layer here. Fully CLEARING one layer must go through the
        // Reset path (OnResetSkillTree), NOT an empty Apply.
        if (!accSub.empty())
            PersistAccountWorldsoul(player->GetSession()->GetAccountId(), accSub);  // shared tree-0
        else
            LOG_WARN("module", "mod-loom: skilltree apply skipped empty worldsoul layer for {} — use Reset to clear a tree", player->GetName());
        if (!classSub.empty())
            PersistRanks(guid, loadoutId, classSub);                                // per-char class
        else
            LOG_WARN("module", "mod-loom: skilltree apply skipped empty class layer for {} — use Reset to clear a tree", player->GetName());
        ApplyBuildSpells(player, ranks);

        SendCastResult(player, true);
        SendCommitted(player, lifetime > committed ? lifetime - committed : 0,
                      committed);
        SendState(player);
    }

    void OnSelectLoadout(Player* player, std::string const& body)
    {
        uint32 loadoutId = uint32(strtoul(body.c_str(), nullptr, 10));
        // Shared body lives in Loom::SkillTree::SelectLoadout (LoomMisc's CS 23
        // spec dropdown routes through it too). On a bad id just re-push the
        // authoritative panel state.
        if (!Loom::SkillTree::SelectLoadout(player, loadoutId))
            SendState(player);
    }

    void OnDeleteLoadout(Player* player, std::string const& body)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 loadoutId = uint32(strtoul(body.c_str(), nullptr, 10));
        CharacterDatabase.Execute(
            "DELETE FROM character_loom_skilltree_loadouts WHERE guid = {} AND "
            "loadout_id = {}", guid, loadoutId);
        CharacterDatabase.Execute(
            "DELETE FROM character_loom_skilltree_ranks WHERE guid = {} AND "
            "loadout_id = {}", guid, loadoutId);
        SendState(player);
    }

    // Rename a reserved spec slot. Body: "<slot 1-5>|<name>". Touches ONLY the
    // name column of that slot's loadout row — the build (per-char class ranks +
    // the shared account-wide Worldsoul tree-0) and the active selection are
    // untouched, so this can never disturb the persistence contract. Re-pushes the
    // authoritative panel via SendState (SS SEND_LOADOUTS) — no new SS opcode.
    void OnRenameSpec(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        std::vector<std::string> parts = Loom::Split(body, '|');
        if (parts.size() < 2)
        {
            SendState(player);
            return;
        }
        uint32 slot = uint32(strtoul(parts[0].c_str(), nullptr, 10));
        std::string name = Sanitize(parts[1]);
        if (slot < 1 || slot > kReservedSpecSlots)
        {
            SendState(player);            // out-of-range slot: just re-sync
            return;
        }

        // Make sure the reserved row exists before renaming (covers a char that
        // predates the seed), then set just its name.
        EnsureReservedSpecs(guid);
        CharacterDatabase.DirectExecute(
            "UPDATE character_loom_skilltree_loadouts SET name = '{}' "
            "WHERE guid = {} AND loadout_id = {}", name, guid, slot);
        SendState(player);
    }

    void OnResetTree(Player* player, std::string const& /*body*/)
    {
        uint32 guid = player->GetGUID().GetCounter();
        uint32 acct = player->GetSession()->GetAccountId();
        std::vector<Loadout> los = LoadLoadouts(guid);
        Loadout const* active = ActiveOf(los);

        // Class reset (per-character): keep permanent class nodes in the active loadout.
        std::unordered_map<uint32, uint32> keptClass;
        if (active)
        {
            for (auto const& kv : active->ranks)   // class-only after LoadLoadouts filter
            {
                auto it = g_nodes.find(kv.first);
                if (it != g_nodes.end() && it->second.permanent)
                    keptClass[kv.first] = kv.second;
            }
            PersistRanks(guid, active->id, keptClass);
        }

        // Worldsoul tree-0 reset is ACCOUNT-WIDE (shared) — keep permanent tree-0 nodes.
        std::unordered_map<uint32, uint32> keptAcc;
        for (auto const& kv : LoadAccountWorldsoul(acct))
        {
            auto it = g_nodes.find(kv.first);
            if (it != g_nodes.end() && it->second.permanent)
                keptAcc[kv.first] = kv.second;
        }
        PersistAccountWorldsoul(acct, keptAcc);

        // Re-apply the kept merged build (shared tree-0 + kept class).
        std::unordered_map<uint32, uint32> merged = keptClass;
        for (auto const& kv : keptAcc)
            merged[kv.first] = kv.second;
        ApplyBuildSpells(player, merged);
        SendState(player);
    }
}

// ── exported entry point (LoomSkillTree.h) ───────────────────────────────────
// Activate `loadoutId` and apply its build spells. Shared by the panel's
// CS REQUEST_LOADOUT_SELECT handler above and LoomMisc's CS 23 spec dropdown.
bool Loom::SkillTree::SelectLoadout(Player* player, uint32 loadoutId)
{
    if (!g_enabled || !player)
        return false;
    uint32 guid = player->GetGUID().GetCounter();
    if (!CharacterDatabase.Query(
            "SELECT 1 FROM character_loom_skilltree_loadouts WHERE guid = {} AND "
            "loadout_id = {}", guid, loadoutId))
        return false;   // unknown loadout for this character

    CharacterDatabase.Execute(
        "UPDATE character_loom_skilltree_loadouts SET is_active = "
        "IF(loadout_id = {}, 1, 0) WHERE guid = {}", loadoutId, guid);

    std::vector<Loadout> los = LoadLoadouts(guid);
    OverlayAccountWorldsoul(los, LoadAccountWorldsoul(player->GetSession()->GetAccountId()));
    for (Loadout const& l : los)
        if (l.id == loadoutId)
            ApplyBuildSpells(player, l.ranks);   // shared tree-0 + this loadout's class
    SendState(player);
    return true;
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomSkillTreePlayerScript : public PlayerScript
{
public:
    LoomSkillTreePlayerScript() : PlayerScript("LoomSkillTreePlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        uint32 acct = player->GetSession()->GetAccountId();
        // Guarantee the five reserved spec slots (loadout_id 1..5) exist for this
        // character so the spec dropdown is always fully populated and switchable.
        EnsureReservedSpecs(player->GetGUID().GetCounter());
        std::vector<Loadout> los = LoadLoadouts(player->GetGUID().GetCounter());
        auto acc = LoadAccountWorldsoul(acct);
        OverlayAccountWorldsoul(los, acc);
        Loadout const* active = ActiveOf(los);
        // Apply the active build (shared tree-0 + class) — or just tree-0 if no loadout.
        ApplyBuildSpells(player, active ? active->ranks : acc);
    }
};

class LoomSkillTreeWorldScript : public WorldScript
{
public:
    LoomSkillTreeWorldScript() : WorldScript("LoomSkillTreeWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.SkillTree.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        if (!g_enabled)
        {
            LOG_INFO("module", "mod-loom: skill tree DISABLED.");
            return;
        }
        LoadNodeData();
        // Re-push panel state whenever embers change (earn/bank) so the Worldsoul
        // "Rune Embers" label + progress bar stay live without relog.
        Loom::Economy::SetWalletChangedHook([](Player* p) { if (p) SendState(p); });
        Loom::RegisterHandler(Loom::CS::REQUEST_LOADOUTS, OnRequestLoadouts);
        Loom::RegisterHandler(Loom::CS::REQUEST_CREATE_LOADOUT, OnCreateLoadout);
        Loom::RegisterHandler(Loom::CS::REQUEST_LOADOUT_UPDATE, OnUpdateLoadout);
        Loom::RegisterHandler(Loom::CS::REQUEST_LOADOUT_SELECT, OnSelectLoadout);
        Loom::RegisterHandler(Loom::CS::REQUEST_LOADOUT_DELETE, OnDeleteLoadout);
        Loom::RegisterHandler(Loom::CS::REQUEST_RESET_TALENT_TREE, OnResetTree);
        Loom::RegisterHandler(Loom::CS::REQUEST_RENAME_SPEC, OnRenameSpec);
    }
};

void AddSC_loom_skilltree()
{
    new LoomSkillTreePlayerScript();
    new LoomSkillTreeWorldScript();
}

// Exported for the Perks/SkillTree spell-ownership arbitration. Returns true if `spell`
// is a node spell that the SKILL TREE owns (and the tree is enabled). LoomPerks
// forward-declares this and SKIPS removeSpell() for any spell the tree owns, so the two
// systems can run concurrently without stripping each other's shared 200xxx-band spells
// on login. Mirrors LoomPerks_OwnsSpell (the symmetric guard in LoomPerks.cpp).
bool LoomSkillTree_OwnsSpell(uint32 spell)
{
    return g_enabled && g_allSpells.count(spell) != 0;
}
