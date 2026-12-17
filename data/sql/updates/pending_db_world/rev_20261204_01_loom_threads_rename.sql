-- The spendable resource is Loom Threads. Command names stay unchanged for
-- macro and documentation compatibility.
DELETE FROM `command` WHERE `name` IN ('loomwallet', 'loommode', 'loomaddxp');
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('loomwallet', 0, 'Syntax: .loomwallet\nShow the selected Loom Threads wallet and the separate character and account balances.'),
('loommode', 0, 'Syntax: .loommode character|account\nSelect the wallet for future Loom Threads awards and purchases. Existing balances are not transferred.'),
('loomaddxp', 2, 'Syntax: .loomaddxp <1-1000000>\nGrant Loom Threads to your own currently selected wallet. Does not award leveling XP.');
