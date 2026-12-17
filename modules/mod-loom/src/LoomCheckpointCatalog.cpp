#include "LoomCheckpointCatalog.h"

#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "G3D/Quat.h"
#include "GameObjectData.h"
#include "MapMgr.h"
#include "ObjectMgr.h"
#include "QueryResult.h"

#include <utility>

namespace
{
constexpr std::size_t MaxCheckpointRows = 512;

bool IsCoacSource(Loom::CheckpointDefinition const& checkpoint)
{
    MapEntry const* map = sMapStore.LookupEntry(checkpoint.worldMapId);
    if (!map || map->Instanceable() || !checkpoint.destination)
        return false;

    Loom::CheckpointDestination const& pos = *checkpoint.destination;
    if (!MapMgr::IsValidMapCoord(checkpoint.worldMapId, pos.x, pos.y, pos.z, pos.orientation))
        return false;

    GameObjectData const* spawn = sObjectMgr->GetGameObjectData(checkpoint.gameobjectGuid);
    GameObjectTemplate const* object = sObjectMgr->GetGameObjectTemplate(checkpoint.gameobjectEntry);
    return spawn && object && object->type == GAMEOBJECT_TYPE_MEETINGSTONE &&
        spawn->id == checkpoint.gameobjectEntry &&
        Loom::MatchesCheckpointSource(checkpoint,
            {Loom::CheckpointKind::MeetingStone, checkpoint.gameobjectGuid,
             spawn->id, spawn->mapid, spawn->posX, spawn->posY, spawn->posZ});
}
}

std::vector<Loom::CheckpointDefinition> Loom::LoadCheckpointCatalog()
{
    QueryResult result = WorldDatabase.Query(
        "SELECT checkpoint_id, name, kind, faction, min_level, world_map_id, "
        "destination_x, destination_y, destination_z, destination_o, "
        "gameobject_entry, gameobject_guid, taxi_node_id, enabled "
        "FROM loom_checkpoint WHERE kind = 1 ORDER BY checkpoint_id LIMIT 513");
    if (!result)
        return {};

    std::vector<CheckpointDefinition> checkpoints;
    do
    {
        if (checkpoints.size() >= MaxCheckpointRows)
            return {};

        Field* fields = result->Fetch();
        if (!IsEbonholdStoneId(fields[0].Get<uint32>()))
            continue;
        uint8 const kind = fields[2].Get<uint8>();
        uint8 const enabled = fields[13].Get<uint8>();
        if (kind != 1 || enabled > 1)
            return {};

        bool const anyPosition = !fields[6].IsNull() || !fields[7].IsNull() ||
            !fields[8].IsNull() || !fields[9].IsNull();
        bool const completePosition = !fields[6].IsNull() && !fields[7].IsNull() &&
            !fields[8].IsNull() && !fields[9].IsNull();
        if (anyPosition && !completePosition)
            return {};

        std::optional<CheckpointDestination> destination;
        if (completePosition)
            destination = CheckpointDestination{fields[6].Get<float>(), fields[7].Get<float>(),
                fields[8].Get<float>(), fields[9].Get<float>()};

        CheckpointDefinition checkpoint{
            fields[0].Get<uint32>(), fields[1].Get<std::string>(),
            CheckpointKind::MeetingStone,
            fields[3].Get<uint8>(), fields[4].Get<uint8>(), fields[5].Get<uint16>(),
            destination,
            fields[10].IsNull() ? 0 : fields[10].Get<uint32>(),
            fields[11].IsNull() ? 0 : fields[11].Get<uint32>(),
            fields[12].IsNull() ? 0 : fields[12].Get<uint32>(),
            enabled == 1};
        if (ValidateCheckpointDefinition(checkpoint) != CheckpointCatalogError::None ||
            (checkpoint.enabled && !IsCoacSource(checkpoint)))
            return {};
        checkpoints.push_back(std::move(checkpoint));
    } while (result->NextRow());

    if (ValidateCheckpointCatalog(checkpoints) != CheckpointCatalogError::None)
        return {};
    return checkpoints;
}
