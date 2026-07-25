-- CoffingQuest: remove the former global Hunter "Requires No Ammo" grant.
--
-- Spell 46699 is still supplied normally by items such as Thori'dal; this
-- removes only the persisted character spell that prevented players from
-- selecting arrows or bullets in the ammunition slot. Players should relog
-- after this update has been applied.

DELETE FROM `character_spell` WHERE `spell` = 46699;
