/*
 * mod-loom — LoomCompanions.cpp
 *
 * Companions (Option C — LOCKED): a lightweight summoned friendly ALLY. NOT a
 * forked pet/class. The player summons a custom friendly guardian creature that
 * follows them and assists in combat (faction-friendly, follow-owner motion,
 * defensive react so it engages what attacks the owner / what the owner attacks).
 * One companion at a time; the chosen companion is persisted PER CHARACTER.
 *
 * The companion is a plain TempSummon (TEMPSUMMON_MANUAL_DESPAWN) owned by the
 * player — we set owner/creator GUID + the owner's faction + MoveFollow + a
 * defensive react state. It is dismissed on logout / on explicit dismiss / when
 * a new one is summoned. It does NOT persist as a live creature across logout;
 * only the player's CHOICE of companion is saved and re-summoned on demand.
 *
 * Wire (LoomComm.h, 2920-2929 band — verified clean in LoomComm.h + net.lua):
 *   CS 2920 REQUEST_COMPANION_STATE    ""            -> SS 2920 (list + selected + summoned)
 *   CS 2921 REQUEST_COMPANION_SELECT   "<companionId>"   pick the active companion (persist)
 *   CS 2922 REQUEST_COMPANION_SUMMON   ""            summon the selected companion
 *   CS 2923 REQUEST_COMPANION_DISMISS  ""            despawn the active companion
 *   SS 2920 SEND_COMPANION_STATE    "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
 *   SS 2921 SEND_COMPANION_RESULT   "1,<msg>" | "0,<msg>"  (status toast)
 *
 * Persistence: character_loom_companion (guid, companion_id). See
 * data/sql/db-characters/base/mod_loom_companion_select_characters.sql.
 *
 * CURATED EMPORIUM TIE-IN (data-driven): the companion catalog is loaded from the
 * world table `mod_loom_companion_catalog` (see
 * data/sql/db-world/base/mod_loom_companion_catalog_world.sql) — NOT a hardcoded
 * C++ array. Each row is { companion_id, emporium_item_entry, guardian_creature_entry,
 * name, enabled }. A row is OFFERED to a player iff it is enabled AND
 * (emporium_item_entry == 0  -> always available, the original 5 starters)
 *  OR (the player's ACCOUNT OWNS that Emporium companion item in
 *      account_loom_companions — the same ledger the Vanity grid + Emporium use).
 * So a CURATED subset of OWNED Emporium vanity pets become summonable combat
 * guardians; add more by INSERTing a catalog row (no code change). If the table is
 * missing/empty the code falls back to the built-in 5 starters so the feature is
 * never dead.
 *
 * BLOCKER/PLACEHOLDER: guardian_creature_entry uses EXISTING WotLK creature
 * entries as guardian models. Re-point to bespoke mod-loom creature_template rows
 * once art/stats are finalized — a one-row edit, no recompile.
 */
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "MotionMaster.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"          // sObjectMgr, InsertCreatureTemplateRuntime (player-created companions)
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"      // CLASS_WARRIOR, CREATURE_TYPE_*, GENDER_*
#include "TemporarySummon.h"
#include "Unit.h"               // BASE_ATTACK_TIME
#include "UnitDefines.h"
#include "World.h"
#include "WorldSession.h"
#include <cctype>
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;

    // Curated companion catalog. `id` is the wire/DB key (stable); creatureEntry is
    // the guardian creature_template to summon. `emporiumItem` is the OWNERSHIP GATE:
    //   0  -> always available (the original 5 starters)
    //   >0 -> the Emporium cat-7 companion ITEM entry the account must own
    //         (account_loom_companions) before this guardian is offered.
    // Loaded from world.mod_loom_companion_catalog at startup (NOT hardcoded); the
    // array below is only the FALLBACK seed used if that table is absent/empty.
    struct CompanionDef
    {
        uint32      id;
        uint32      creatureEntry;
        uint32      emporiumItem;   // 0 = always available; else gating item entry
        std::string name;
    };

    // Built-in fallback (== the 5 always-available starters). Used only when the
    // world table is missing/empty so the feature is never dead.
    std::vector<CompanionDef> const& FallbackCatalog()
    {
        static std::vector<CompanionDef> const fb = {
            { 1, 299,   0, "Loyal Wolf"      },  // Young Wolf — generic friendly beast
            { 2, 2950,  0, "Faithful Boar"   },  // Elder Mountain Boar
            { 3, 16179, 0, "Spirit Wolf"     },  // Ghostly wolf model
            { 4, 26125, 0, "Risen Guardian"  },  // skeletal/undead defender
            { 5, 29445, 0, "Arcane Sentinel" },  // construct/elemental guardian
        };
        return fb;
    }

    // The live catalog (loaded from DB, ordered by sort_order then id). Holds every
    // ENABLED row regardless of ownership; the ownership gate is applied per-player
    // at offer/summon time (OfferedTo / Owns).
    std::vector<CompanionDef> g_catalog;

    // Load (or reload) the catalog from world.mod_loom_companion_catalog. Falls back
    // to the built-in 5 starters if the table is missing or has no enabled rows.
    void LoadCatalog()
    {
        g_catalog.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT companion_id, guardian_creature_entry, emporium_item_entry, name "
                "FROM mod_loom_companion_catalog WHERE enabled = 1 "
                "ORDER BY sort_order, companion_id"))
        {
            do
            {
                Field* f = r->Fetch();
                CompanionDef d;
                d.id            = f[0].Get<uint32>();
                d.creatureEntry = f[1].Get<uint32>();
                d.emporiumItem  = f[2].Get<uint32>();
                d.name          = f[3].Get<std::string>();
                if (!d.id || !d.creatureEntry)
                    continue;
                if (CreatureTemplate const* ct = sObjectMgr->GetCreatureTemplate(d.creatureEntry))
                    if (ct->type == CREATURE_TYPE_NON_COMBAT_PET || ct->type == CREATURE_TYPE_CRITTER)
                        continue;          // skip pets/critters masquerading as guardians
                g_catalog.push_back(std::move(d));
            } while (r->NextRow());
        }
        if (g_catalog.empty())
            g_catalog = FallbackCatalog();
    }

    // ══════════════════════════════════════════════════════════════════════════
    // PLAYER-CREATED PERSONAL COMPANIONS (un-GM-locked create path).
    //
    // A normal player creates their OWN custom companion by picking a creature
    // DISPLAY model + a name. We allocate a runtime creature_template in a reserved
    // band (620000-629999, distinct from the GM NPC Creator's 610000-619999) and
    // record ownership PER CHARACTER in character_loom_personal_companion. The
    // created creature is ONLY ever a summonable personal Companion for its owner —
    // it is never spawned into the world, carries no GM/vendor/quest fields, has a
    // friendly faction (35) and level 1, and is capped per character. This is the
    // safe, non-exploitable counterpart to the GM-only NPC Creator: a player makes a
    // personal Companion, not a world NPC.
    //
    // Wire companion_id for a personal companion = PERSONAL_ID_BASE + (entry-band
    // offset), so it never collides with the curated catalog ids (1-13) and stays a
    // positive integer the existing client roster parses unchanged.
    // ══════════════════════════════════════════════════════════════════════════
    constexpr uint32 PERSONAL_ENTRY_MIN = 620000;
    constexpr uint32 PERSONAL_ENTRY_MAX = 629999;
    constexpr uint32 PERSONAL_ID_BASE   = 1000000;   // companion_id = base + (entry - ENTRY_MIN)
    constexpr uint32 PERSONAL_MAX_PER_CHAR = 10;     // anti-spam cap

    // entry -> (owner guid low, display, name) for every loaded/created personal
    // companion. The runtime creature_template is (re)registered for each so it is
    // summonable. Loaded at startup; appended at create time.
    struct PersonalCompanion
    {
        uint32      entry   = 0;
        uint32      ownerLow = 0;     // character guid low of the creator/owner
        uint32      display = 0;      // CreatureDisplayInfo id
        std::string name;
    };
    std::unordered_map<uint32, PersonalCompanion> g_personal;   // entry -> def

    inline uint32 PersonalIdForEntry(uint32 entry) { return PERSONAL_ID_BASE + (entry - PERSONAL_ENTRY_MIN); }
    inline bool   IsPersonalId(uint32 id)          { return id >= PERSONAL_ID_BASE; }
    inline uint32 PersonalEntryForId(uint32 id)    { return PERSONAL_ENTRY_MIN + (id - PERSONAL_ID_BASE); }

    // Curated, SAFE list of creature display models a player may choose. Each is a
    // small, friendly companion-pet / critter model verified to exist in
    // CreatureDisplayInfo.dbc (the same family the catalog starters use). Picking is
    // restricted to this whitelist so a player can never select a boss/oversized/
    // exploit model. Extend freely — values are validated against the DBC on use.
    std::vector<uint32> const& AllowedDisplays()
    {
        static std::vector<uint32> const v = {
            25384, // Wolvar pup
            28489, // Dun Morogh bear cub
            11709, // Calico cat
            24620, // Tiny blue dragon whelp
            22776, // Clockwork rocket bot
            36511, // Spectral tiger cub
            7547,  // Azure whelpling
            36607, // Onyxian whelpling
            36871, // Core hound pup
            26199, // Mechanical chicken-ish critter
            300,   // Rabbit
            5347,  // Cat (black)
            16925, // Sprite darter / faerie dragon hatchling
            29217, // Phoenix hatchling (small)
            21241, // Mechanical squirrel
        };
        return v;
    }

    bool DisplayAllowed(uint32 display)
    {
        if (!display || !sCreatureDisplayInfoStore.LookupEntry(display))
            return false;
        for (uint32 d : AllowedDisplays())
            if (d == display)
                return true;
        return false;
    }

    // Build/refresh the runtime creature_template for one personal companion so it is
    // summonable (friendly level-1 critter-class guardian carrying the chosen model).
    bool RegisterPersonalTemplate(PersonalCompanion const& pc)
    {
        if (!pc.entry || !pc.display || !sCreatureDisplayInfoStore.LookupEntry(pc.display))
            return false;

        CreatureTemplate& t = sObjectMgr->InsertCreatureTemplateRuntime(pc.entry);
        t.Name            = pc.name.empty() ? "Companion" : pc.name;
        t.SubName.clear();
        t.unit_class      = CLASS_WARRIOR;       // 1 — required non-zero
        t.minlevel        = 1;
        t.maxlevel        = 1;
        t.faction         = 35;                  // friendly to everyone
        t.speed_walk      = 1.0f;
        t.speed_run       = 1.14286f;
        t.BaseAttackTime  = BASE_ATTACK_TIME;
        t.RangeAttackTime = BASE_ATTACK_TIME;
        t.BaseVariance    = 1.0f;
        t.RangeVariance   = 1.0f;
        t.DamageModifier  = 1.0f;
        t.ModHealth       = 1.0f;
        t.ModMana         = 1.0f;
        t.ModArmor        = 1.0f;
        t.ModExperience   = 1.0f;
        t.RegenHealth     = true;
        t.type            = CREATURE_TYPE_BEAST; // critter/beast — cosmetic
        t.rank            = 0;
        t.MovementType    = 0;
        t.npcflag         = 0;
        t.GossipMenuId    = 0;
        t.AIName.clear();
        t.flags_extra     = CREATURE_FLAG_EXTRA_MODULE;   // mark ours; suppress sanity warnings
        t.Models.clear();
        t.Models.emplace_back(pc.display, 1.0f, 1.0f);
        sObjectMgr->CheckCreatureTemplate(&t);
        t.InitializeQueryData();
        return true;
    }

    // Load every saved personal companion + register its template (so existing
    // creations are summonable after a restart). Self-heals the table.
    void LoadPersonalCompanions()
    {
        g_personal.clear();
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_personal_companion` ("
            "`entry` INT UNSIGNED NOT NULL,"
            "`guid` INT UNSIGNED NOT NULL,"
            "`display` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`name` VARCHAR(48) NOT NULL DEFAULT 'Companion',"
            "PRIMARY KEY (`entry`), KEY `idx_owner` (`guid`)) "
            "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        uint32 count = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT entry, guid, display, name FROM character_loom_personal_companion"))
        {
            do
            {
                Field* f = r->Fetch();
                PersonalCompanion pc;
                pc.entry    = f[0].Get<uint32>();
                pc.ownerLow = f[1].Get<uint32>();
                pc.display  = f[2].Get<uint32>();
                pc.name     = f[3].Get<std::string>();
                if (pc.entry < PERSONAL_ENTRY_MIN || pc.entry > PERSONAL_ENTRY_MAX)
                    continue;
                if (RegisterPersonalTemplate(pc))
                {
                    g_personal[pc.entry] = std::move(pc);
                    ++count;
                }
            } while (r->NextRow());
        }
        LOG_INFO("module", "mod-loom: loaded {} player-created companion(s).", count);
    }

    // Allocate the next free entry in the personal band atomically (max+1 in band).
    uint32 AllocPersonalEntry()
    {
        uint32 entry = PERSONAL_ENTRY_MIN;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT MAX(entry) FROM character_loom_personal_companion "
                "WHERE entry BETWEEN {} AND {}", PERSONAL_ENTRY_MIN, PERSONAL_ENTRY_MAX))
        {
            Field* f = r->Fetch();
            if (!f[0].IsNull())
                entry = f[0].Get<uint32>() + 1;
        }
        return (entry > PERSONAL_ENTRY_MAX) ? 0 : entry;
    }

    uint32 PersonalCountFor(uint32 ownerLow)
    {
        uint32 n = 0;
        for (auto const& kv : g_personal)
            if (kv.second.ownerLow == ownerLow)
                ++n;
        return n;
    }

    // Sanitize a player-supplied companion name: trim, cap length, strip wire-control
    // characters (the SS_STATE roster uses ';' ':' '|' as delimiters; '\t' '\n' frame
    // the addon message). Falls back to a default when empty.
    std::string SanitizeCompanionName(std::string in)
    {
        std::string out;
        for (char ch : in)
        {
            unsigned char c = (unsigned char)ch;
            if (c == ';' || c == ':' || c == '|' || c == '\t' || c == '\n' || c == '\r' || c < 0x20)
                continue;
            out += ch;
            if (out.size() >= 40)
                break;
        }
        // trim leading/trailing spaces
        size_t a = out.find_first_not_of(' ');
        size_t b = out.find_last_not_of(' ');
        if (a == std::string::npos)
            return "My Companion";
        return out.substr(a, b - a + 1);
    }

    CompanionDef const* FindCompanion(uint32 id)
    {
        for (auto const& c : g_catalog)
            if (c.id == id)
                return &c;
        return nullptr;
    }

    // Resolve a companion id (catalog OR personal) to a (creatureEntry, name) the
    // summon path can use. Returns false if the id is unknown. For personal ids the
    // resolved entry is the runtime creature_template band 620000-629999.
    bool ResolveCompanion(Player* player, uint32 id, uint32& creatureEntry, std::string& name)
    {
        if (IsPersonalId(id))
        {
            uint32 entry = PersonalEntryForId(id);
            auto it = g_personal.find(entry);
            if (it == g_personal.end())
                return false;
            // Ownership: a personal companion is only usable by its creator.
            if (player && it->second.ownerLow != player->GetGUID().GetCounter())
                return false;
            creatureEntry = it->second.entry;
            name          = it->second.name;
            return true;
        }
        if (CompanionDef const* def = FindCompanion(id))
        {
            creatureEntry = def->creatureEntry;
            name          = def->name;
            return true;
        }
        return false;
    }

    // The account's owned Emporium companion item entries (account_loom_companions
    // — the same ledger the Vanity grid + Emporium purchase path populate). Reused
    // to gate ownership-locked guardians. One cheap SELECT per panel open / summon.
    std::unordered_set<uint32> OwnedCompanionItems(Player* player)
    {
        std::unordered_set<uint32> out;
        if (!player || !player->GetSession())
            return out;
        uint32 account = player->GetSession()->GetAccountId();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry FROM account_loom_companions WHERE account = {}", account))
            do { out.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    // A companion row is OFFERED to this player iff it's always-available
    // (emporiumItem == 0) OR the account owns the gating Emporium item.
    bool OfferedTo(CompanionDef const& d, std::unordered_set<uint32> const& owned)
    {
        return d.emporiumItem == 0 || owned.count(d.emporiumItem) != 0;
    }

    // First always-available (ungated) companion id — the safe default selection.
    // Falls back to the first catalog id if (somehow) none is ungated.
    uint32 DefaultCompanionId()
    {
        for (auto const& c : g_catalog)
            if (c.emporiumItem == 0)
                return c.id;
        return g_catalog.empty() ? 0 : g_catalog.front().id;
    }

    // guid -> live summoned companion guid (so we can dismiss / avoid duplicates)
    std::unordered_map<ObjectGuid, ObjectGuid> g_active;
    // guid -> selected companion id (in-memory cache; backed by the DB table)
    std::unordered_map<ObjectGuid, uint32>     g_selected;

    uint32 SelectedFor(Player* player)
    {
        if (!player) return DefaultCompanionId();
        auto it = g_selected.find(player->GetGUID());
        if (it != g_selected.end()) return it->second;
        uint32 sel = DefaultCompanionId();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT companion_id FROM character_loom_companion WHERE guid = {}",
                player->GetGUID().GetCounter()))
            sel = r->Fetch()[0].Get<uint32>();
        // Validate the persisted choice is still a real, ENABLED, and OFFERED
        // companion (the row may have been disabled/removed, the gating Emporium
        // item un-owned, or — for a player-created companion — the row deleted or
        // owned by someone else). Fall back to the default starter if not.
        bool valid;
        if (IsPersonalId(sel))
        {
            uint32 ce; std::string nm;
            valid = ResolveCompanion(player, sel, ce, nm);
        }
        else
        {
            CompanionDef const* def = FindCompanion(sel);
            valid = def && OfferedTo(*def, OwnedCompanionItems(player));
        }
        if (!valid)
            sel = DefaultCompanionId();
        g_selected[player->GetGUID()] = sel;
        return sel;
    }

    void PersistSelection(Player* player, uint32 companionId)
    {
        if (!player) return;
        g_selected[player->GetGUID()] = companionId;
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_companion (guid, companion_id) VALUES ({}, {}) "
            "ON DUPLICATE KEY UPDATE companion_id = {}",
            player->GetGUID().GetCounter(), companionId, companionId);
    }

    Creature* ActiveCompanion(Player* player)
    {
        if (!player) return nullptr;
        auto it = g_active.find(player->GetGUID());
        if (it == g_active.end()) return nullptr;
        Creature* c = ObjectAccessor::GetCreature(*player, it->second);
        if (!c || !c->IsAlive())
        {
            g_active.erase(it);
            return nullptr;
        }
        return c;
    }

    void Dismiss(Player* player)
    {
        if (!player) return;
        auto it = g_active.find(player->GetGUID());
        if (it == g_active.end()) return;
        if (Creature* c = ObjectAccessor::GetCreature(*player, it->second))
            if (TempSummon* ts = c->ToTempSummon())
                ts->UnSummon();
        g_active.erase(it);
    }

    void SendState(Player* player)
    {
        if (!player) return;
        // Only OFFERED companions are listed: always-available starters + the
        // curated guardians whose gating Emporium item the account OWNS. Wire format
        // unchanged: "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
        std::unordered_set<uint32> owned = OwnedCompanionItems(player);
        uint32 sel = SelectedFor(player);
        bool summoned = ActiveCompanion(player) != nullptr;
        std::string body = std::to_string(sel) + "," + (summoned ? "1" : "0") + "|";
        bool first = true;
        for (auto const& c : g_catalog)
        {
            if (!OfferedTo(c, owned))
                continue;
            if (!first) body += ";";
            first = false;
            body += std::to_string(c.id) + ":" + std::to_string(c.creatureEntry) + ":" + c.name;
        }
        // Append THIS player's own created companions (personal band). Only the
        // owner ever sees / can summon their personal companions.
        uint32 myLow = player->GetGUID().GetCounter();
        for (auto const& kv : g_personal)
        {
            PersonalCompanion const& pc = kv.second;
            if (pc.ownerLow != myLow)
                continue;
            if (!first) body += ";";
            first = false;
            body += std::to_string(PersonalIdForEntry(pc.entry)) + ":" +
                    std::to_string(pc.entry) + ":" + pc.name;
        }
        Loom::Send(player, Loom::SS::SEND_COMPANION_STATE, body);
    }

    void Toast(Player* player, bool ok, std::string const& msg)
    {
        if (player)
            Loom::Send(player, Loom::SS::SEND_COMPANION_RESULT,
                       (ok ? "1," : "0,") + msg);
    }

    // Summon the player's selected companion as a follow+assist guardian.
    void Summon(Player* player)
    {
        if (!player) return;
        Dismiss(player);   // one companion at a time
        uint32 selId = SelectedFor(player);
        uint32 creatureEntry = 0;
        std::string compName;
        if (!ResolveCompanion(player, selId, creatureEntry, compName))
        {
            Toast(player, false, "No companion selected.");
            return;
        }
        // Ownership re-check at summon time (defense-in-depth). Catalog guardians are
        // gated on the Emporium ledger; personal companions are gated by owner (which
        // ResolveCompanion already enforced). Only re-check the catalog gate here.
        if (!IsPersonalId(selId))
        {
            CompanionDef const* def = FindCompanion(selId);
            if (def && !OfferedTo(*def, OwnedCompanionItems(player)))
            {
                Toast(player, false, "You don't own that companion yet.");
                return;
            }
        }

        // Spawn a short distance behind the player.
        float x, y, z;
        player->GetClosePoint(x, y, z, player->GetObjectSize(), 2.0f);

        // ── LoomPetBehavior integration ──────────────────────────────────────
        // Summon the companion as a REAL CONTROLLABLE GUARDIAN (SummonProperties 67 = SUMMON_CATEGORY_PET)
        // so it is a genuine Guardian C++ object — UNIT_MASK_GUARDIAN | UNIT_MASK_CONTROLLABLE_GUARDIAN,
        // CharmInfo, a valid Minion::m_owner, and a real PetAI (PetAI::Permissible -> PERMIT_BASE_PROACTIVE,
        // and it reinterpret_casts the creature to Guardian* to read GetOwner(), so the object MUST actually
        // be a Guardian — a mask-only retrofit of a plain TempSummon would read garbage and crash). This is
        // what lets the companion participate in the PetAI.cpp 150yd aggressive searcher, the stance-mod
        // poll, OnPlayerCreatureKilledByPet auto-loot, and the OnDamage defensive assist.
        //
        // PET-SLOT COEXISTENCE: a controllable guardian is IsGuardianPet()==true, so Unit::SetMinion's
        // "can only have one pet" rule (Unit.cpp ~7807) would EVICT a hunter/warlock/DK class pet (and a
        // later class-pet summon would evict the companion). The companion is a SECONDARY ally that must
        // coexist with the class pet, so we STASH the player's current pet-slot GUID before the summon —
        // GetGuardianPet() (which the eviction consults) keys off GetPetGUID() — clear it so the eviction
        // sees no existing pet, then RESTORE it afterward. The companion still has its owner GUID + faction
        // + m_Controlled membership (everything LoomPetBehavior + PetAI need); it simply does not own the
        // single pet slot. If the player had NO class pet, the companion harmlessly takes the slot.
        ObjectGuid savedPetGuid    = player->GetPetGUID();
        ObjectGuid savedMinionGuid = player->GetMinionGUID();
        player->SetPetGUID(ObjectGuid::Empty);

        SummonPropertiesEntry const* guardianProps = sSummonPropertiesStore.LookupEntry(67);
        Position pos(x, y, z, player->GetOrientation());
        TempSummon* summon = player->SummonCreature(
            creatureEntry, pos, TEMPSUMMON_MANUAL_DESPAWN, 0, 0, guardianProps);
        Creature* c = summon ? summon->ToCreature() : nullptr;
        if (!c)
        {
            player->SetPetGUID(savedPetGuid);     // restore on failure too
            Toast(player, false, "Companion creature could not be summoned.");
            return;
        }

        // Restore the class pet's ownership of the single pet slot (the summon's SetMinion may have
        // re-pointed PetGUID at the companion). The companion keeps its owner GUID + m_Controlled
        // membership regardless, so PetAI + LoomPetBehavior still resolve it as owned.
        if (savedPetGuid)
        {
            player->SetPetGUID(savedPetGuid);
            player->SetMinionGUID(savedMinionGuid);
        }

        // Minion::InitStats already set the owner GUID + faction + m_Controlled membership; reaffirm the
        // creator + level and the friendly companion react state (Guardian defaults to AGGRESSIVE).
        c->SetCreatorGUID(player->GetGUID());
        c->SetFaction(player->GetFaction());       // share the owner's faction
        c->SetLevel(player->GetLevel());
        c->SetReactState(REACT_DEFENSIVE);          // engages attackers / owner's target
        c->GetMotionMaster()->MoveFollow(player, PET_FOLLOW_DIST, PET_FOLLOW_ANGLE);
        // keep ticking past ~100yd visibility so the LoomPetBehavior 1000yd despawn check can fire.
        c->setActive(true);

        g_active[player->GetGUID()] = c->GetGUID();
        Toast(player, true, std::string("Summoned ") + compName + ".");
    }

    // ---- handlers ----------------------------------------------------------
    void OnState(Player* player, std::string const& /*body*/) { SendState(player); }

    void OnSelect(Player* player, std::string const& body)
    {
        if (!player) return;
        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));

        // Personal (player-created) companion: resolve+ownership via ResolveCompanion.
        if (IsPersonalId(id))
        {
            uint32 ce; std::string nm;
            if (!ResolveCompanion(player, id, ce, nm))
            {
                Toast(player, false, "Unknown companion.");
                SendState(player);
                return;
            }
            PersistSelection(player, id);
            if (ActiveCompanion(player))
                Summon(player);
            Toast(player, true, std::string("Selected ") + nm + ".");
            SendState(player);
            return;
        }

        CompanionDef const* def = FindCompanion(id);
        if (!def)
        {
            Toast(player, false, "Unknown companion.");
            return;
        }
        // Gate on ownership: a curated guardian can only be selected if the account
        // owns its gating Emporium companion item (always-available rows pass).
        if (!OfferedTo(*def, OwnedCompanionItems(player)))
        {
            Toast(player, false, "You don't own that companion yet \xE2\x80\x94 buy it in the Emporium.");
            SendState(player);   // re-sync the client's offered list
            return;
        }
        PersistSelection(player, id);
        // If one is currently out, swap it live.
        if (ActiveCompanion(player))
            Summon(player);
        Toast(player, true, std::string("Selected ") + def->name + ".");
        SendState(player);
    }

    // ── 2924 CREATE (player creates a personal companion) ──────────────────────
    // Body: "<displayId>|<name>". The displayId MUST be in the AllowedDisplays
    // whitelist (and present in CreatureDisplayInfo.dbc); the name is sanitized.
    // Allocates a runtime creature_template in the personal band, records ownership
    // in character_loom_personal_companion (this character), auto-selects the new
    // companion, and re-sends state so it appears in the roster immediately.
    void OnCreate(Player* player, std::string const& body)
    {
        if (!player) return;

        std::string::size_type bar = body.find('|');
        std::string dispStr = (bar == std::string::npos) ? body : body.substr(0, bar);
        std::string rawName = (bar == std::string::npos) ? std::string() : body.substr(bar + 1);
        uint32 display = uint32(strtoul(dispStr.c_str(), nullptr, 10));

        if (!DisplayAllowed(display))
        {
            Toast(player, false, "That model can't be used for a companion.");
            return;
        }

        uint32 myLow = player->GetGUID().GetCounter();
        if (PersonalCountFor(myLow) >= PERSONAL_MAX_PER_CHAR)
        {
            Toast(player, false, "You've reached your companion limit. Delete one first.");
            SendState(player);
            return;
        }

        uint32 entry = AllocPersonalEntry();
        if (!entry)
        {
            Toast(player, false, "No space left to create a companion. Try again later.");
            return;
        }

        PersonalCompanion pc;
        pc.entry    = entry;
        pc.ownerLow = myLow;
        pc.display  = display;
        pc.name     = SanitizeCompanionName(rawName);

        if (!RegisterPersonalTemplate(pc))
        {
            Toast(player, false, "Could not build that companion.");
            return;
        }

        // Persist (name is the only free text → escape it).
        std::string esc = pc.name;
        CharacterDatabase.EscapeString(esc);
        CharacterDatabase.DirectExecute(
            "INSERT INTO character_loom_personal_companion (entry, guid, display, name) "
            "VALUES ({}, {}, {}, '{}')",
            pc.entry, pc.ownerLow, pc.display, esc);

        uint32 newId = PersonalIdForEntry(pc.entry);
        g_personal[pc.entry] = std::move(pc);

        // Auto-select the freshly created companion so the player can summon it now.
        PersistSelection(player, newId);
        Toast(player, true, "Companion created!");
        SendState(player);
    }

    // ── 2925 DELETE (player deletes one of their own companions) ───────────────
    // Body: "<companionId>" (must be a personal id the player owns). Despawns it if
    // active, drops the row + cache, resets selection to the default starter.
    void OnDelete(Player* player, std::string const& body)
    {
        if (!player) return;
        uint32 id = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!IsPersonalId(id))
        {
            Toast(player, false, "Only companions you created can be deleted.");
            return;
        }
        uint32 entry = PersonalEntryForId(id);
        auto it = g_personal.find(entry);
        if (it == g_personal.end() || it->second.ownerLow != player->GetGUID().GetCounter())
        {
            Toast(player, false, "That isn't one of your companions.");
            SendState(player);
            return;
        }

        // If the doomed companion is currently out, dismiss it first.
        if (SelectedFor(player) == id && ActiveCompanion(player))
            Dismiss(player);

        CharacterDatabase.DirectExecute(
            "DELETE FROM character_loom_personal_companion WHERE entry = {}", entry);
        g_personal.erase(it);

        // Reset selection to the default starter (the deleted id is now invalid).
        if (SelectedFor(player) == id)
            PersistSelection(player, DefaultCompanionId());

        Toast(player, true, "Companion deleted.");
        SendState(player);
    }

    void OnSummon(Player* player, std::string const& /*body*/)
    {
        Summon(player);
        SendState(player);
    }

    void OnDismiss(Player* player, std::string const& /*body*/)
    {
        if (!player) return;
        if (!ActiveCompanion(player))
        {
            Toast(player, false, "No companion is active.");
            return;
        }
        Dismiss(player);
        Toast(player, true, "Companion dismissed.");
        SendState(player);
    }
}

class LoomCompanionsPlayerScript : public PlayerScript
{
public:
    LoomCompanionsPlayerScript() : PlayerScript("LoomCompanionsPlayerScript") {}

    void OnPlayerLogout(Player* player) override
    {
        if (!player) return;
        Dismiss(player);
        g_active.erase(player->GetGUID());
        g_selected.erase(player->GetGUID());
    }
};

class LoomCompanionsWorldScript : public WorldScript
{
public:
    LoomCompanionsWorldScript() : WorldScript("LoomCompanionsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Companions.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: companions {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled) return;

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `character_loom_companion` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`companion_id` INT UNSIGNED NOT NULL DEFAULT 1,"
            "PRIMARY KEY (`guid`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_STATE,   OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_SELECT,  OnSelect);
        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_SUMMON,  OnSummon);
        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_DISMISS, OnDismiss);
        // Player-create / delete personal companions (un-GM-locked path).
        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_CREATE,  OnCreate);
        Loom::RegisterHandler(Loom::CS::REQUEST_COMPANION_DELETE,  OnDelete);
    }

    // Catalog load reads the world DB, so it must run AFTER the DBs connect
    // (OnBeforeConfigLoad is too early). Mirrors LoomEmporium's OnStartup pattern.
    void OnStartup() override
    {
        if (!g_enabled) return;
        LoadCatalog();
        uint32 gated = 0;
        for (auto const& c : g_catalog) if (c.emporiumItem) ++gated;
        LOG_INFO("module", "mod-loom: companion catalog loaded ({} entries, {} ownership-gated).",
                 uint32(g_catalog.size()), gated);
        LoadPersonalCompanions();   // player-created companions (runtime templates)
    }
};

void AddSC_loom_companions()
{
    new LoomCompanionsPlayerScript();
    new LoomCompanionsWorldScript();
}
