--[[ CQAdmin — Data.lua  (schema v2)
     The ONE declarative command table the generic renderer consumes. Replaces all
     of AzerothAdmin's Create*Section() builders + FunctionInit.lua + Commands_*.lua.
     Stock command syntax mined from the on-disk AzerothAdmin copy
     (Interface\AddOns\AzerothAdmin\Commands\Commands_*.lua) and corrected to
     current AzerothCore 3.3.5 command names where the originals were stale
     (.npc del -> .npc delete, .explorecheat -> .cheat explore, .gear repair ->
     .repairitems, .lookup taxi -> .lookup taxinode, .morph reset -> .demorph,
     .character check bank -> .bank, .mod -> .modify).

     Shape:
       CQAdmin.categories = ordered list of
         { id, label, stock?, groups = { { group, commands }, ... } }
       each command row =
         { label, command, desc, sec?, destructive?, params?, template? }

     Field semantics:
       command       the dot-command verb. Rows WITHOUT params dispatch one-click.
       params        ordered list of parameter defs; rows WITH params open the
                     inline param form (ParamForm.lua) with one widget per param,
                     a LIVE assembled-command preview, and Execute / Cancel.
                     each param def = {
                       name     = "Amount",             -- widget label
                       type     = "text"|"number"|"dropdown",
                       default  = <prefill value>,       -- optional
                       min, max = <numeric bounds>,      -- number type only
                       options  = { "a", {text=,value=}, ... },  -- dropdown only
                       optional = true,                  -- may be left empty:
                                                         -- assembly stops there
                       hint     = "shown under the widget",
                     }
       template      optional assembly override: "$1".."$9" are substituted with
                     the param values (for quoted/infixed args, e.g.
                     '.send items $1 "$2" "$3" $4'). Without a template, values
                     are appended in order, space-separated, stopping at the
                     first empty optional.
       destructive   true -> confirm popup showing the EXACT final command text
                     + the current target before anything is sent.
       sec           required server security level: GM = SEC_GAMEMASTER(2),
                     ADMIN = SEC_ADMINISTRATOR(3), PLAYER = surfaced for testing.
                     Colour cue only - the server is the real authorizer.
       stock         category flag: stock categories render below the sidebar
                     divider; CQ categories render above it.
       command==""   renders as a disabled info card (the Torment placeholder).

     v1 'usesParam' rows have ALL been migrated to real param defs; the shared
     title-bar parameter box is gone (replaced by the command-search filter).
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

CQAdmin.defaultCategory = "cqadmins"
CQAdmin.SCHEMA_VERSION  = 2

-- ══════════════════════════════════════════════════════════════════════════════
--  CQ-ADMINS — the exclusive centerpiece (design doc §3)
-- ══════════════════════════════════════════════════════════════════════════════
local cqadmins = {
    id = "cqadmins", label = "CQ-Admins",
    groups = {

        { group = "Loot / Affixes / Enchants", commands = {
            { label="Set Rarity Tier", command=".loomloot settier", sec="GM",
              desc="Force a rarity tier onto an EQUIPPED item and reroll affixes via the natural-drop path. Slot default 15 (main-hand); target default self/selection.",
              params={
                { name="Tier", type="dropdown", default=1, options={
                    {text="0 - Normal",value=0}, {text="1 - Heroic",value=1},
                    {text="2 - Mythic",value=2}, {text="3 - Ascended",value=3},
                    {text="4 - Luminant",value=4}, {text="5 - Ramza's Luminant",value=5} } },
                { name="Slot",   type="number", default=15, min=0, max=18, optional=true, hint="equipment slot; 15 = main-hand" },
                { name="Player", type="text",   optional=true, hint="blank = self / selection" },
              } },
            { label="Learn All Mystic Enchants", command=".mystic learnall", sec="GM",
              desc="Learn every ACTIVE catalog Mystic (Spellloom) enchant for the current account; pushes a fresh known-list to the client." },
        }},

        { group = "Wardrobe / Collections", commands = {
            { label="Unlock All Appearances", command=".wardrobe unlockall", sec="GM",
              desc="Grant the ENTIRE transmog appearance catalog to the current account (alias of collectall); refreshes the client snapshot." },
            { label="Collect All (alias)", command=".wardrobe collectall", sec="GM",
              desc="Identical to .wardrobe unlockall - grants the full appearance catalog to the account." },
            { label="Count Appearances", command=".wardrobe count", sec="PLAYER",
              desc="Show collected/total appearances for this character. (Player-level; surfaced for testing.)" },
            { label="Clear Appearances", command=".wardrobe clear", destructive=true, sec="PLAYER",
              desc="Remove ALL of this character's transmog appearances. (Player-level; destructive to that char's collection.)" },
        }},

        { group = "Currencies / Prestige / Ascendance (CoA)", commands = {
            { label="Give Rune Embers", command=".loom give embers", sec="GM",
              desc="Grant Rune Embers currency to yourself. Honors the banking model (bank via /embers bank).",
              params={ { name="Amount", type="number", default=1000, min=1 } } },
            { label="Give CoA Points", command=".loom give points", sec="GM",
              desc="Grant Ascendance / Crucible-of-Ascendance (CoA) Points to yourself.",
              params={ { name="Amount", type="number", default=100, min=1 } } },
            { label="Set Prestige Rank", command=".loom prestige set", sec="GM",
              desc="Set the account prestige rank for the account owning a named character.",
              params={ { name="Character", type="text" }, { name="Rank", type="number", min=0 } } },
            { label="Prestige Status", command=".loom prestige status", sec="PLAYER",
              desc="Show prestige rank + hardcore unlock thresholds (HC1/HC2/HC3 prestige gates, HC4 dungeon-clear progress).",
              params={ { name="Character", type="text", optional=true, hint="blank = own account" } } },
            { label="Grant Hardcore (Torment)", command=".loom hardcore grant", sec="GM",
              desc="Grant a character's account hardcore (Torment) access up to a tier.",
              params={ { name="Character", type="text" },
                       { name="Tier", type="number", default=5, min=2, max=5, optional=true, hint="default 5 (all); clamped 2-5" } } },
            { label="Revoke Hardcore", command=".loom hardcore revoke", destructive=true, sec="GM",
              desc="Revoke the GM-granted hardcore access from a character's account.",
              params={ { name="Character", type="text" } } },
            { label="Void Storage Deposit", command=".void add", sec="GM",
              desc="Deposit an item into Spellloom (Void) Storage - the ONLY way items enter the v1 vault. Targets your open tab else tab 1.",
              params={ { name="Item ID", type="number", min=1 },
                       { name="Count", type="number", default=1, min=1, max=1000000, optional=true } } },
        }},

        { group = "Torment (Hardcore Tiers)", commands = {
            { label="(No direct commands - use Prestige/Hardcore)", command="", sec="PLAYER",
              desc="mod-torment has NO command script. Torment tiers are entered via an in-world aura/phase system gated on prestige (HC1-3) or dungeon clears (HC4). All Torment GM control is via '.loom hardcore grant/revoke' and '.loom prestige set/status' above. Shown here so admins map Torment to those verbs." },
        }},

        { group = "Tower of Souls", commands = {
            { label="Enter Tower", command=".tower enter", sec="PLAYER",
              desc="Teleport into the Tower of Souls. (Player-level; surfaced for testing. mod-loom's Manastorm .tower is disabled-by-default, so mod-tower-of-souls owns this verb.)" },
            { label="Start Waves", command=".tower start", sec="PLAYER", desc="Begin the endless-wave run." },
            { label="Status", command=".tower status", sec="PLAYER", desc="Report the current wave." },
            { label="Leave Tower", command=".tower leave", sec="PLAYER", desc="Exit the tower run." },
        }},

        { group = "Nemesis System", commands = {
            { label="Mark Nemesis", command=".nemesis mark", sec="GM",
              desc="Promote the selected creature into a nemesis at an optional rank.",
              params={ { name="Rank", type="number", optional=true, hint="blank = default rank" } } },
            { label="Reroll Affixes", command=".nemesis reroll", sec="GM", desc="Reroll the selected nemesis's affixes." },
            { label="Info (spawnId)", command=".nemesis info", sec="GM",
              desc="Dump rank/affixes/cooldowns for a spawn id.",
              params={ { name="Spawn ID", type="number", min=1 } } },
            { label="Debug (selected)", command=".nemesis debug", sec="GM", desc="Same as info but for the currently selected creature." },
            { label="List Active", command=".nemesis list", sec="GM", desc="List active nemeses." },
            { label="Clear (selected)", command=".nemesis clear", destructive=true, sec="GM", desc="Clear the selected nemesis." },
            { label="Map Clear", command=".nemesis mapclear", destructive=true, sec="GM", desc="Clear all nemeses on your current map." },
            { label="Clear All (server)", command=".nemesis clearall", destructive=true, sec="ADMIN", desc="Wipe EVERY nemesis server-wide. Destructive/global." },
            { label="Reload Config", command=".nemesis reload", sec="ADMIN", desc="Reload nemesis config." },
            { label="Addon Sync", command=".nemesis addon sync", sec="GM", desc="Push a nemesis bootstrap to the client addon." },
        }},

        { group = "World / Guild Village (Loom-GuildHub)", commands = {
            { label="Create Village", command=".gv create", sec="ADMIN",
              desc="Create a guild village (Loom-GuildHub) for a guild. Default = your own guild.",
              params={ { name="Guild ID", type="number", optional=true, hint="blank = your own guild" },
                       { name="Flags", type="text", optional=true, hint="e.g. ignorecap" } } },
            { label="Delete Village", command=".gv delete", destructive=true, sec="ADMIN",
              desc="Remove a village completely.",
              params={ { name="Guild ID", type="number", min=1 } } },
            { label="Reset Village", command=".gv reset", destructive=true, sec="ADMIN",
              desc="Wipe and reinstall the base layout.",
              params={ { name="Guild ID", type="number", min=1 } } },
            { label="Teleport To Village", command=".gv teleport", sec="ADMIN",
              desc="Teleport into the named guild's village (alias .gv tp).",
              params={ { name="Guild ID", type="number", min=1 } } },
            { label="List Villages", command=".gv list", sec="ADMIN",
              desc="List villages, 10 per page.",
              params={ { name="Page", type="number", default=1, min=1, optional=true } } },
            { label="Set Material", command=".gv set", sec="ADMIN",
              desc="Adjust a village's stored material quantity.",
              params={ { name="Guild ID", type="number", min=1 }, { name="Material", type="text" }, { name="Amount", type="number" } } },
            { label="Spawn Creature", command=".gv creature", sec="ADMIN",
              desc="Spawn a creature into the village layout at your position (persisted).",
              params={ { name="Entry", type="number", min=1 },
                       { name="Extra", type="text", optional=true, hint="MOVEMENTTYPE SPAWNDIST SPAWNTIMESECS" } } },
            { label="Spawn Object", command=".gv object", sec="ADMIN",
              desc="Spawn an object into the village layout at your position (persisted).",
              params={ { name="Entry", type="number", min=1 },
                       { name="Spawn Time (s)", type="number", optional=true } } },
            { label="Exp Creature", command=".gv excreature", sec="ADMIN",
              desc="Expansion-keyed, faction-aware creature spawn.",
              params={ { name="Exp Key", type="text" }, { name="Entry", type="number", min=1 },
                       { name="Faction", type="text" }, { name="Extra", type="text", optional=true } } },
            { label="Exp Object", command=".gv exobject", sec="ADMIN",
              desc="Expansion-keyed, faction-aware object spawn.",
              params={ { name="Exp Key", type="text" }, { name="Entry", type="number", min=1 },
                       { name="Faction", type="text" }, { name="Spawn Time (s)", type="number", optional=true } } },
            { label="GLevels: Info", command=".guildlevels info", sec="GM",
              desc="Show a guild's level/xp.",
              params={ { name="Guild", type="text", optional=true, hint="blank = your own guild" } } },
            { label="GLevels: Set Level", command=".guildlevels setlevel", sec="ADMIN",
              desc="Set guild level.", params={ { name="Level", type="number", min=1 } } },
            { label="GLevels: Set XP", command=".guildlevels setxp", sec="ADMIN",
              desc="Set guild xp.", params={ { name="XP", type="number", min=0 } } },
            { label="GLevels: Add XP", command=".guildlevels addxp", sec="ADMIN",
              desc="Add guild xp.", params={ { name="XP", type="number", min=1 } } },
            { label="GLevels: Reload", command=".guildlevels reload", sec="ADMIN", desc="Reload guild-levels config." },
            { label="ItemUpgrade: Reload", command=".item_upgrade reload", sec="ADMIN", desc="Reload item-upgrade config." },
            { label="ItemUpgrade: Lock", command=".item_upgrade lock", sec="ADMIN", desc="Toggle the upgrade lock. (.item_upgrade list is player-level.)" },
        }},

        { group = "Stock Staples (worth surfacing)", commands = {
            { label="Teleport Self", command=".tele", sec="GM",
              desc="Stock: teleport self to a named location.",
              params={ { name="Location", type="text", hint="e.g. stormwind" } } },
            { label="Teleport Player", command=".tele name", sec="GM",
              desc="Stock: teleport a player to a named location.",
              params={ { name="Player", type="text" }, { name="Location", type="text" } } },
            { label="Revive", command=".revive", sec="GM",
              desc="Stock: instantly resurrect and restore the target.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Modify Speed", command=".modify speed", sec="GM",
              desc="Stock: set movement speed on the selected unit.",
              params={ { name="Rate", type="number", default=2, min=0.1, max=50 } } },
            { label="GM Mode On", command=".gm on", sec="GM", desc="Stock: enable GM mode (invuln, invis, NPC interaction)." },
            { label="GM Mode Off", command=".gm off", sec="GM", desc="Stock: disable GM mode." },
            { label="Add Item", command=".additem", sec="GM",
              desc="Stock: grant items to the selected player (or self).",
              params={ { name="Item ID", type="number", min=1 },
                       { name="Count", type="number", default=1, optional=true } } },
            { label="Appear To", command=".appear", sec="GM",
              desc="Stock: teleport to a player.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Summon", command=".summon", sec="GM",
              desc="Stock: summon a player to you.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: TELEPORT
-- ══════════════════════════════════════════════════════════════════════════════
local teleport = {
    id = "teleport", label = "Teleport", stock = true,
    groups = {

        { group = "Named Locations", commands = {
            { label="Teleport Self", command=".tele", sec="GM",
              desc="Teleport self to a named .tele location.",
              params={ { name="Location", type="text", hint="e.g. stormwind" } } },
            { label="Teleport Player", command=".tele name", sec="GM",
              desc="Teleport a named player to a .tele location.",
              params={ { name="Player", type="text" }, { name="Location", type="text" } } },
            { label="Teleport Group", command=".tele group", sec="GM",
              desc="Teleport the selected player's whole group to a .tele location.",
              params={ { name="Location", type="text" } } },
            { label="Tele Add (here)", command=".tele add", sec="ADMIN",
              desc="Save your current spot as a named .tele location.",
              params={ { name="Name", type="text" } } },
            { label="Tele Delete", command=".tele del", destructive=true, sec="ADMIN",
              desc="Delete a named .tele location from the DB.",
              params={ { name="Name", type="text" } } },
            { label="Lookup Tele", command=".lookup tele", sec="GM",
              desc="Find .tele locations by name fragment.",
              params={ { name="Name Part", type="text" } } },
        }},

        { group = "Players", commands = {
            { label="Appear To", command=".appear", sec="GM",
              desc="Teleport to a player.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Summon", command=".summon", sec="GM",
              desc="Summon a player to you.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Group Summon", command=".groupsummon", sec="GM",
              desc="Summon a player AND their whole group to you.",
              params={ { name="Player", type="text" } } },
            { label="Recall", command=".recall", sec="GM",
              desc="Return a player to their location before their last teleport.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
        }},

        { group = "Coordinates / Position", commands = {
            { label="GPS", command=".gps", sec="GM", desc="Show map/zone/coords for you or the selected unit." },
            { label="Go XY", command=".go xy", sec="GM",
              desc="Teleport to coords at ground/water level on a map.",
              params={ { name="X", type="number" }, { name="Y", type="number" },
                       { name="Map ID", type="number", optional=true, hint="blank = current map" } } },
            { label="Go XYZ", command=".go xyz", sec="GM",
              desc="Teleport to exact coords (incl. height) on a map.",
              params={ { name="X", type="number" }, { name="Y", type="number" }, { name="Z", type="number" },
                       { name="Map ID", type="number", optional=true, hint="blank = current map" } } },
            { label="Go ZoneXY", command=".go zonexy", sec="GM",
              desc="Teleport to zone coords (the 0-100 map coords) in a zone.",
              params={ { name="X", type="number" }, { name="Y", type="number" },
                       { name="Zone ID", type="number", optional=true, hint="blank = current zone" } } },
        }},

        { group = "Go To Entity", commands = {
            { label="Go Creature", command=".go creature", sec="GM",
              desc="Teleport to a spawned creature by GUID.",
              params={ { name="Creature GUID", type="number", min=1 } } },
            { label="Go Object", command=".go object", sec="GM",
              desc="Teleport to a spawned gameobject by GUID.",
              params={ { name="Object GUID", type="number", min=1 } } },
            { label="Go Taxinode", command=".go taxinode", sec="GM",
              desc="Teleport to a TaxiNode.",
              params={ { name="Node ID", type="number", min=1 } } },
            { label="Go Trigger", command=".go trigger", sec="GM",
              desc="Teleport to an areatrigger.",
              params={ { name="Trigger ID", type="number", min=1 } } },
            { label="Go Ticket", command=".go ticket", sec="GM",
              desc="Teleport to where a GM ticket was created.",
              params={ { name="Ticket ID", type="number", min=1 } } },
        }},

        { group = "Lookups", commands = {
            { label="Lookup Area", command=".lookup area", sec="GM",
              desc="Look up a zone/area id by name fragment.",
              params={ { name="Name Part", type="text" } } },
            { label="Lookup Taxinode", command=".lookup taxinode", sec="GM",
              desc="Look up a TaxiNode by name fragment. (AzerothAdmin's '.lookup taxi' corrected to AC's '.lookup taxinode'.)",
              params={ { name="Name Part", type="text" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: CHARACTER
-- ══════════════════════════════════════════════════════════════════════════════
local character = {
    id = "character", label = "Character", stock = true,
    groups = {

        { group = "Selected Target", commands = {
            { label="Revive", command=".revive", sec="GM",
              desc="Resurrect and fully restore a player.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Kill (.die)", command=".die", destructive=true, sec="GM", desc="Kills the selected creature/player." },
            { label="Save", command=".save", sec="GM", desc="Force-save the selected player's character." },
            { label="Clear Cooldowns", command=".cooldown", sec="GM", desc="Removes/expires all spell cooldowns on the selected character." },
            { label="Repair Items", command=".repairitems", sec="GM", desc="Repairs the selected player's armor and weapons (AC verb; AzerothAdmin's '.gear repair' corrected)." },
            { label="Max Skills", command=".maxskill", sec="GM", desc="Sets the selected character's weapon skills to max for level." },
            { label="Combat Stop", command=".combatstop", sec="GM", desc="Stops combat for the selected character (or yourself)." },
            { label="Show GUID", command=".guid", sec="GM", desc="Shows the GUID of the selected unit." },
            { label="Distance", command=".distance", sec="GM", desc="Get distance to the selected unit." },
            { label="Dismount", command=".dismount", sec="PLAYER", desc="Dismounts you, if you are mounted." },
            { label="Morph", command=".modify morph", sec="GM",
              desc="Apply a morph by DisplayID to the selected unit.",
              params={ { name="Display ID", type="number", min=0 } } },
            { label="Demorph", command=".demorph", sec="GM", desc="Removes any morph on the selected unit." },
        }},

        { group = "Levels / Stats (Modify)", commands = {
            { label="Level Up", command=".levelup", sec="GM",
              desc="Level the selected character up (or down) by N levels.",
              params={ { name="Levels", type="number", default=1, hint="negative = level down" } } },
            { label="Modify Money", command=".modify money", sec="GM",
              desc="Add or remove money on the selected player.",
              params={ { name="Copper", type="number", default=10000, hint="10000 copper = 1 gold; negative removes" } } },
            { label="Modify HP", command=".modify hp", sec="GM",
              desc="Set current+max health of the selected player.",
              params={ { name="Value", type="number", min=1 } } },
            { label="Modify Mana", command=".modify mana", sec="GM",
              desc="Set current+max mana of the selected player.",
              params={ { name="Value", type="number", min=1 } } },
            { label="Modify Energy", command=".modify energy", sec="GM",
              desc="Set energy of the selected player.",
              params={ { name="Value", type="number", min=1 } } },
            { label="Modify Rage", command=".modify rage", sec="GM",
              desc="Set rage of the selected player.",
              params={ { name="Value", type="number", min=1 } } },
            { label="Modify Run Speed", command=".modify speed", sec="GM",
              desc="Set run speed of the selected unit.",
              params={ { name="Rate", type="number", default=2, min=0.1, max=50 } } },
            { label="Modify All Speeds", command=".modify aspeed", sec="GM",
              desc="Set ALL speeds (run/swim/fly/backwalk) of the selected unit.",
              params={ { name="Rate", type="number", default=2, min=0.1, max=50 } } },
            { label="Modify Scale", command=".modify scale", sec="GM",
              desc="Set model scale of the selected unit.",
              params={ { name="Scale", type="number", default=1, min=0.1, max=10 } } },
            { label="Modify Phase", command=".modify phase", sec="GM",
              desc="Set phasemask of the selected unit.",
              params={ { name="Phase Mask", type="number", default=1, min=1 } } },
            { label="Modify Gender", command=".modify gender", sec="GM",
              desc="Change gender of the selected player.",
              params={ { name="Gender", type="dropdown", options={ "male", "female" } } } },
            { label="Modify Honor", command=".modify honor", sec="GM",
              desc="Set honor points of the selected player.",
              params={ { name="Amount", type="number", min=0 } } },
        }},

        { group = "Learn / Skills", commands = {
            { label="Learn Spell", command=".learn", sec="GM",
              desc="Teach the selected character a spell.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Learn Preset", command=".learn", sec="GM",
              desc="Teach the selected character a whole preset catalogue.",
              params={ { name="Preset", type="dropdown", default="all_myclass", options={
                  "all_default", "all_gm", "all_crafts", "all_recipes", "all_lang",
                  "all_myclass", "all_myspells", "all_mytalents", "all_mypettalents" } } } },
            { label="Unlearn Spell", command=".unlearn", sec="GM",
              desc="Unlearn a spell from the selected character.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Set Skill", command=".setskill", sec="GM",
              desc="Set a skill's current (and optionally max) value for the selected character.",
              params={ { name="Skill ID", type="number", min=1 }, { name="Level", type="number", min=1 },
                       { name="Max", type="number", optional=true } } },
        }},

        { group = "Reset", commands = {
            { label="Reset (selected)", command=".reset", destructive=true, sec="GM",
              desc="Reset an aspect of the selected character. Irreversible for some choices - confirm shows the exact command.",
              params={ { name="What", type="dropdown", default="talents", options={
                  "achievements", "honor", "level", "spells", "stats", "talents" } } } },
        }},

        { group = "Auras / Casting", commands = {
            { label="Add Aura", command=".aura", sec="GM",
              desc="Apply an aura (by spell id) to the selected unit.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Remove Aura", command=".unaura", sec="GM",
              desc="Remove an aura (by spell id) from the selected unit.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Cast", command=".cast", sec="GM",
              desc="You cast a spell at the selected target.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Cast Back", command=".cast back", sec="GM",
              desc="The selected creature casts a spell at YOU.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Cast Self", command=".cast self", sec="GM",
              desc="The selected unit casts a spell on itself.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Cast Target", command=".cast target", sec="GM",
              desc="The selected creature casts a spell at its own current target.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Cast Dist", command=".cast dist", sec="GM",
              desc="You cast a spell at a point ahead of you at the given distance.",
              params={ { name="Spell ID", type="number", min=1 }, { name="Distance", type="number", default=10 } } },
        }},

        { group = "Login Flags (selected)", commands = {
            { label="Flag: Rename", command=".character rename", sec="GM", desc="Toggles the selected character for rename at next login." },
            { label="Flag: Customize", command=".character customize", sec="GM", desc="Toggles the selected character for appearance customization at next login." },
            { label="Flag: Race Change", command=".character changerace", sec="GM", desc="Toggles the selected character for race change at next login." },
            { label="Flag: Faction Change", command=".character changefaction", sec="GM", desc="Toggles the selected character for faction change at next login." },
        }},

        { group = "Pets", commands = {
            { label="Pet Create", command=".pet create", sec="GM", desc="Makes the selected (tameable) creature the selected player's pet." },
            { label="Pet Learn", command=".pet learn", sec="GM",
              desc="Teach the selected player's pet a spell.",
              params={ { name="Spell ID", type="number", min=1 } } },
            { label="Pet Unlearn", command=".pet unlearn", sec="GM",
              desc="Remove a spell from the selected player's pet.",
              params={ { name="Spell ID", type="number", min=1 } } },
        }},

        { group = "Freeze / Control", commands = {
            { label="Freeze", command=".freeze", sec="GM",
              desc="Freezes a player in place and disables their chat.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="Unfreeze", command=".unfreeze", sec="GM",
              desc="Unfreezes a player and restores their chat.",
              params={ { name="Player", type="text", optional=true, hint="blank = selection" } } },
            { label="List Frozen", command=".listfreeze", sec="GM", desc="Lists all frozen players." },
            { label="Possess", command=".possess", sec="GM", desc="Possess the selected creature indefinitely." },
            { label="Unpossess", command=".unpossess", sec="GM", desc="Release the possessed creature." },
            { label="Bind Sight", command=".bindsight", sec="GM", desc="Binds your vision to the selected unit." },
            { label="Unbind Sight", command=".unbindsight", sec="GM", desc="Unbinds your vision." },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: ITEMS
-- ══════════════════════════════════════════════════════════════════════════════
local items = {
    id = "items", label = "Items", stock = true,
    groups = {

        { group = "Grant / Remove", commands = {
            { label="Add Item", command=".additem", sec="GM",
              desc="Grant items to the selected player (or yourself).",
              params={ { name="Item ID", type="number", min=1 },
                       { name="Count", type="number", default=1, optional=true } } },
            { label="Add Item Set", command=".additemset", sec="GM",
              desc="Grant every piece of an item set to the selected player.",
              params={ { name="Item Set ID", type="number", min=1 } } },
            { label="Remove Item", command=".additem", destructive=true, sec="GM",
              template=".additem $1 -$2",
              desc="Remove items from the selected player. AC has no '.removeitem' - removal is '.additem <id> -<count>' (the form builds the negative count for you).",
              params={ { name="Item ID", type="number", min=1 },
                       { name="Count", type="number", default=1, min=1 } } },
        }},

        { group = "Lookup", commands = {
            { label="Lookup Item", command=".lookup item", sec="GM",
              desc="Look up item ids by name fragment.",
              params={ { name="Name Part", type="text" } } },
            { label="Lookup Item Set", command=".lookup itemset", sec="GM",
              desc="Look up item set ids by name fragment.",
              params={ { name="Name Part", type="text" } } },
            { label="List Item Spawns", command=".list item", sec="GM",
              desc="List where an item exists (inventories/mail/AH occurrences).",
              params={ { name="Item ID", type="number", min=1 },
                       { name="Max Results", type="number", default=10, optional=true } } },
        }},

        { group = "Mail", commands = {
            { label="Send Items (mail)", command=".send items", sec="GM",
              template='.send items $1 "$2" "$3" $4:$5',
              desc="Mail an item to a player (works offline).",
              params={ { name="Player", type="text" },
                       { name="Subject", type="text", default="GM Mail" },
                       { name="Body", type="text", default="-" },
                       { name="Item ID", type="number", min=1 },
                       { name="Count", type="number", default=1, min=1 } } },
            { label="Send Money (mail)", command=".send money", sec="GM",
              template='.send money $1 "$2" "$3" $4',
              desc="Mail money to a player (works offline).",
              params={ { name="Player", type="text" },
                       { name="Subject", type="text", default="GM Mail" },
                       { name="Body", type="text", default="-" },
                       { name="Copper", type="number", min=1, hint="10000 copper = 1 gold" } } },
            { label="Send Mail (text)", command=".send mail", sec="GM",
              template='.send mail $1 "$2" "$3"',
              desc="Mail a plain text message to a player.",
              params={ { name="Player", type="text" },
                       { name="Subject", type="text", default="GM Mail" },
                       { name="Body", type="text" } } },
        }},

        { group = "Bank", commands = {
            { label="Show Bank", command=".bank", sec="GM", desc="Open your own bank anywhere (AC verb; AzerothAdmin's '.character check bank' corrected)." },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: NPC & GAMEOBJECT
-- ══════════════════════════════════════════════════════════════════════════════
local npcgob = {
    id = "npcgob", label = "NPC & GameObject", stock = true,
    groups = {

        { group = "Selected NPC", commands = {
            { label="NPC Info", command=".npc info", sec="GM", desc="Full template/spawn info for the selected creature." },
            { label="NPC Delete", command=".npc delete", destructive=true, sec="GM", desc="Deletes the selected creature spawn from the DB (AC verb; AzerothAdmin's '.npc del' corrected)." },
            { label="NPC Move Here", command=".npc move", sec="GM", desc="Move the selected creature spawn to your location (persisted)." },
            { label="Respawn", command=".respawn", sec="GM", desc="Respawns the selected creature, or all nearby if none selected." },
            { label="Come To Me", command=".cometome", sec="GM", desc="Forces the selected NPC to walk to you (not stored in DB)." },
            { label="Follow Me", command=".npc follow", sec="GM", desc="Selected creature starts following you." },
            { label="Stop Following", command=".npc follow stop", sec="GM", desc="Selected creature stops following you." },
            { label="Show Move Stack", command=".movegens", sec="GM", desc="Shows the movement-generator stack of the selected creature." },
        }},

        { group = "Spawn NPC", commands = {
            { label="NPC Add (spawn)", command=".npc add", sec="GM",
              desc="Spawn a creature at your position (persisted to DB).",
              params={ { name="Entry", type="number", min=1 } } },
            { label="NPC Add Temp", command=".npc add temp", sec="GM",
              desc="Spawn a TEMPORARY creature at your position (gone after restart).",
              params={ { name="Entry", type="number", min=1 } } },
            { label="Lookup Creature", command=".lookup creature", sec="GM",
              desc="Look up creature entries by name fragment.",
              params={ { name="Name Part", type="text" } } },
        }},

        { group = "Edit Selected NPC", commands = {
            { label="Set Model", command=".npc set model", sec="GM",
              desc="Set the selected creature's DisplayID.",
              params={ { name="Display ID", type="number", min=1 } } },
            { label="Set Level", command=".npc set level", sec="GM",
              desc="Set the selected creature's level.",
              params={ { name="Level", type="number", min=1, max=255 } } },
            { label="Set Faction", command=".npc set faction", sec="GM",
              desc="Set the selected creature's faction template id.",
              params={ { name="Faction ID", type="number", min=1 } } },
            { label="Set Flags", command=".npc set flag", sec="GM",
              desc="Set the selected creature's npcflag mask (gossip 1, questgiver 2, vendor 128, repair 4096...). Takes effect on respawn.",
              params={ { name="NPC Flags", type="number", min=0 } } },
            { label="Set Phase", command=".npc set phase", sec="GM",
              desc="Set the selected creature's phasemask.",
              params={ { name="Phase Mask", type="number", min=1 } } },
            { label="Set Wander Dist", command=".npc set spawndist", sec="GM",
              desc="Set random-movement wander distance (use with movetype random).",
              params={ { name="Distance", type="number", min=0 } } },
            { label="Set Move Type", command=".npc set movetype", sec="GM",
              desc="Set the selected creature's movement type (deletes its waypoints unless kept).",
              params={ { name="Type", type="dropdown", default="stay", options={ "stay", "random", "way" } } } },
            { label="Set Move Type (keep WPs)", command=".npc set movetype", sec="GM",
              template=".npc set movetype $1 NODEL",
              desc="Same as Set Move Type but keeps existing waypoints (NODEL).",
              params={ { name="Type", type="dropdown", default="way", options={ "stay", "random", "way" } } } },
        }},

        { group = "NPC Speech", commands = {
            { label="NPC Say", command=".npc say", sec="GM",
              desc="Make the selected creature say the text.",
              params={ { name="Text", type="text" } } },
            { label="NPC Yell", command=".npc yell", sec="GM",
              desc="Make the selected creature yell the text.",
              params={ { name="Text", type="text" } } },
            { label="NPC Text Emote", command=".npc textemote", sec="GM",
              desc="Make the selected creature perform a text emote.",
              params={ { name="Text", type="text" } } },
            { label="NPC Play Emote", command=".npc playemote", sec="GM",
              desc="Make the selected creature play an emote animation by id.",
              params={ { name="Emote ID", type="number", min=0 } } },
        }},

        { group = "Waypoints", commands = {
            { label="WP Add", command=".wp add", sec="GM", desc="Add a waypoint at your position for the selected creature's path." },
            { label="WP Show On", command=".wp show on", sec="GM", desc="Visualize the selected creature's waypoints." },
            { label="WP Show Off", command=".wp show off", sec="GM", desc="Hide the waypoint visualization." },
            { label="WP Unload", command=".wp unload", destructive=true, sec="GM", desc="Unload the selected creature's path (it stops using waypoints)." },
            { label="WP Reload", command=".wp reload", sec="GM",
              desc="Reload a waypoint path by path id.",
              params={ { name="Path ID", type="number", min=1 } } },
        }},

        { group = "GameObject: Target / Info", commands = {
            { label="Obj Target Nearest", command=".gobject target", sec="GM", desc="Target the nearest gameobject (or by entry/name fragment via the form).",
              params={ { name="Entry / Name", type="text", optional=true, hint="blank = nearest object" } } },
            { label="Obj Near", command=".gobject near", sec="GM",
              desc="List gameobjects within the given distance.",
              params={ { name="Distance", type="number", default=10, optional=true } } },
            { label="Obj Info", command=".gobject info", sec="GM",
              desc="Extended info about the targeted gameobject (or by entry).",
              params={ { name="Entry", type="number", optional=true, hint="blank = last targeted object" } } },
            { label="Lookup Object", command=".lookup object", sec="GM",
              desc="Look up gameobject entries by name fragment.",
              params={ { name="Name Part", type="text" } } },
        }},

        { group = "GameObject: Spawn / Edit", commands = {
            { label="Obj Add (spawn)", command=".gobject add", sec="GM",
              desc="Spawn a gameobject at your position (persisted to DB).",
              params={ { name="Entry", type="number", min=1 },
                       { name="Spawn Time (s)", type="number", optional=true } } },
            { label="Obj Add Temp", command=".gobject add temp", sec="GM",
              desc="Spawn a TEMPORARY gameobject (gone after restart).",
              params={ { name="Entry", type="number", min=1 },
                       { name="Spawn Time (s)", type="number", optional=true } } },
            { label="Obj Delete", command=".gobject delete", destructive=true, sec="GM",
              desc="Delete a gameobject spawn from the DB.",
              params={ { name="Object GUID", type="number", min=1 } } },
            { label="Obj Move Here", command=".gobject move", sec="GM",
              desc="Move a gameobject spawn to your position (persisted).",
              params={ { name="Object GUID", type="number", min=1 } } },
            { label="Obj Turn", command=".gobject turn", sec="GM",
              desc="Rotate a gameobject to match your orientation (persisted).",
              params={ { name="Object GUID", type="number", min=1 } } },
            { label="Obj Activate", command=".gobject activate", sec="GM",
              desc="Activate a gameobject (open door, spring trap...).",
              params={ { name="Object GUID", type="number", min=1 } } },
            { label="Obj Set Phase", command=".gobject set phase", sec="GM",
              desc="Set a gameobject's phasemask.",
              params={ { name="Object GUID", type="number", min=1 }, { name="Phase Mask", type="number", min=1 } } },
            { label="Obj Set State", command=".gobject set state", sec="GM",
              desc="Set a gameobject's state (type 0 + state: 0 active, 1 ready).",
              params={ { name="Object GUID", type="number", min=1 },
                       { name="State", type="dropdown", default=0, options={
                           {text="0 - Active", value=0}, {text="1 - Ready", value=1} } } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: SERVER  (live info panel; ServerInfo.lua scrapes .server info)
-- ══════════════════════════════════════════════════════════════════════════════
local server = {
    id = "server", label = "Server", stock = true,
    groups = {

        { group = "Broadcast", commands = {
            { label="Announce", command=".announce", sec="GM",
              desc="System-message broadcast to every player online.",
              params={ { name="Message", type="text" } } },
            { label="Notify", command=".notify", sec="GM",
              desc="On-screen (raid-warning style) broadcast to every player online.",
              params={ { name="Message", type="text" } } },
            { label="Name Announce", command=".nameannounce", sec="GM",
              desc="Broadcast prefixed with your character name.",
              params={ { name="Message", type="text" } } },
            { label="GM Announce", command=".gmannounce", sec="GM",
              desc="Chat announce visible to online GMs only.",
              params={ { name="Message", type="text" } } },
            { label="GM Notify", command=".gmnotify", sec="GM",
              desc="On-screen notify visible to online GMs only.",
              params={ { name="Message", type="text" } } },
        }},

        { group = "Info / MOTD", commands = {
            { label="Server Info", command=".server info", sec="PLAYER", desc="Request server stats (revision, online, uptime, diff) - scraped into the panel above." },
            { label="Show MOTD", command=".server motd", sec="PLAYER", desc="Show the current message of the day." },
            { label="Set MOTD", command=".server set motd", sec="ADMIN",
              desc="Set the message of the day.",
              params={ { name="Text", type="text" } } },
        }},

        { group = "Control", commands = {
            { label="Save All", command=".saveall", sec="GM", desc="Force-save every online character." },
            { label="Shutdown", command=".server shutdown", destructive=true, sec="ADMIN",
              desc="Shut the worldserver down after a countdown.",
              params={ { name="Seconds", type="number", default=60, min=0 } } },
            { label="Restart", command=".server restart", destructive=true, sec="ADMIN",
              desc="Restart the worldserver after a countdown.",
              params={ { name="Seconds", type="number", default=60, min=0 } } },
            { label="Cancel Shutdown", command=".server shutdown cancel", sec="ADMIN", desc="Cancel a pending shutdown/restart." },
        }},

        { group = "Reload", commands = {
            { label="Reload Table", command=".reload", sec="ADMIN",
              desc="Reload a reloadable DB table by name.",
              params={ { name="Table", type="text", hint="e.g. creature_template, smart_scripts" } } },
            { label="Reload All", command=".reload all", destructive=true, sec="ADMIN",
              desc="Reload EVERY reloadable table - heavy; can hitch a live server. Confirm shows the exact command." },
        }},

        { group = "World / Weather", commands = {
            { label="Weather: Fine", command=".wchange 0 0", sec="GM", desc="Clear weather in the current zone." },
            { label="Weather: Rain", command=".wchange 1 1", sec="GM", desc="Rain in the current zone." },
            { label="Weather: Snow", command=".wchange 2 1", sec="GM", desc="Snow in the current zone." },
            { label="Weather: Sandstorm", command=".wchange 3 1", sec="GM", desc="Sandstorm in the current zone." },
            { label="Weather (custom)", command=".wchange", sec="GM",
              desc="Set weather type and intensity in the current zone.",
              params={ { name="Type", type="dropdown", default=1, options={
                          {text="0 - Fine", value=0}, {text="1 - Rain", value=1},
                          {text="2 - Snow", value=2}, {text="3 - Sandstorm", value=3} } },
                       { name="Intensity", type="number", default=1, min=0, max=1, hint="0 to 1" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: ACCOUNTS & MODERATION  (live WHO panel; scrapes .account onlinelist)
-- ══════════════════════════════════════════════════════════════════════════════
local accounts = {
    id = "accounts", label = "Accounts & Moderation", stock = true,
    groups = {

        { group = "Online Players", commands = {
            { label="Refresh Online List", command=".account onlinelist", sec="ADMIN", desc="Refresh the online player list (scraped into the panel above). Requires account-level access." },
            { label="Player Info", command=".pinfo", sec="GM",
              desc="Account/ip/level/money detail for a player.",
              params={ { name="Character", type="text", optional=true, hint="blank = selection" } } },
        }},

        { group = "Kick / Mute", commands = {
            { label="Kick", command=".kick", destructive=true, sec="GM",
              desc="Kick a player from the server.",
              params={ { name="Character", type="text", optional=true, hint="blank = selection" } } },
            { label="Mute", command=".mute", sec="GM",
              desc="Disable chat for a character's account for N minutes.",
              params={ { name="Character", type="text" },
                       { name="Minutes", type="number", default=30, min=1 },
                       { name="Reason", type="text", optional=true } } },
            { label="Unmute", command=".unmute", sec="GM",
              desc="Restore chat for a character's account.",
              params={ { name="Character", type="text" } } },
            { label="Mute History", command=".mutehistory", sec="GM",
              desc="Show the mute history of an account.",
              params={ { name="Account", type="text" } } },
        }},

        { group = "Bans", commands = {
            { label="Ban Character", command=".ban character", destructive=true, sec="ADMIN",
              desc="Ban the account that owns a character (and kick).",
              params={ { name="Character", type="text" },
                       { name="Duration", type="text", default="-1", hint="-1 = permanent, or 1d2h3m style" },
                       { name="Reason", type="text", default="GM ban" } } },
            { label="Ban Account", command=".ban account", destructive=true, sec="ADMIN",
              desc="Ban an account by name (and kick).",
              params={ { name="Account", type="text" },
                       { name="Duration", type="text", default="-1", hint="-1 = permanent, or 1d2h3m style" },
                       { name="Reason", type="text", default="GM ban" } } },
            { label="Ban IP", command=".ban ip", destructive=true, sec="ADMIN",
              desc="Ban an IP address (and kick).",
              params={ { name="IP", type="text" },
                       { name="Duration", type="text", default="-1", hint="-1 = permanent, or 1d2h3m style" },
                       { name="Reason", type="text", default="GM ban" } } },
            { label="Unban Character", command=".unban character", sec="ADMIN",
              desc="Lift the ban on the account owning a character.",
              params={ { name="Character", type="text" } } },
            { label="Unban Account", command=".unban account", sec="ADMIN",
              desc="Lift the ban on an account.",
              params={ { name="Account", type="text" } } },
            { label="Unban IP", command=".unban ip", sec="ADMIN",
              desc="Lift the ban on an IP.",
              params={ { name="IP", type="text" } } },
            { label="Ban Info: Account", command=".baninfo account", sec="ADMIN",
              desc="Detailed ban info for an account.",
              params={ { name="Account", type="text" } } },
            { label="Ban Info: Character", command=".baninfo character", sec="ADMIN",
              desc="Detailed ban info for a character's account.",
              params={ { name="Character", type="text" } } },
            { label="Ban List: Account", command=".banlist account", sec="ADMIN",
              desc="Search account bans.",
              params={ { name="Name Part", type="text", optional=true } } },
            { label="Ban List: IP", command=".banlist ip", sec="ADMIN",
              desc="Search IP bans.",
              params={ { name="IP Part", type="text", optional=true } } },
        }},

        { group = "Account Admin", commands = {
            { label="Account Create", command=".account create", sec="ADMIN",
              desc="Create a game account (may require console-level security on some cores).",
              params={ { name="Username", type="text" }, { name="Password", type="text" } } },
            { label="Set GM Level", command=".account set gmlevel", sec="ADMIN",
              desc="Set an account's security level on a realm (-1 = all realms). May require console-level security.",
              params={ { name="Account", type="text" },
                       { name="Level", type="dropdown", default=0, options={
                           {text="0 - Player", value=0}, {text="1 - Moderator", value=1},
                           {text="2 - Gamemaster", value=2}, {text="3 - Administrator", value=3} } },
                       { name="Realm ID", type="number", default=-1, optional=true, hint="-1 = all realms" } } },
            { label="Set Password", command=".account set password", sec="ADMIN",
              template=".account set password $1 $2 $2",
              desc="Set an account's password (the confirm copy is filled for you).",
              params={ { name="Account", type="text" }, { name="Password", type="text" } } },
            { label="Set Expansion", command=".account set addon", sec="ADMIN",
              desc="Set an account's expansion level.",
              params={ { name="Account", type="text" },
                       { name="Expansion", type="dropdown", default=2, options={
                           {text="0 - Classic", value=0}, {text="1 - TBC", value=1}, {text="2 - WotLK", value=2} } } } },
            { label="Account Delete", command=".account delete", destructive=true, sec="ADMIN",
              desc="DELETE an account and all its characters. Irreversible.",
              params={ { name="Account", type="text" } } },
            { label="Character Delete", command=".character deleted delete", destructive=true, sec="ADMIN",
              desc="Purge an already-deleted character permanently (AC keeps deleted chars recoverable until purged).",
              params={ { name="Character / GUID", type="text" } } },
        }},

        { group = "Jail (via .tele)", commands = {
            { label="Set Alliance Jail (here)", command=".tele add ma_AllianceJail", sec="ADMIN", desc="Save your current spot as the Alliance jail tele location." },
            { label="Set Horde Jail (here)", command=".tele add ma_HordeJail", sec="ADMIN", desc="Save your current spot as the Horde jail tele location." },
            { label="Jail (Alliance)", command=".tele name", destructive=true, sec="GM",
              template=".tele name $1 ma_AllianceJail",
              desc="Send a character to the Alliance jail location.",
              params={ { name="Character", type="text" } } },
            { label="Jail (Horde)", command=".tele name", destructive=true, sec="GM",
              template=".tele name $1 ma_HordeJail",
              desc="Send a character to the Horde jail location.",
              params={ { name="Character", type="text" } } },
            { label="Unjail (recall)", command=".recall", sec="GM",
              desc="Return the character to where they were before the jail teleport.",
              params={ { name="Character", type="text" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: TICKETS  (live queue panel; ServerInfo.lua scrapes .ticket list)
-- ══════════════════════════════════════════════════════════════════════════════
local ticket = {
    id = "ticket", label = "Tickets", stock = true,
    groups = {

        { group = "Queue", commands = {
            { label="Load All", command=".ticket list", sec="GM", desc="Load all open tickets (scraped into the queue panel above)." },
            { label="Load Online", command=".ticket onlinelist", sec="GM", desc="Load tickets whose creators are online." },
            { label="Load Closed", command=".ticket closedlist", sec="GM", desc="Load recently closed tickets." },
        }},

        { group = "Ticket Actions", commands = {
            { label="View By ID", command=".ticket viewid", sec="GM",
              desc="Open a ticket and load its full message.",
              params={ { name="Ticket ID", type="number", min=1 } } },
            { label="View By Name", command=".ticket viewname", sec="GM",
              desc="Open the ticket created by a character.",
              params={ { name="Character", type="text" } } },
            { label="Assign", command=".ticket assign", sec="GM",
              desc="Assign a ticket to a GM.",
              params={ { name="Ticket ID", type="number", min=1 }, { name="GM Name", type="text" } } },
            { label="Unassign", command=".ticket unassign", sec="GM",
              desc="Remove the assignment from a ticket.",
              params={ { name="Ticket ID", type="number", min=1 } } },
            { label="Comment", command=".ticket comment", sec="GM",
              desc="Attach a GM comment to a ticket.",
              params={ { name="Ticket ID", type="number", min=1 }, { name="Comment", type="text" } } },
            { label="Close", command=".ticket close", destructive=true, sec="GM",
              desc="Close a ticket.",
              params={ { name="Ticket ID", type="number", min=1 } } },
            { label="Delete", command=".ticket delete", destructive=true, sec="ADMIN",
              desc="Delete a (closed) ticket permanently.",
              params={ { name="Ticket ID", type="number", min=1 } } },
        }},

        { group = "Reach The Player", commands = {
            { label="Go Ticket Spot", command=".go ticket", sec="GM",
              desc="Teleport to where the ticket was created.",
              params={ { name="Ticket ID", type="number", min=1 } } },
            { label="Summon Creator", command=".summon", sec="GM",
              desc="Bring the ticket creator to you.",
              params={ { name="Character", type="text" } } },
            { label="Appear To Creator", command=".appear", sec="GM",
              desc="Teleport to the ticket creator.",
              params={ { name="Character", type="text" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: QUESTS
-- ══════════════════════════════════════════════════════════════════════════════
local quest = {
    id = "quest", label = "Quests", stock = true,
    groups = {

        { group = "Selected Player", commands = {
            { label="Quest Add", command=".quest add", sec="GM",
              desc="Add a quest to the selected player's log.",
              params={ { name="Quest ID", type="number", min=1 } } },
            { label="Quest Remove", command=".quest remove", destructive=true, sec="GM",
              desc="Remove a quest (active or rewarded) from the selected player.",
              params={ { name="Quest ID", type="number", min=1 } } },
            { label="Quest Complete", command=".quest complete", sec="GM",
              desc="Mark all objectives of an active quest complete for the selected player.",
              params={ { name="Quest ID", type="number", min=1 } } },
            { label="Quest Reward", command=".quest reward", sec="GM",
              desc="Grant the reward of a completed quest to the selected player (as if turned in).",
              params={ { name="Quest ID", type="number", min=1 } } },
        }},

        { group = "Lookup", commands = {
            { label="Lookup Quest", command=".lookup quest", sec="GM",
              desc="Look up quest ids by name fragment.",
              params={ { name="Name Part", type="text" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: GUILD
-- ══════════════════════════════════════════════════════════════════════════════
local guild = {
    id = "guild", label = "Guild", stock = true,
    groups = {

        { group = "Guild Management", commands = {
            { label="Guild Create", command=".guild create", sec="GM",
              template='.guild create $1 "$2"',
              desc="Create a guild with the named character as leader.",
              params={ { name="Leader", type="text" }, { name="Guild Name", type="text" } } },
            { label="Guild Invite", command=".guild invite", sec="GM",
              template='.guild invite $1 "$2"',
              desc="Force-add a character into a guild.",
              params={ { name="Character", type="text" }, { name="Guild Name", type="text" } } },
            { label="Guild Uninvite", command=".guild uninvite", sec="GM",
              desc="Kick a character out of their guild.",
              params={ { name="Character", type="text" } } },
            { label="Guild Rank", command=".guild rank", sec="GM",
              desc="Set a character's rank in their guild (0 = guild master).",
              params={ { name="Character", type="text" }, { name="Rank", type="number", min=0, max=9 } } },
            { label="Guild Rename", command=".guild rename", sec="GM",
              template='.guild rename "$1" "$2"',
              desc="Rename a guild.",
              params={ { name="Old Name", type="text" }, { name="New Name", type="text" } } },
            { label="Guild Info", command=".guild info", sec="GM",
              template='.guild info "$1"',
              desc="Show a guild's id/leader/member count/creation date.",
              params={ { name="Guild Name", type="text" } } },
            { label="Guild Delete", command=".guild delete", destructive=true, sec="GM",
              template='.guild delete "$1"',
              desc="Disband a guild permanently.",
              params={ { name="Guild Name", type="text" } } },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  STOCK TAB: CHEATS
-- ══════════════════════════════════════════════════════════════════════════════
local cheats = {
    id = "cheats", label = "Cheats", stock = true,
    groups = {

        { group = "GM Mode", commands = {
            { label="GM On", command=".gm on", sec="GM", desc="Enable GM mode (invulnerable, invisible to players, NPC interaction)." },
            { label="GM Off", command=".gm off", sec="GM", desc="Disable GM mode." },
            { label="GM Chat On", command=".gm chat on", sec="GM", desc="Show the GM badge on your chat messages." },
            { label="GM Chat Off", command=".gm chat off", sec="GM", desc="Hide the GM chat badge." },
            { label="GM Visible", command=".gm visible on", sec="GM", desc="Make yourself visible to players." },
            { label="GM Invisible", command=".gm visible off", sec="GM", desc="Make yourself invisible to players." },
            { label="GM Fly On", command=".gm fly on", sec="GM", desc="Enable fly mode for the selected player (or yourself). (3.3.5 cores keep fly under .gm, not .cheat.)" },
            { label="GM Fly Off", command=".gm fly off", sec="GM", desc="Disable fly mode." },
            { label="GMs In Game", command=".gm ingame", sec="PLAYER", desc="List GMs currently online and visible." },
            { label="GM List", command=".gm list", sec="ADMIN", desc="List all GM accounts on the server." },
        }},

        { group = "Cheats (self)", commands = {
            { label="God Mode On", command=".cheat god on", sec="GM", desc="You take no damage." },
            { label="God Mode Off", command=".cheat god off", sec="GM", desc="Back to mortal." },
            { label="Cast Time On", command=".cheat casttime on", sec="GM", desc="All your casts are instant." },
            { label="Cast Time Off", command=".cheat casttime off", sec="GM", desc="Normal cast times." },
            { label="Cooldown On", command=".cheat cooldown on", sec="GM", desc="Your spells have no cooldown." },
            { label="Cooldown Off", command=".cheat cooldown off", sec="GM", desc="Normal cooldowns." },
            { label="Power On", command=".cheat power on", sec="GM", desc="Your power (mana/rage/energy) never drains." },
            { label="Power Off", command=".cheat power off", sec="GM", desc="Normal power costs." },
            { label="Waterwalk On", command=".cheat waterwalk on", sec="GM", desc="Walk on water." },
            { label="Waterwalk Off", command=".cheat waterwalk off", sec="GM", desc="Sink like everyone else." },
            { label="Taxi Cheat On", command=".cheat taxi on", sec="GM", desc="All taxi routes known (until logout)." },
            { label="Taxi Cheat Off", command=".cheat taxi off", sec="GM", desc="Restore your real known taxi routes." },
            { label="Explore On", command=".cheat explore on", sec="GM", desc="Reveal all map exploration (AC verb; old mangos '.explorecheat 1' corrected)." },
            { label="Explore Off", command=".cheat explore off", sec="GM", desc="Un-explore all maps." },
            { label="Cheat Status", command=".cheat status", sec="GM", desc="Show which cheats are currently active on you." },
        }},

        { group = "Utility", commands = {
            { label="Dismount", command=".dismount", sec="PLAYER", desc="Dismounts you, if you are mounted." },
            { label="Unstuck", command=".unstuck", sec="PLAYER", desc="Teleport yourself to your hearth location (self-rescue)." },
            { label="List Commands", command=".commands", sec="PLAYER", desc="List every command your security level can use." },
            { label="Screenshot", command="*screenshot", sec="PLAYER", desc="Take a client screenshot (client-side; no chat command is sent)." },
        }},

    },
}

-- ══════════════════════════════════════════════════════════════════════════════
--  ORDERED CATEGORY LIST — CQ categories first, then the stock tabs (the sidebar
--  draws a divider before the first stock category).
-- ══════════════════════════════════════════════════════════════════════════════
CQAdmin.categories = {
    cqadmins,     -- CQ (pinned first)
    -- ── stock ──
    teleport,
    character,
    items,
    npcgob,
    server,
    accounts,
    ticket,
    quest,
    guild,
    cheats,
}

-- id -> category map for O(1) lookup by ShowCategory.
CQAdmin.categoryById = {}
for i, cat in ipairs(CQAdmin.categories) do
    CQAdmin.categoryById[cat.id] = cat
end
