/*
 * mod-loom — LoomCheckpoints.h
 *
 * Project Ebonhold "Checkpoints" — teleport network drawn as clickable pins on
 * the WotLK world map. Checkpoint ids are TaxiNodes.dbc node ids mirrored by the
 * client's hardcoded checkpointDefinitions table (modules/checkpoint/
 * checkpoint_service.lua); the server's own destination data (map/x/y/z/o,
 * req_level, faction) lives in world `mod_loom_checkpoints`, and the unlocked
 * set is persisted per character in characters `character_loom_checkpoints`.
 *
 * Unlock rule (v1): every checkpoint whose faction matches the character's
 * TeamId (or BOTH) auto-unlocks once the character reaches its req_level —
 * evaluated at login and on every level change. Capitals (req_level 1) thus
 * unlock at login per faction; neutral hubs unlock when their level is reached.
 *
 * Speaks the AAM0x9 transport (LoomComm) to the Ebonhold checkpoint client:
 *   CS 800 checkpoints req | 801 use checkpoint
 *   SS 800 unlocked-id snapshot "<id>;<id>;..." (also pushed when the set grows)
 */
#ifndef MOD_LOOM_CHECKPOINTS_H
#define MOD_LOOM_CHECKPOINTS_H

void AddSC_loom_checkpoints();

#endif // MOD_LOOM_CHECKPOINTS_H
