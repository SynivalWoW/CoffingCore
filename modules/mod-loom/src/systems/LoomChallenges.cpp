/*
 * mod-loom — LoomChallenges.cpp   (see LoomChallenges.h)
 *
 * Challenges (iron-man style rule sets) + custom Trials backend for the
 * Ascension ChallengesUI shim (!LoomAscensionShim/challenges.lua). v1 gameplay
 * enforcement is persistence + flags: active challenges are listed/persisted
 * across relogs, best level reached while active is tracked, and a completion
 * is counted on reaching Loom.Challenges.CompleteLevel. The rule sets
 * themselves (no-AH, white-gear-only, ...) are honor-system in v1.
 *
 * Wire formats (must match challenges.lua exactly):
 *   SS 2800 SEND_CHALLENGES_LIST        "<id>,<name>,<groupId>,<active 0|1>,<completions>;..."
 *   SS 2801 SEND_CHALLENGE_RESULT       "1" | "0,<reason>"   — client registers NO handler
 *           for this opcode, so every start/stop is followed by a fresh 2800 push (the only
 *           client refresh path); failures are also surfaced via system chat.
 *   SS 2803 SEND_CHALLENGE_COMPLETIONS  "<id>:<count>:<bestLevel>;..."
 *   SS 2810 SEND_TRIALS_LIST            "<id>,<name>,<owned 0|1>,<active 0|1>,<rating>;..."
 *           (rating may be negative; owned/active are per-requester)
 *   SS 2811 SEND_TRIAL_RESULT           "1" | "0,<reason>"   — client registers NO handler;
 *           every trial mutation is followed by a fresh 2810 push.
 */
#include "LoomChallenges.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool   g_enabled          = true;
    uint32 g_completeLevel    = 80;   // reaching this level while a challenge is active counts a completion
    uint32 g_maxStartLevel    = 0;    // 0 = a challenge may be started at any level
    uint32 g_maxTrialsPerOwner = 20;
    uint32 g_maxTrialBody     = 4000;

    // ── catalog (world.mod_loom_challenges), loaded lazily ────────────────────
    struct ChallengeDef
    {
        uint32      id      = 0;
        std::string name;
        uint32      groupId = 0;
    };
    std::vector<ChallengeDef> g_catalog;
    bool                      g_catalogLoaded = false;

    // ── per-character live state (loaded on login) ────────────────────────────
    struct Completion { uint32 count = 0; uint32 bestLevel = 0; };

    std::unordered_map<uint32, std::unordered_set<uint32>>                 g_active;      // guid -> active challenge ids
    std::unordered_map<uint32, std::unordered_map<uint32, Completion>>     g_completions; // guid -> challenge -> completion
    std::unordered_map<uint32, uint32>                                     g_activeTrial; // guid -> trial id (0 = none)

    // ── helpers ────────────────────────────────────────────────────────────────
    void Sanitize(std::string& s)
    {
        // protect the wire framing: list bodies are split on , ; | and tabs
        for (char& c : s)
            if (c == ',' || c == ';' || c == '|' || c == '\t' || c == '\n' || c == '\r')
                c = ' ';
    }

    void Trim(std::string& s)
    {
        size_t a = s.find_first_not_of(' ');
        if (a == std::string::npos) { s.clear(); return; }
        size_t b = s.find_last_not_of(' ');
        s = s.substr(a, b - a + 1);
    }

    void SysMsg(Player* player, std::string const& msg)
    {
        if (player && player->GetSession())
            ChatHandler(player->GetSession()).SendSysMessage(msg);
    }

    // ── catalog load ──────────────────────────────────────────────────────────
    void EnsureCatalog()
    {
        if (g_catalogLoaded)
            return;
        g_catalogLoaded = true;   // attempt once; an empty table simply yields an empty list
        g_catalog.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT id, name, group_id FROM mod_loom_challenges ORDER BY id"))
        {
            do
            {
                Field* f = r->Fetch();
                ChallengeDef d;
                d.id      = f[0].Get<uint32>();
                d.name    = f[1].Get<std::string>();
                d.groupId = f[2].Get<uint32>();
                Sanitize(d.name);
                g_catalog.push_back(d);
            } while (r->NextRow());
        }
        LOG_INFO("module", "mod-loom: challenges catalog loaded ({} entries).", uint32(g_catalog.size()));
    }

    ChallengeDef const* FindChallenge(uint32 id)
    {
        for (ChallengeDef const& d : g_catalog)
            if (d.id == id)
                return &d;
        return nullptr;
    }

    // ── persistence ────────────────────────────────────────────────────────────
    void LoadCharacter(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();

        auto& act = g_active[guid];
        act.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT challenge_id FROM character_loom_challenges_active WHERE guid = {}", guid))
        {
            do
                act.insert(r->Fetch()[0].Get<uint32>());
            while (r->NextRow());
        }

        auto& comps = g_completions[guid];
        comps.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT challenge_id, `count`, best_level FROM character_loom_challenge_completions WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                Completion c;
                c.count     = f[1].Get<uint32>();
                c.bestLevel = f[2].Get<uint32>();
                comps[f[0].Get<uint32>()] = c;
            } while (r->NextRow());
        }

        g_activeTrial[guid] = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT trial_id FROM character_loom_trial_active WHERE guid = {}", guid))
            g_activeTrial[guid] = r->Fetch()[0].Get<uint32>();
    }

    void EnsureLoaded(Player* player)
    {
        if (g_activeTrial.find(player->GetGUID().GetCounter()) == g_activeTrial.end())
            LoadCharacter(player);
    }

    void SaveCompletion(uint32 guid, uint32 challengeId, Completion const& c)
    {
        CharacterDatabase.Execute(
            "REPLACE INTO character_loom_challenge_completions (guid, challenge_id, `count`, best_level) "
            "VALUES ({}, {}, {}, {})",
            guid, challengeId, c.count, c.bestLevel);
    }

    void SaveActiveTrial(uint32 guid, uint32 trialId)
    {
        CharacterDatabase.DirectExecute(
            "REPLACE INTO character_loom_trial_active (guid, trial_id) VALUES ({}, {})", guid, trialId);
    }

    // ── outbound pushes ─────────────────────────────────────────────────────────
    // SS 2800: "<id>,<name>,<groupId>,<active 0|1>,<completions>;..."
    void PushChallenges(Player* player)
    {
        EnsureCatalog();
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        auto const& act   = g_active[guid];
        auto const& comps = g_completions[guid];

        std::string body;
        for (ChallengeDef const& d : g_catalog)
        {
            uint32 count = 0;
            auto it = comps.find(d.id);
            if (it != comps.end())
                count = it->second.count;
            body += std::to_string(d.id) + "," + d.name + "," + std::to_string(d.groupId) + "," +
                    (act.count(d.id) ? "1" : "0") + "," + std::to_string(count) + ";";
        }
        Loom::Send(player, Loom::SS::SEND_CHALLENGES_LIST, body);
    }

    // SS 2803: "<id>:<count>:<bestLevel>;..."
    void PushCompletions(Player* player)
    {
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        std::string body;
        for (auto const& kv : g_completions[guid])
            body += std::to_string(kv.first) + ":" + std::to_string(kv.second.count) + ":" +
                    std::to_string(kv.second.bestLevel) + ";";
        Loom::Send(player, Loom::SS::SEND_CHALLENGE_COMPLETIONS, body);
    }

    // SS 2810: "<id>,<name>,<owned 0|1>,<active 0|1>,<rating>;..."
    void PushTrials(Player* player)
    {
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        uint32 activeTrial = g_activeTrial[guid];

        std::string body;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT trial_id, owner_guid, name, rating FROM loom_trials ORDER BY trial_id"))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 trialId   = f[0].Get<uint32>();
                uint32 ownerGuid = f[1].Get<uint32>();
                std::string name = f[2].Get<std::string>();
                int32  rating    = f[3].Get<int32>();
                Sanitize(name);   // already sanitized on save; belt and braces
                body += std::to_string(trialId) + "," + name + "," +
                        (ownerGuid == guid ? "1" : "0") + "," +
                        (trialId == activeTrial ? "1" : "0") + "," +
                        std::to_string(rating) + ";";
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_TRIALS_LIST, body);
    }

    // Result helpers: the client has NO handlers for SS 2801/2811 (it refreshes
    // exclusively from the re-pushed list), so failures also go to system chat.
    void ChallengeResult(Player* player, bool ok, std::string const& reason = "")
    {
        Loom::Send(player, Loom::SS::SEND_CHALLENGE_RESULT, ok ? "1" : "0," + reason);
        if (!ok)
            SysMsg(player, "|cffff4444[Challenges]|r " + reason);
    }

    void TrialResult(Player* player, bool ok, std::string const& reason = "")
    {
        Loom::Send(player, Loom::SS::SEND_TRIAL_RESULT, ok ? "1" : "0," + reason);
        if (!ok)
            SysMsg(player, "|cffff4444[Trials]|r " + reason);
    }

    // ── challenge opcode handlers ───────────────────────────────────────────────
    void OnChallengesQuery(Player* player, std::string const&)
    {
        if (player)
            PushChallenges(player);
    }

    void OnCompletionsQuery(Player* player, std::string const&)
    {
        if (player)
            PushCompletions(player);
    }

    void OnChallengeStart(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureCatalog();
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        uint32 id   = uint32(strtoul(body.c_str(), nullptr, 10));

        ChallengeDef const* def = FindChallenge(id);
        if (!def)
        {
            ChallengeResult(player, false, "Unknown challenge.");
            return;
        }

        auto& act = g_active[guid];
        if (act.count(id))
        {
            ChallengeResult(player, false, "Challenge already active.");
            return;
        }
        if (g_maxStartLevel && player->GetLevel() > g_maxStartLevel)
        {
            ChallengeResult(player, false, "Challenges must be started at level " +
                                           std::to_string(g_maxStartLevel) + " or below.");
            return;
        }
        // Group exclusivity: at most one active challenge per group (group 0 = ungrouped).
        if (def->groupId)
            for (uint32 activeId : act)
                if (ChallengeDef const* other = FindChallenge(activeId))
                    if (other->groupId == def->groupId)
                    {
                        ChallengeResult(player, false, "Another challenge from this group is already active: " + other->name + ".");
                        return;
                    }

        act.insert(id);
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO character_loom_challenges_active (guid, challenge_id) VALUES ({}, {})", guid, id);

        // Seed the completions row so best_level tracking starts immediately.
        Completion& c = g_completions[guid][id];
        if (player->GetLevel() > c.bestLevel)
        {
            c.bestLevel = player->GetLevel();
            SaveCompletion(guid, id, c);
        }

        ChallengeResult(player, true);
        SysMsg(player, "|cff44ff44[Challenges]|r Challenge started: " + def->name + ".");
        PushChallenges(player);   // the only client refresh path for the active flag
    }

    void OnChallengeStop(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureCatalog();
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        uint32 id   = uint32(strtoul(body.c_str(), nullptr, 10));

        auto& act = g_active[guid];
        if (id == 0)
        {
            // "stop whatever is active"
            act.clear();
            CharacterDatabase.Execute("DELETE FROM character_loom_challenges_active WHERE guid = {}", guid);
            ChallengeResult(player, true);
        }
        else if (act.count(id))
        {
            act.erase(id);
            CharacterDatabase.Execute(
                "DELETE FROM character_loom_challenges_active WHERE guid = {} AND challenge_id = {}", guid, id);
            ChallengeResult(player, true);
        }
        else
        {
            ChallengeResult(player, false, "Challenge is not active.");
        }
        PushChallenges(player);   // always re-sync active flags after a stop attempt
    }

    // ── trial opcode handlers ───────────────────────────────────────────────────
    void OnTrialsQuery(Player* player, std::string const&)
    {
        if (player)
            PushTrials(player);
    }

    void OnTrialActivate(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 trialId = uint32(strtoul(body.c_str(), nullptr, 10));

        bool exists = false;
        if (trialId)
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT 1 FROM loom_trials WHERE trial_id = {}", trialId))
                exists = true;
        if (!exists)
        {
            TrialResult(player, false, "No such trial.");
            PushTrials(player);
            return;
        }

        g_activeTrial[guid] = trialId;
        SaveActiveTrial(guid, trialId);
        TrialResult(player, true);
        PushTrials(player);
    }

    void OnTrialDeactivate(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();
        // The UI calls DeactivateTrial() with no argument -> body "0": clear whatever is active.
        (void)body;
        g_activeTrial[guid] = 0;
        SaveActiveTrial(guid, 0);
        TrialResult(player, true);
        PushTrials(player);
    }

    void OnTrialSave(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid = player->GetGUID().GetCounter();

        // "<name>\t<body>" — exactly one tab separates the name from the opaque body
        // (the body itself may contain further tabs; keep them).
        size_t tab = body.find('\t');
        std::string name  = (tab == std::string::npos) ? body : body.substr(0, tab);
        std::string tbody = (tab == std::string::npos) ? ""   : body.substr(tab + 1);

        Sanitize(name);   // names travel in 2810 list bodies — must be delimiter-free
        Trim(name);
        if (name.size() > 64)
            name.resize(64);
        if (name.empty())
            name = "Trial";

        if (tbody.size() > g_maxTrialBody)
        {
            TrialResult(player, false, "Trial body too long (max " + std::to_string(g_maxTrialBody) + " characters).");
            PushTrials(player);
            return;
        }

        // The body is stored opaque (never echoed into wire list bodies) but must be SQL-safe.
        std::string escName = name;
        std::string escBody = tbody;
        CharacterDatabase.EscapeString(escName);
        CharacterDatabase.EscapeString(escBody);

        // Same owner + same name = update; otherwise create.
        uint32 existingId = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT trial_id FROM loom_trials WHERE owner_guid = {} AND name = '{}'", guid, escName))
            existingId = r->Fetch()[0].Get<uint32>();

        if (existingId)
        {
            CharacterDatabase.DirectExecute(
                "UPDATE loom_trials SET body = '{}' WHERE trial_id = {}", escBody, existingId);
        }
        else
        {
            uint32 owned = 0;
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT COUNT(*) FROM loom_trials WHERE owner_guid = {}", guid))
                owned = r->Fetch()[0].Get<uint32>();
            if (owned >= g_maxTrialsPerOwner)
            {
                TrialResult(player, false, "Trial limit reached (" + std::to_string(g_maxTrialsPerOwner) + ").");
                PushTrials(player);
                return;
            }
            CharacterDatabase.DirectExecute(
                "INSERT INTO loom_trials (owner_guid, name, body) VALUES ({}, '{}', '{}')",
                guid, escName, escBody);
        }

        TrialResult(player, true);
        PushTrials(player);
    }

    void OnTrialDelete(Player* player, std::string const& body)
    {
        if (!player)
            return;
        EnsureLoaded(player);
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 trialId = uint32(strtoul(body.c_str(), nullptr, 10));

        uint32 ownerGuid = 0;
        bool   exists    = false;
        if (trialId)
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT owner_guid FROM loom_trials WHERE trial_id = {}", trialId))
            {
                exists    = true;
                ownerGuid = r->Fetch()[0].Get<uint32>();
            }
        if (!exists)
        {
            TrialResult(player, false, "No such trial.");
            PushTrials(player);
            return;
        }

        bool isGM = player->GetSession() && player->GetSession()->GetSecurity() >= SEC_GAMEMASTER;
        if (ownerGuid != guid && !isGM)
        {
            TrialResult(player, false, "You do not own this trial.");
            PushTrials(player);
            return;
        }

        // The client re-queries 2810 immediately after sending the delete — apply
        // synchronously so the re-query never sees the dead row.
        CharacterDatabase.DirectExecute("DELETE FROM loom_trials WHERE trial_id = {}", trialId);
        CharacterDatabase.DirectExecute("DELETE FROM loom_trial_votes WHERE trial_id = {}", trialId);
        CharacterDatabase.DirectExecute(
            "UPDATE character_loom_trial_active SET trial_id = 0 WHERE trial_id = {}", trialId);
        for (auto& kv : g_activeTrial)
            if (kv.second == trialId)
                kv.second = 0;

        TrialResult(player, true);
        PushTrials(player);
    }

    void OnTrialRate(Player* player, std::string const& body)
    {
        if (!player || !player->GetSession())
            return;
        EnsureLoaded(player);
        uint32 guid    = player->GetGUID().GetCounter();
        uint32 account = player->GetSession()->GetAccountId();
        uint32 trialId = uint32(strtoul(body.c_str(), nullptr, 10));

        uint32 ownerGuid = 0;
        bool   exists    = false;
        if (trialId)
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT owner_guid FROM loom_trials WHERE trial_id = {}", trialId))
            {
                exists    = true;
                ownerGuid = r->Fetch()[0].Get<uint32>();
            }
        if (!exists)
        {
            TrialResult(player, false, "No such trial.");
            PushTrials(player);
            return;
        }
        if (ownerGuid == guid)
        {
            TrialResult(player, false, "You cannot rate your own trial.");
            PushTrials(player);
            return;
        }

        // Toggle-upvote with one-vote-per-account dedupe (the shim drops the up/down flags).
        bool hasVote = false;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT 1 FROM loom_trial_votes WHERE trial_id = {} AND account_id = {}", trialId, account))
            hasVote = true;

        if (hasVote)
        {
            CharacterDatabase.DirectExecute(
                "DELETE FROM loom_trial_votes WHERE trial_id = {} AND account_id = {}", trialId, account);
            CharacterDatabase.DirectExecute(
                "UPDATE loom_trials SET rating = rating - 1 WHERE trial_id = {}", trialId);
        }
        else
        {
            CharacterDatabase.DirectExecute(
                "INSERT INTO loom_trial_votes (trial_id, account_id) VALUES ({}, {})", trialId, account);
            CharacterDatabase.DirectExecute(
                "UPDATE loom_trials SET rating = rating + 1 WHERE trial_id = {}", trialId);
        }

        TrialResult(player, true);
        PushTrials(player);   // refresh the rating column
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomChallengesPlayerScript : public PlayerScript
{
public:
    LoomChallengesPlayerScript() : PlayerScript("LoomChallengesPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureCatalog();
        LoadCharacter(player);
        // No pushes here: the client queries 2800/2803/2810 itself at PLAYER_LOGIN.
    }

    void OnPlayerLevelChanged(Player* player, uint8 oldLevel) override
    {
        if (!g_enabled || !player)
            return;
        EnsureLoaded(player);
        uint32 guid     = player->GetGUID().GetCounter();
        uint32 newLevel = player->GetLevel();
        if (newLevel <= oldLevel)
            return;   // de-level (prestige/run reset) never counts progress

        auto it = g_active.find(guid);
        if (it == g_active.end() || it->second.empty())
            return;

        bool changed   = false;
        bool completed = false;
        for (uint32 id : it->second)
        {
            Completion& c = g_completions[guid][id];
            bool rowChanged = false;
            if (newLevel > c.bestLevel)
            {
                c.bestLevel = newLevel;
                rowChanged  = true;
            }
            if (newLevel >= g_completeLevel && oldLevel < g_completeLevel)
            {
                c.count    += 1;
                rowChanged  = true;
                completed   = true;
                if (ChallengeDef const* def = FindChallenge(id))
                    SysMsg(player, "|cff44ff44[Challenges]|r Challenge complete: " + def->name + "!");
            }
            if (rowChanged)
            {
                SaveCompletion(guid, id, c);
                changed = true;
            }
        }

        if (changed)
        {
            PushCompletions(player);     // 2803: the only completions refresh path
            if (completed)
                PushChallenges(player);  // 2800 carries the completions display count
        }
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        g_active.erase(guid);
        g_completions.erase(guid);
        g_activeTrial.erase(guid);
    }
};

class LoomChallengesWorldScript : public WorldScript
{
public:
    LoomChallengesWorldScript() : WorldScript("LoomChallengesWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Challenges.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: challenges {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        g_completeLevel     = sConfigMgr->GetOption<uint32>("Loom.Challenges.CompleteLevel", 80);
        g_maxStartLevel     = sConfigMgr->GetOption<uint32>("Loom.Challenges.MaxStartLevel", 0);
        g_maxTrialsPerOwner = sConfigMgr->GetOption<uint32>("Loom.Challenges.MaxTrialsPerOwner", 20);
        g_maxTrialBody      = sConfigMgr->GetOption<uint32>("Loom.Challenges.MaxTrialBody", 4000);

        Loom::RegisterHandler(Loom::CS::REQUEST_CHALLENGES_QUERY,      OnChallengesQuery);
        Loom::RegisterHandler(Loom::CS::REQUEST_CHALLENGE_START,       OnChallengeStart);
        Loom::RegisterHandler(Loom::CS::REQUEST_CHALLENGE_STOP,        OnChallengeStop);
        Loom::RegisterHandler(Loom::CS::REQUEST_CHALLENGE_COMPLETIONS, OnCompletionsQuery);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIALS_QUERY,          OnTrialsQuery);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIAL_ACTIVATE,        OnTrialActivate);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIAL_DEACTIVATE,      OnTrialDeactivate);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIAL_SAVE,            OnTrialSave);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIAL_DELETE,          OnTrialDelete);
        Loom::RegisterHandler(Loom::CS::REQUEST_TRIAL_RATE,            OnTrialRate);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureCatalog();
    }
};

void AddSC_loom_challenges()
{
    new LoomChallengesPlayerScript();
    new LoomChallengesWorldScript();
}
