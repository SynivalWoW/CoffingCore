/*
 * mod-faction-free — loader stub.
 *
 * This module is data-driven (SQL + DBC merges + ALE lua_scripts); the actual
 * cross-faction core behaviour lives in a tiny patch to Player::UpdateZone
 * (src/server/game/Entities/Player/PlayerUpdates.cpp, "CoffingQuest cross-faction"
 * markers). This empty loader exists ONLY so AzerothCore's module discovery
 * (which requires modules/<name>/src) picks the module up and auto-applies its
 * data/sql/db-world/base SQL. Name mandated by the folder: mod-faction-free.
 */
void Addmod_faction_freeScripts()
{
}
