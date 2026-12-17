import re
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MIGRATION = ROOT / "data/sql/updates/pending_db_characters/rev_20261124_01_loom_world_respawn.sql"
DB = ROOT / "src/server/database/Database/Implementation/CharacterDatabase.cpp"


class TierStorage(unittest.TestCase):
    def test_outdoor_layer_has_separate_registry_and_lifecycle(self):
        source = (ROOT / "src/server/game/Maps/MapMgr.cpp").read_text()
        allocator = source.split("Map* MapMgr::PrepareTormentWorldMap(", 1)[1].split("\n}", 1)[0]
        self.assertIn("_tormentWorldMaps.find(mapId)", allocator)
        self.assertIn("Map::WorldRespawnTier::TormentI", allocator)
        self.assertLess(allocator.index("LoadRespawnTimes()"), allocator.index("_tormentWorldMaps.emplace"))
        update = source.split("void MapMgr::Update(", 1)[1].split("\n}", 1)[0]
        self.assertIn("SnapshotTormentWorldMaps()", update)
        unload = source.split("void MapMgr::UnloadAll()", 1)[1].split("\n}", 1)[0]
        self.assertIn("_tormentWorldMaps.clear()", unload)

    def test_torment_lookup_requires_exact_instance(self):
        source = (ROOT / "src/server/game/Maps/MapMgr.cpp").read_text()
        self.assertIn("layer->second->GetInstanceId() == instanceId", source)
        find = source.split("Map* MapMgr::FindMap(", 1)[1].split("\n}", 1)[0]
        self.assertLess(find.index("FindTormentWorldMap(mapid, instanceId)"), find.index("FindBaseMap(mapid)"))
        self.assertIn("instanceId == 0 ? map : nullptr", find)

    def test_worldport_resolves_and_consumes_the_prepared_layer(self):
        source = (ROOT / "src/server/game/Handlers/MovementHandler.cpp").read_text()
        ack = source.split("void WorldSession::HandleMoveWorldportAck()", 1)[1].split("\n}", 1)[0]
        self.assertLess(ack.index("TakeTormentTransferInstance()"), ack.index("FindMap(loc.GetMapId(), tormentInstance)"))
        self.assertIn("if (tormentInstance && (!newMap || !newMap->IsTormentWorldLayer()))", ack)

    def test_layer_does_not_bind_normal_zone_controllers(self):
        source = (ROOT / "src/server/game/Entities/Object/Object.cpp").read_text()
        body = source.split("void WorldObject::SetZoneScript()", 1)[1].split("\n}", 1)[0]
        guard = re.search(r"if\s*\(map->IsTormentWorldLayer\(\)\)\s*\{\s*ClearZoneScript\(\);\s*return;\s*\}", body)
        self.assertIsNotNone(guard)
        for callback in ("GetBattlefieldToZoneId(", "sOutdoorPvPMgr->GetZoneScript("):
            self.assertLess(guard.end(), body.index(callback))

    def test_map_routes_tier_before_native_storage(self):
        source = (ROOT / "src/server/game/Maps/Map.cpp").read_text()
        routes = [
            ("SaveCreatureRespawnTime", "WriteWorldTierRespawn(SPAWN_TYPE_CREATURE, spawnId, respawnTime)", "CHAR_REP_CREATURE_RESPAWN"),
            ("RemoveCreatureRespawnTime", "WriteWorldTierRespawn(SPAWN_TYPE_CREATURE, spawnId, 0)", "CHAR_DEL_CREATURE_RESPAWN"),
            ("SaveGORespawnTime", "WriteWorldTierRespawn(SPAWN_TYPE_GAMEOBJECT, spawnId, respawnTime)", "CHAR_REP_GO_RESPAWN"),
            ("RemoveGORespawnTime", "WriteWorldTierRespawn(SPAWN_TYPE_GAMEOBJECT, spawnId, 0)", "CHAR_DEL_GO_RESPAWN"),
            ("LoadRespawnTimes", "CHAR_SEL_LOOM_WORLD_RESPAWN", "CHAR_SEL_CREATURE_RESPAWNS"),
            ("DeleteRespawnTimes", "CHAR_CLEAR_LOOM_WORLD_RESPAWN", "DeleteRespawnTimesInDB"),
        ]
        for method, tier_action, native_action in routes:
            with self.subTest(method=method):
                body = source.split(f"void Map::{method}(", 1)[1].split("\n}", 1)[0]
                guard = "if (_worldRespawnTier == WorldRespawnTier::TormentI)"
                self.assertIn(guard, body)
                tier = body.split(guard, 1)[1].split(native_action, 1)[0]
                self.assertIn(native_action, body)
                self.assertIn(tier_action, tier)
                self.assertIn("return;", tier.split(tier_action, 1)[1])

    def test_native_cleanup_restart_replace_and_scoped_removals(self):
        self.assertTrue(MIGRATION.is_file(), "missing dedicated tier table")
        statements = dict(re.findall(r'PrepareStatement\(CHAR_(\w+_LOOM_WORLD_RESPAWN),\s*"([^"]+)"', DB.read_text()))
        self.assertEqual(set(statements), {p + "_LOOM_WORLD_RESPAWN" for p in ("REP", "SEL", "DEL", "CLEAR")})
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "respawns.sqlite"
            with closing(sqlite3.connect(path)) as db:
                db.executescript(MIGRATION.read_text().replace(" ENGINE=InnoDB", ""))
                db.executescript("CREATE TABLE instance(id INTEGER);"
                                 "CREATE TABLE creature_respawn(instanceId INTEGER, guid INTEGER);"
                                 "CREATE TABLE gameobject_respawn(instanceId INTEGER, guid INTEGER);"
                                 "INSERT INTO instance VALUES(7);"
                                 "INSERT INTO creature_respawn VALUES(0, 42), (7, 42), (99, 42);"
                                 "INSERT INTO gameobject_respawn VALUES(0, 42), (7, 42), (99, 42);")
                write = statements["REP_LOOM_WORLD_RESPAWN"]
                for row in [(0, 1, 0, 42, 111), (0, 1, 1, 42, 222), (1, 1, 0, 42, 333), (0, 1, 0, 42, 444)]:
                    db.execute(write, row)
                cleanup = (ROOT / "src/server/game/Instances/InstanceSaveMgr.cpp").read_text()
                for table in ("creature_respawn", "gameobject_respawn"):
                    db.execute(re.search(r'DirectExecute\("(DELETE FROM ' + table + r' WHERE instanceId > 0[^"]+)"', cleanup)[1])
                db.commit()
            with closing(sqlite3.connect(path)) as db:
                load = lambda m: sorted(db.execute(statements["SEL_LOOM_WORLD_RESPAWN"], (m, 1)))
                self.assertEqual(load(0), [(0, 42, 444), (1, 42, 222)])
                db.execute(statements["DEL_LOOM_WORLD_RESPAWN"], (0, 1, 0, 42))
                self.assertEqual(load(0), [(1, 42, 222)])
                db.execute(statements["CLEAR_LOOM_WORLD_RESPAWN"], (0, 1))
                self.assertEqual(load(0), [])
                self.assertEqual(load(1), [(0, 42, 333)])
                for table in ("creature_respawn", "gameobject_respawn"):
                    self.assertEqual(list(db.execute(f"SELECT * FROM {table} ORDER BY instanceId")), [(0, 42), (7, 42)])


if __name__ == "__main__":
    unittest.main()
