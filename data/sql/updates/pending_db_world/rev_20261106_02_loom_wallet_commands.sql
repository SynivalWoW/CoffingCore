DELETE FROM `command` WHERE `name` IN ('loomwallet', 'loommode');
INSERT INTO `command` (`name`, `security`, `help`) VALUES
('loomwallet', 0, 'Syntax: .loomwallet\nShow the selected Loom XP wallet and the separate character and account balances.'),
('loommode', 0, 'Syntax: .loommode character|account\nSelect the wallet for future Loom XP awards and purchases. Existing balances are not transferred.');
