UPDATE `customs`.`loom_stronghold_expansion_gameobjects`
SET `rotation3` = 0
WHERE `rotation3` = 1;

UPDATE `customs`.`loom_stronghold_gameobject_template`
SET `rotation3` = 0
WHERE `rotation3` = 1;