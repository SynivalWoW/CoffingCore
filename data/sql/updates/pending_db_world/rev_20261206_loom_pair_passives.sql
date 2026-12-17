REPLACE INTO `spell_dbc`
(`ID`, `Attributes`, `CastingTimeIndex`, `DurationIndex`, `RangeIndex`, `SpellIconID`, `SchoolMask`,
 `SpellLevel`, `BaseLevel`, `Effect_1`, `EffectDieSides_1`, `EffectBasePoints_1`, `EffectAura_1`,
 `ImplicitTargetA_1`, `Name_Lang_enUS`, `Name_Lang_Mask`, `Description_Lang_enUS`, `Description_Lang_Mask`)
VALUES
(129380, 64, 1, 0, 1, 2023, 1, 1, 1, 6, 1, 0, 4, 1,
 'Duality of the Pair', 1, 'Your paired classes increase each selected main stat by 5%.', 1),
(129381, 64, 1, 0, 1, 2023, 1, 1, 1, 6, 1, 0, 4, 1,
 'Duality: Might', 1, 'Your primary class contributes its selected main stat to the pair bonus.', 1),
(129382, 64, 1, 0, 1, 2023, 1, 1, 1, 6, 1, 0, 4, 1,
 'Duality: Grace', 1, 'Your secondary class contributes its selected main stat to the pair bonus.', 1);
