-- mod-loom — Challenges catalog (world DB). Read by LoomChallenges.cpp at startup
-- and served to the client as SS 2800 "<id>,<name>,<groupId>,<active>,<completions>;...".
-- group_id != 0 marks a mutual-exclusivity group: only one challenge per group may be
-- active on a character at a time (group 0 = ungrouped, freely stackable alongside others).
-- Names must NOT contain ',' ';' '|' or tabs (they travel inside the wire list body);
-- the server sanitizes on load anyway. `comment` is operator documentation only —
-- v1 enforcement is honor-system (persistence + flags), so the rules live here as text.
CREATE TABLE IF NOT EXISTS `mod_loom_challenges` (
  `id`       INT UNSIGNED  NOT NULL,
  `name`     VARCHAR(64)   NOT NULL,
  `group_id` INT UNSIGNED  NOT NULL DEFAULT 0,
  `comment`  VARCHAR(255)  NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_challenges`;
INSERT INTO `mod_loom_challenges` (`id`,`name`,`group_id`,`comment`) VALUES
(1,'Self-Found',1,'Equip only what you loot, craft, or earn from quests. No auction house, no trading, no mail from other characters.'),
(2,'Iron Soul',1,'Self-Found rules plus: white/grey gear only, no elixirs/flasks/potions except quest items, no dungeons or raids while leveling.'),
(3,'Penniless Wanderer',1,'Never spend a single copper — no vendor purchases, no repairs, no flight paths, no training fees beyond class skills.'),
(4,'Hardcore',2,'One life. Any death ends the challenge — stop it (or delete the character) on death.'),
(5,'Second Wind',2,'Three lives. The third death ends the challenge.'),
(6,'Pacifist Pilgrim',0,'Level through quests, exploration, gathering, and discovery — avoid killing whenever the game allows it.'),
(7,'Lone Wolf',3,'Never join a party or raid. All content must be soloed.'),
(8,'Silent Hermit',3,'Lone Wolf rules plus: no guild, no trades, no duels — a fully solitary journey.'),
(9,'Slow and Steady',4,'No heirlooms, no experience boosts, no rested-XP camping — level on raw world experience only.'),
(10,'Trial of Haste',4,'Reach the level cap with fewer than 3 days of /played time.'),
(11,'Barefist Brawler',0,'No weapons equipped — fists, spells, and wands-off. Off-hands and shields are allowed.'),
(12,'Threadbare Ascetic',0,'Cloth armor or empty in every armor slot, regardless of your class proficiencies.');
