DELETE FROM `command` WHERE `name` = 'loomaddxp';
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('loomaddxp', 2, 'Syntax: .loomaddxp <1-1000000>\nGrant spendable Loom XP to your own currently selected wallet. Does not award leveling XP.');
