# Dual-Class identity and resource contract

The ordered pair (primary class ID, secondary class ID) selects a unique display name. Reversing the pair selects a different name. Preserve the native primary class ID for character enumeration, progression, equipment and spells. Characters with no active pairing retain the native label. Initial proposed names: Mage/Warrior = Spellblade; Warrior/Mage = Runebreaker.

Use one versioned catalog for both character sheet and character selection; validate coverage against the playable CoAC roster, nonempty names, and uniqueness before release. Resolve by character identity, not roster position. Verify a supported pre-login delivery path on this client before any wire-format change. The in-world addon cannot be the sole authority for a freshly installed client. Never append unknown fields to the stock character enumeration packet.

Secondary abilities spend the primary resource. Recommended policy: resolve native costs including rank and modifiers, convert through explicit resource-pair rules, round once in native units, and use the resolved cost for validation, tooltip and debit. Preserve primary spell costs. Explicitly define rune, finisher, generator, form and channel behavior before enabling affected spells. Never silently turn an unsupported cost into a free cast.

Solo acceptance: select a pair, compare sheet and roster after logout, relog, verify a secondary cast charges the displayed cost once and an unaffordable cast charges nothing. Repeat with the reverse pair on a second character using the same account. Disable pairing and confirm native names return on both screens. Repeat roster verification with a clean client cache.
