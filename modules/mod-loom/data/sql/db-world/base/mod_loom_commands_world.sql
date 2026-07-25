-- mod-loom — GM/player chat command registrations (acore_world.command)
-- Mirrors the SEC levels in LoomPrestigeCommandScript (LoomPrestige.cpp).
-- security: 0=Player, 1=Moderator, 2=GameMaster, 3=Administrator.
DELETE FROM `command` WHERE `name` IN
  ('loom','loom prestige','loom prestige set','loom prestige status',
   'loom hardcore','loom hardcore grant','loom hardcore revoke',
   'embers','embers status','embers bank');
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('loom',                  0, 'CoffingQuest mod-loom command group.'),
('loom prestige',         0, 'Prestige your character: at max level, reset to level 1, gain +1 account prestige rank, and receive a Token of Prestige. Death never prestiges.'),
('loom prestige set',     2, 'Syntax: .loom prestige set $charname $rank\nSet the prestige rank on the account that owns $charname.'),
('loom prestige status',  0, 'Syntax: .loom prestige status [$charname]\nShow prestige rank and hardcore unlock progress (yours, or $charname''s account).'),
('loom hardcore',         2, 'mod-loom hardcore GM-grant command group.'),
('loom hardcore grant',   2, 'Syntax: .loom hardcore grant $charname [tier 2-5]\nGrant the account that owns $charname hardcore access up to a tier (default 5 = all).'),
('loom hardcore revoke',  2, 'Syntax: .loom hardcore revoke $charname\nRevoke the hardcore grant from the account that owns $charname.'),
('embers',                0, 'Rune Ember wallet: shows Banked / Pending and the bank cost.'),
('embers status',         0, 'Show your Banked / Pending Rune Embers.'),
('embers bank',           0, 'Bank all pending Rune Embers for a 0.1% gold toll (free on prestige).');
