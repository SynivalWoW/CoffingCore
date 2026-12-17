        {1001, PerkCategory::Offensive, "Threaded Edge",
            "Three different physical abilities within 8 seconds stitch a target; your next physical finisher "
            "consumes the stitch for 20% more direct damage.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.threaded_edge",
            20, 100, 100, false, "Battle Seam",
            "The three qualifying physical abilities may hit different targets; the stitch follows the most recent "
            "target, while only one stitch and one finisher payout can exist."},
        {1002, PerkCategory::Offensive, "Arcane Stitch",
            "Every eligible player-cast direct damaging spell echoes rank% of its final direct damage as Arcane on "
            "the same target (20% at rank 20); no two-school primer. Non-damaging spells have no damage to echo. The "
            "echo is not a new cast or proc source.",
            "Interface\\Icons\\Spell_Arcane_Arcane03", "perk.arcane_stitch",
            20, 100, 100, false, "Prismatic Echo",
            "An echo from each eligible direct damaging cast uses the spell's original school instead of Arcane; its "
            "damage remains rank% of that cast and cannot itself echo."},
        {1003, PerkCategory::Offensive, "Severing Line",
            "First direct hit on a target above 80% health places an Open Seam for 6 seconds; your next three direct "
            "hits against it gain 20% damage. One application per target per 12 seconds.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.severing_line",
            20, 100, 100, false, "Unbroken Opening",
            "If an Open Seam target dies before all three charges are used, the remaining charges transfer once to "
            "the next hostile you directly hit within 6 seconds; no new charges are created."},
        {1004, PerkCategory::Offensive, "Finishing Knot",
            "A resource-spending finisher against a target below 35% health gains 20% direct damage; one proc per "
            "target per 8 seconds. No benefit for free or triggered finishers.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.finishing_knot",
            20, 100, 100, false, "Executioner's Thread",
            "Your own bleed or damage-over-time effect on the target also qualifies it for the finisher, even above "
            "the health threshold; the same 8-second target cooldown applies."},
        {1005, PerkCategory::Offensive, "Fracture Point",
            "Your critical hit marks the target for 5 seconds; your next noncritical direct hit consumes the mark for "
            "20% damage. The mark cannot refresh itself.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.fracture_point",
            20, 100, 100, false, "Crack in the Guard",
            "A marked target's death transfers the unspent mark once to the next hostile you directly hit within 5 "
            "seconds; it cannot refresh or multiply the mark."},
        {1006, PerkCategory::Offensive, "Cinder Link",
            "A Fire hit on a target bearing your Fire periodic aura consumes at most one future tick and releases 20% "
            "of that tick's expected damage immediately; 8-second target cooldown. It does not extend the aura.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.cinder_link",
            20, 100, 100, false, "Living Ember",
            "A qualifying Fire hit may consume a tick from any of your eligible Fire periodic auras on that target, "
            "choosing the soonest tick; still one tick and one 20% release."},
        {1007, PerkCategory::Offensive, "Storm Relay",
            "A direct Nature/Lightning spell can arc to one additional hostile target for 20% of the original hit; "
            "6-second cooldown. No chain from the arc.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.storm_relay",
            20, 100, 100, false, "Conductive Path",
            "The one arc prioritizes a hostile carrying your Nature periodic aura; if none exists, normal target "
            "selection applies. It never adds another arc."},
        {1008, PerkCategory::Offensive, "Frostbite Edge",
            "After you apply a legitimate snare/chill, your next direct Frost hit on that target deals 20% more "
            "damage and consumes only Loom's Shatter Ready marker, not the class snare.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.frostbite_edge",
            20, 100, 100, false, "Winter's Claim",
            "An eligible chill application that fails because the target is snare-immune can still arm the Loom "
            "marker; the direct Frost hit and target cooldown remain unchanged."},
        {1009, PerkCategory::Offensive, "Hexbreaker",
            "Interrupting a cast or dispelling a beneficial enemy aura primes your next direct hit against that enemy "
            "for 20% more damage; 12-second cooldown. The interrupted/dispelled action must succeed.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.hexbreaker",
            20, 100, 100, false, "Broken Incantation",
            "The primer survives an enemy target switch for its remaining duration; your next eligible direct hit "
            "consumes it on the new target instead of losing it."},
        {1010, PerkCategory::Offensive, "Bleed the Pattern",
            "Landing a physical finisher while your own bleed is active causes an immediate bonus bleed tick worth "
            "20% of a normal tick; 8-second target cooldown, no tick-triggered procs.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.bleed_the_pattern",
            20, 100, 100, false, "Open Vein",
            "If your physical finisher refreshes your own bleed, calculate the bonus tick from the pre-refresh bleed "
            "snapshot; no stronger or additional tick is created."},
        {1011, PerkCategory::Offensive, "Precise Loom",
            "Three eligible noncritical direct hits on one target prime your next direct hit with 20 percentage "
            "points of critical-strike chance; the marker is consumed whether or not it crits.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.precise_loom",
            20, 100, 100, false, "Patient Aim",
            "An eligible missed or avoided direct hit does not consume the primed critical-chance marker; the next "
            "landed hit does, with an 8-second expiry."},
        {1012, PerkCategory::Offensive, "Overdraw",
            "Keystone-like bargain: a self-cast ability that spends at least 20% of its native resource pool deals "
            "20% more direct damage, but its resource cost is also 20% higher. No free, triggered, health-cost, or "
            "pet casts.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.overdraw",
            20, 100, 100, false, "Measured Sacrifice",
            "When multiple native resources are spent, the 20%-of-pool trigger checks the resource actually charged "
            "by the spell, not a cheaper secondary cost; damage and cost remain paired."},
        {1013, PerkCategory::Offensive, "Pursuit",
            "Landing four eligible attacks within 10 seconds grants rank% haste for 10 seconds (20% at rank 20); "
            "5-second trigger cooldown. Repeated attacks and target switches count; triggered echoes do not. The "
            "haste buff refreshes rather than stacks.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.pursuit",
            20, 100, 100, false, "Relentless Sequence",
            "Eligible primary- and secondary-class attacks jointly count toward four hits; repeated attacks count, "
            "but triggered echoes and proc-generated hits do not. The 10-second haste duration and 5-second trigger "
            "cooldown remain."},
        {1014, PerkCategory::Offensive, "Armor Unthreader",
            "A successful interrupt or parry primes your next physical hit to ignore 20% of target armor, after "
            "normal penetration limits; 10-second cooldown. No value against armorless targets.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.armor_unthreader",
            20, 100, 100, false, "Sundered Guard",
            "The primer may be spent by a qualifying physical ranged hit as well as melee; armor ignored remains 20% "
            "for that one hit."},
        {1015, PerkCategory::Offensive, "Unravel",
            "Alternating a physical hit and a nonphysical spell builds two Loom-only threads; the next direct hit "
            "consumes both for 20% bonus damage of its original school. It cannot convert spell school or recursively "
            "prime another thread.",
            "Interface\\Icons\\Ability_Warrior_SavageBlow", "perk.unravel",
            20, 100, 100, false, "Crosswoven Strike",
            "A hybrid spell with distinct physical and nonphysical damage components may supply either side of the "
            "alternation, but never both from the same cast."},
        {2016, PerkCategory::Defensive, "Bound Heart",
            "When a direct hit would leave you below 35% health, gain a nonstacking absorb shield equal to 20% of "
            "your maximum health for 6 seconds; 60-second cooldown.",
            "Interface\\Icons\\Spell_Holy_Devotion", "perk.bound_heart_last_refuge",
            20, 100, 100, false, "Last Refuge",
            "The shield can also absorb eligible periodic enemy damage during its 6 seconds; its 20%-maximum-health "
            "pool and 60-second cooldown are unchanged."},
        {2002, PerkCategory::Defensive, "Woven Bulwark",
            "Blocking, dodging, or parrying grants rank% increased total armor (20% at rank 20) for 10 seconds; "
            "nonstacking, 8-second trigger cooldown. Reapplication refreshes duration.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.woven_bulwark",
            20, 100, 100, false, "Hold the Line",
            "The first direct hit you take while the armor buff is active refreshes its 10-second duration once; "
            "total-armor bonus remains rank% and its 8-second activation cooldown is unchanged."},
        {2003, PerkCategory::Defensive, "Elemental Mantle",
            "Taking nonphysical direct damage attunes to that school for 6 seconds; the next hit of the same school "
            "is reduced by 20%. One attunement at a time.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.elemental_mantle",
            20, 100, 100, false, "Adaptive Weave",
            "The stored school can change once if a different nonphysical school hits before the protected hit "
            "occurs; there is still only one 20% reduction."},
        {2004, PerkCategory::Defensive, "Last Hem",
            "A permanent passive at any health percentage delays rank% of each eligible direct hit (20% at rank 20) "
            "into a 4-second damage-over-time ledger. No cooldown or health threshold. Delayed ticks cannot be "
            "delayed again; the ledger preserves total damage rather than deleting it.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.last_hem",
            20, 100, 100, false, "Merciful Delay",
            "Your own effective direct heal may pay down the outstanding delayed-damage ledger before its next tick, "
            "point for point; the permanent stagger still has no cooldown."},
        {2005, PerkCategory::Defensive, "Iron Memory",
            "Each eligible direct hit from the same attacker adds one percentage point of damage reduction, stacking "
            "up to rank% (20% at rank 20); the stack expires after 8 seconds without a qualifying hit. Attacker "
            "change resets stacks until the capstone.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.iron_memory",
            20, 100, 100, false, "Many Blows, One Lesson",
            "Direct hits from multiple attackers may build the same reduction stack; the stack still caps at rank% "
            "and expires after 8 seconds without a hit."},
        {2006, PerkCategory::Defensive, "Spell Lining",
            "Every eligible mana-cost self-cast spell stores rank% of mana actually spent as a personal absorb, "
            "capped at rank% maximum health (20% at rank 20). No cooldown; each new contribution fills the same "
            "capped pool instead of creating another shield. Refunds do not inflate it.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.spell_lining",
            20, 100, 100, false, "Universal Lining",
            "Eligible self-cast abilities paid with another native resource may fill the same absorb pool; no "
            "conversion, extra shield, or cooldown is introduced."},
        {2007, PerkCategory::Defensive, "Surefoot",
            "A root/snare ending naturally or being removed grants 20% movement speed for 3 seconds and 20% shorter "
            "duration on the next eligible movement impairment; 20-second cooldown.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.surefoot",
            20, 100, 100, false, "Unbound Step",
            "A successful friendly dispel of your root or snare also triggers the speed/shortened-impairment package; "
            "it shares the existing 20-second cooldown."},
        {2008, PerkCategory::Defensive, "Guarded Recovery",
            "After taking a direct hit, 20% of post-mitigation damage is recovered as healing over 8 seconds; capped "
            "to 20% maximum health per 8-second window. Not life leech and not triggered by self-damage.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.guarded_recovery",
            20, 100, 100, false, "After the Storm",
            "Leaving combat does not cancel healing already scheduled by Guarded Recovery; no new recovery amount is "
            "added."},
        {2009, PerkCategory::Defensive, "Steady Frame",
            "Standing still for 2 seconds braces you; the next direct hit is reduced by 20%, then the brace breaks. "
            "Moving or crowd control clears it.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.steady_frame",
            20, 100, 100, false, "Stonefast",
            "The braced protection may be consumed by the next eligible periodic enemy-damage tick if that arrives "
            "before a direct hit; only one event receives reduction."},
        {2010, PerkCategory::Defensive, "Reprieve",
            "Crossing below 35% health grants 20% healing received and 20% less damage dealt for 5 seconds; 45-second "
            "cooldown. This is a defensive bargain, not a death cheat.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.reprieve",
            20, 100, 100, false, "Borrowed Breath",
            "A successful direct heal on another player ends the damage-dealt penalty early, but simultaneously ends "
            "the healing-received bonus. No partial buff remains."},
        {2011, PerkCategory::Defensive, "Refracted Ward",
            "Whenever a self-cast absorb shield breaks from enemy damage, reflect rank% of the amount it absorbed to "
            "that attacker, capped at rank% of the original incoming hit (20% at rank 20). No cooldown; each broken "
            "shield can reflect once, and reflections cannot proc.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.refracted_ward",
            20, 100, 100, false, "Shattered Mirror",
            "If the attacker who broke the shield is no longer valid, the one reflection redirects to another "
            "eligible hostile that damaged you during that shield's life; no second reflection or cooldown."},
        {2012, PerkCategory::Defensive, "Splintered Blow",
            "The bonus portion of an enemy critical hit against you is reduced by 20%; a normal hit receives no "
            "benefit. This acts after the core computes the critical portion.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.splintered_blow",
            20, 100, 100, false, "Dulled Edge",
            "The critical-bonus reduction also applies to eligible periodic critical ticks; it still modifies only "
            "the bonus portion, never the base tick."},
        {2013, PerkCategory::Defensive, "Resolute Thread",
            "While stunned, feared, or silenced by an eligible enemy effect, take 20% less direct damage. It neither "
            "shortens boss mechanics nor stacks with another Loom crowd-control guard.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.resolute_thread",
            20, 100, 100, false, "Unbowed",
            "Eligible disarms join stun, fear, and silence as a qualifying control state; the same 20% direct-damage "
            "reduction and no-stacking rule apply."},
        {2014, PerkCategory::Defensive, "Counterweight",
            "Each successful parry or dodge stores one counterweight (one charge maximum); your next eligible attack "
            "consumes it to grant an absorb shield equal to rank% of the avoided hit's estimated damage, capped at "
            "rank% maximum health (20% at rank 20). No cooldown; further avoidance replaces, not stacks, the charge.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.counterweight",
            20, 100, 100, false, "Turning Point",
            "The stored counterweight may be consumed by your next eligible heal on yourself instead of an attack, "
            "creating the same single absorb pool."},
        {2015, PerkCategory::Defensive, "Safe Return",
            "Moving toward a party member below 50% health grants 20% damage reduction until you reach them or use a "
            "hostile ability, maximum 4 seconds; 20-second cooldown. Target and movement are server-checked.",
            "Interface\\Icons\\Ability_Warrior_DefensiveStance", "perk.safe_return",
            20, 100, 100, false, "Guardian's Path",
            "An eligible controlled pet below 50% health may be the destination when no party member qualifies; the "
            "same movement check, 4-second limit, and cooldown apply."},
        {3001, PerkCategory::Support, "Mender's Thread",
            "An effective direct heal on another player leaves a nonstacking 6-second heal-over-time worth 20% of "
            "that heal's effective amount. Reapplying replaces, never adds to, the previous thread.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.menders_thread",
            20, 100, 100, false, "Continuing Care",
            "If the target reaches full health while the thread has scheduled healing left, its unused healing waits "
            "for the next damage event within the existing 6-second window; the total heal budget does not grow."},
        {3002, PerkCategory::Support, "Triage Instinct",
            "Healing an ally below 35% health converts up to 20% of that cast's overheal into a 6-second absorb, "
            "capped at 20% of the ally's maximum health.",
            "Interface\\Icons\\Spell_Holy_Renew", "perk.triage_instinct",
            20, 100, 100, false, "Careful Hands",
            "If the qualifying heal would produce no overheal, the next effective heal you cast on that ally within 6 "
            "seconds may provide the shield instead; only one shield per trigger/cooldown."},
        {3003, PerkCategory::Support, "Shared Pulse",
            "A direct heal on another player empowers their next eligible direct attack or heal by 20%, consumed "
            "within 6 seconds; 15-second target cooldown. A proc-generated heal cannot trigger it.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.shared_pulse",
            20, 100, 100, false, "Shared Calling",
            "The empowered ally may use the one stored payout on an eligible absorb as well as an attack or heal; no "
            "separate second charge is granted."},
        {3004, PerkCategory::Support, "Renewed Weave",
            "Refreshing your own periodic heal in its final 30% duration instantly heals for 20% of its remaining "
            "scheduled healing; refreshes do not extend the original maximum duration.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.renewed_weave",
            20, 100, 100, false, "Second Wind",
            "A refresh caused by your own eligible direct heal may trigger the instant payout, but only when the "
            "periodic heal was already in its final-duration window."},
        {3005, PerkCategory::Support, "Cleansing Hand",
            "A successful hostile-effect dispel grants the cleansed ally a Loom ward absorbing the next hit for up to "
            "20% of their maximum health; 20-second target cooldown. A failed or friendly-buff dispel gives nothing.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.cleansing_hand",
            20, 100, 100, false, "Purifying Ward",
            "The ward may absorb an eligible periodic damage tick before a direct hit; one pool, one consumed event, "
            "unchanged cooldown."},
        {3006, PerkCategory::Support, "Emergency Stitch",
            "An effective direct heal on an ally below 35% health also heals the lowest-health eligible nearby ally "
            "for 20% of the original effective heal; 12-second cooldown. The splash cannot splash again.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.emergency_stitch",
            20, 100, 100, false, "Triage Chain",
            "If no second player is eligible, your controlled pet can receive the one splash; it cannot propagate "
            "from the pet."},
        {3007, PerkCategory::Support, "Rallying Line",
            "Casting an eligible beneficial party aura primes your next support cast within 8 seconds to cost 20% "
            "less of its native resource; 20-second cooldown. It does not alter the underlying aura's permanent "
            "value.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.rallying_line",
            20, 100, 100, false, "Battle Standard",
            "An eligible support aura applied by a secondary-class spell can prime the same cost reduction; there is "
            "still one pending support cast and one cooldown."},
        {3008, PerkCategory::Support, "Concordance",
            "Your effective direct heal on an ally under your absorb restores 20% of that heal's effective amount to "
            "that absorb, without exceeding its original cap; 12-second target cooldown.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.concordance",
            20, 100, 100, false, "Mended Barrier",
            "Effective healing from your own eligible periodic heal may restore the shield, subject to its original "
            "cap and target cooldown."},
        {3009, PerkCategory::Support, "Reserve Thread",
            "When your temporary absorb on another player expires naturally, heal them for 20% of its unused absorb "
            "value, capped at 20% of their maximum health; dispels and replacement do not count.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.reserve_thread",
            20, 100, 100, false, "Final Shelter",
            "If the shield owner dies while unused absorb remains, the one expiry heal is redirected to the "
            "lowest-health living party member in range; no heal fires if no valid recipient exists."},
        {3010, PerkCategory::Support, "Replenishing Hand",
            "An effective direct heal on another player refunds 20% of that spell's actual resource cost to your own "
            "native power type; 8-second cooldown and never more than the cost paid.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.replenishing_hand",
            20, 100, 100, false, "Conservation",
            "A resource-free heal can consume a previously stored paid-cost refund from one eligible spell within 8 "
            "seconds; it cannot manufacture or exceed that actual paid cost."},
        {3011, PerkCategory::Support, "Long Reach",
            "Healing or shielding an ally at least 25 yards away grants your next eligible support spell 20% more "
            "cast range for 8 seconds; 15-second cooldown, with target/range checks still performed by the server.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.long_reach",
            20, 100, 100, false, "Far-Sight Aid",
            "A qualifying shield at range can prime a heal, and a qualifying heal can prime a shield; the existing "
            "one-cast range modifier is unchanged."},
        {3012, PerkCategory::Support, "Steadfast Ally",
            "Applying an eligible support aura to another player adds a separate one-hit Loom ward that reduces their "
            "next direct hit by 20%; 20-second target cooldown. The original class aura is never consumed.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.steadfast_ally",
            20, 100, 100, false, "Shared Vigil",
            "If the protected ally avoids the next direct hit, the one-hit ward remains until its normal expiry; it "
            "is consumed only by damage actually taken."},
        {3013, PerkCategory::Support, "Restorative Rhythm",
            "Three distinct eligible support actions within 10 seconds grant your next direct heal 20% faster cast "
            "time; consumed within 8 seconds, 20-second cooldown. Triggered spells cannot count as actions.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.restorative_rhythm",
            20, 100, 100, false, "Threefold Rite",
            "The three support actions may come from different primary/secondary-class schools; duplicate spell IDs "
            "still count once and no triggered action counts."},
        {3014, PerkCategory::Support, "Safeguard",
            "Healing an ally below 50% health gives a different nearby ally an absorb worth 20% of the effective "
            "heal, capped at 20% of that ally's maximum health; 15-second cooldown.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.safeguard",
            20, 100, 100, false, "Chosen Shelter",
            "The recipient of the one absorb is the lowest-health eligible ally other than the healed target, rather "
            "than the first ally found; the absorb amount and cooldown do not change."},
        {3015, PerkCategory::Support, "Teamwork",
            "Damaging an enemy bearing an ally's eligible debuff primes your next effective heal or shield on that "
            "ally for 20% greater value; consumed within 8 seconds, 15-second cooldown. The ally/debuff owner must "
            "resolve unambiguously.",
            "Interface\\Icons\\Spell_Holy_GreaterHeal", "perk.teamwork",
            20, 100, 100, false, "United Front",
            "An ally's eligible crowd-control aura can serve as the qualifying debuff as well as a damage debuff; the "
            "same ally and one pending payout must be unambiguous."},
        {5001, PerkCategory::Utility, "Farstrider",
            "Gain rank% movement speed (20% at rank 20) outside combat, with no travel-distance or stopping "
            "condition. The bonus ends only on entering combat and returns on leaving combat; respects the server's "
            "speed cap.",
            "Interface\\Icons\\Ability_Rogue_Sprint", "perk.farstrider",
            20, 100, 100, false, "Trailblazer",
            "The out-of-combat movement bonus also applies to nearby party members who lack their own Farstrider "
            "bonus; it ends for each recipient on entering combat and never stacks with another speed source beyond "
            "core rules."},
        {5002, PerkCategory::Utility, "Field Scholar",
            "+1% normal XP per rank from eligible quests and exploration, up to 20%.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.field_scholar",
            20, 100, 100, true, "Lesson Remembered",
            "At the level cap, eligible quest/exploration objectives that would normally award XP may still credit "
            "Loom XP from the server's pre-conversion XP amount; no normal XP or second Loom credit is manufactured."},
        {5003, PerkCategory::Utility, "Loom Surveyor",
            "All eligible attunable items gain attunement progress rank% faster (20% at rank 20), not only first-time "
            "items. Does not increase inherited stat percentages or duplicate progress events; requires the "
            "attunement module's authoritative event.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.loom_surveyor",
            20, 100, 100, false, "Appraiser's Eye",
            "The attunement-speed bonus remains tied to each item's authoritative progress when it moves between "
            "equipped and inventory slots; changing slots never replays or duplicates progress."},
        {5004, PerkCategory::Utility, "World Harvester",
            "Automatically interact with and loot eligible containers, chests, and resource nodes within the "
            "configurable server-authoritative base radius; radius increases 1% per rank (20% at rank 20). Normal "
            "ownership, skill, lock, quest, combat, and inventory rules still apply; no remote-loot bypass. Replaces "
            "Patient Gatherer.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.world_harvester",
            20, 100, 100, false, "Bountiful Reach",
            "Eligible nearby lootables that fail only because bags are full are queued for one retry when space "
            "opens; the queue rechecks ownership, distance, and eligibility and never takes an item twice."},
        {5005, PerkCategory::Utility, "Trail Reader",
            "Toward an eligible undiscovered meeting-stone checkpoint or flight path, gain rank% out-of-combat "
            "movement speed (20% at rank 20) while moving toward the server-validated destination. Ends on combat or "
            "arrival; it does not itself unlock teleportation.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.trail_reader",
            20, 100, 100, false, "Marked Route",
            "The nearest eligible undiscovered stone or flight path may be marked on the map; the speed bonus still "
            "applies only while traveling toward that validated node outside combat."},
        {5006, PerkCategory::Utility, "Swift Recovery",
            "Leaving combat starts a 10-second recovery that heals rank% of your missing health in total (20% at rank "
            "20); damage or re-entering combat cancels it. No cooldown.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.swift_recovery",
            20, 100, 100, false, "Quiet Breath",
            "A non-damaging self-cast support ability no longer cancels recovery; incoming damage and combat entry "
            "still do."},
        {5007, PerkCategory::Utility, "Efficient Transit",
            "Eligible mount casts are instant wherever mounting is normally legal. Ground and flying mount speeds "
            "each gain rank% (20% at rank 20), subject to movement caps and zone/flying permission checks. No trigger "
            "cooldown.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.efficient_transit",
            20, 100, 100, false, "Saddle Memory",
            "Switching between eligible ground and flying mounts remains instant where the destination zone permits "
            "that mount; it never grants flight in a forbidden zone or stacks mount-speed bonuses above the core cap."},
        {5008, PerkCategory::Utility, "Spare Thread",
            "Each time you take qualifying damage, repair every equipped armor piece and weapon by rank% of its "
            "maximum durability (20% at rank 20), up to full durability; the capstone makes that repair full "
            "immediately. No repair-cost debit or cooldown is assumed in this design.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.spare_thread",
            20, 100, 100, false, "Last Stitch",
            "On each qualifying damage event, equipped armor and weapons are repaired to full durability rather than "
            "only by rank% of maximum durability. This is the user's explicit rank-20 full-repair capstone."},
        {5009, PerkCategory::Utility, "Cartographer",
            "Increase the detection radius for eligible undiscovered meeting-stone checkpoints and flight paths by "
            "rank% (20% at rank 20). The map shows only server-authorized travel nodes; discovery and teleport "
            "unlocks remain separate.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.cartographer",
            20, 100, 100, false, "Known Roads",
            "The map distinguishes discovered, undiscovered, and Wayfinder-unlocked travel nodes; displaying a node "
            "never grants permission to teleport there."},
        {5010, PerkCategory::Utility, "Field Medic",
            "Completing an eligible bandage channel on another player leaves a 6-second heal-over-time worth 20% of "
            "the bandage's effective healing; one active bandage thread per target.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.field_medic",
            20, 100, 100, false, "Field Dressing",
            "The bandage thread may wait through full-health time and pay out on later damage within its existing "
            "6-second window; total healing is unchanged."},
        {5011, PerkCategory::Utility, "Quiet Footfall",
            "Standing still for 2 seconds outside combat reduces eligible creature detection distance against you by "
            "20% until you move or use a hostile action; disabled in PvP and never bypasses scripted aggro.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.quiet_footfall",
            20, 100, 100, false, "Shadowed Passage",
            "The reduced-detection state survives eligible nonhostile interactions, but movement and hostile actions "
            "still end it and scripted aggro is never altered."},
        {5012, PerkCategory::Utility, "Durable Kit",
            "After recovering your own corpse, reduce the next eligible death's normal equipment durability loss by "
            "20%; consumed only by a loss event, no PvP or repair refund.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.durable_kit",
            20, 100, 100, false, "Reclaimed Kit",
            "The saved durability-loss reduction follows the character through logout until consumed by one eligible "
            "death; it cannot transfer to another character or account."},
        {5013, PerkCategory::Utility, "Provisioner",
            "Eligible beneficial food and elixir effects gain rank% duration and rank% effect strength (20% each at "
            "rank 20); only approved numeric aura effects qualify, and consumable copies do not stack.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.provisioner",
            20, 100, 100, false, "Prepared Table",
            "Beneficial feast and multi-serving elixir effects join single-serving food/elixirs where their auras are "
            "eligible; each recipient gets no more than rank% extra duration and rank% extra effect strength."},
        {5014, PerkCategory::Utility, "Salvage Sense",
            "Eligible material-yield events have rank% chance (20% at rank 20) to grant one extra approved material "
            "allotment; one roll per source event, separate from base loot/craft rolls. The capstone adds a distinct "
            "crafting windfall below.",
            "Interface\\Icons\\INV_Misc_Book_09", "perk.salvage_sense",
            20, 100, 100, false, "Masterwork Windfall",
            "On an eligible completed material-producing craft or refinement, a separate 10% capstone roll yields "
            "four times the normal material output and refunds all materials consumed by that action. This explicitly "
            "exceeds the ordinary 20% ceiling and must be atomic, source-limited, and audit-logged; no partial refund "
            "on a failed action."},
        {5016, PerkCategory::Utility, "Carrion Dividend",
            "Each rank adds 10% to eligible stackable items on your solo creature corpses. Fractional bonuses "
            "roll once when loot is generated. No money, quest items, limited items, or group loot.",
            "Interface\\Icons\\INV_Misc_Bag_10", "perk.carrion_dividend",
            20, 100, 100, true, "Full Harvest",
            "Eligible quantities reach 300% of their original count, limited by the native loot-slot capacity."},
