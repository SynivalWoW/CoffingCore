#ifndef MOD_LOOM_CHECKPOINT_CATALOG_H
#define MOD_LOOM_CHECKPOINT_CATALOG_H

#include "LoomCheckpointRules.h"

#include <array>
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace Loom
{
struct CheckpointDestination
{
    float x;
    float y;
    float z;
    float orientation;
};

struct CheckpointDefinition
{
    uint32 id;
    std::string name;
    CheckpointKind kind;
    uint8 faction;
    uint8 minLevel;
    uint32 worldMapId;
    std::optional<CheckpointDestination> destination;
    uint32 gameobjectEntry;
    uint32 gameobjectGuid;
    uint32 taxiNodeId;
    bool enabled;
};

// The caller obtains this from CoAC's live ObjectMgr/DBC stores, never from
// an addon request or imported Ebonhold map pin.
struct CheckpointSource
{
    CheckpointKind kind;
    uint32 id;
    uint32 gameobjectEntry;
    uint32 worldMapId;
    float x;
    float y;
    float z;
};

enum class CheckpointCatalogError : uint8
{
    None,
    InvalidIdentity,
    InvalidKind,
    InvalidFaction,
    InvalidLevel,
    InvalidSource,
    MissingDestination,
    InvalidDestination,
    DuplicateId,
    DuplicateSource
};

// Dungeon/raid stone IDs in the installed Ebonhold v2 checkpoint dataset.
// An ID alone is never sufficient: CoAC must also verify an exact spawned stone.
inline constexpr std::array<uint32, 41> EbonholdStoneIds = {
    10006, 10007, 10008, 10009, 10010, 10011, 10012, 10013, 10014, 10015,
    10016, 10017, 10018, 10019, 10020, 10021, 10022, 10023, 10024, 10025,
    10026, 10027, 10028, 10029, 10030, 10031, 10032, 10033, 10034, 10035,
    10036, 10037, 10038, 10039, 10040, 10041, 10042, 10043, 10044, 10046,
    10047
};

inline bool IsEbonholdStoneId(uint32 id)
{
    return std::binary_search(EbonholdStoneIds.begin(), EbonholdStoneIds.end(), id);
}

inline CheckpointCatalogError ValidateCheckpointDefinition(CheckpointDefinition const& candidate)
{
    if (!IsEbonholdStoneId(candidate.id) || candidate.name.empty())
        return CheckpointCatalogError::InvalidIdentity;
    if (candidate.kind != CheckpointKind::MeetingStone)
        return CheckpointCatalogError::InvalidKind;
    if (candidate.faction > 2)
        return CheckpointCatalogError::InvalidFaction;
    if (!candidate.minLevel)
        return CheckpointCatalogError::InvalidLevel;

    if (!candidate.gameobjectEntry || !candidate.gameobjectGuid || candidate.taxiNodeId)
        return CheckpointCatalogError::InvalidSource;

    if (candidate.enabled && !candidate.destination)
        return CheckpointCatalogError::MissingDestination;
    if (candidate.destination)
    {
        CheckpointDestination const& pos = *candidate.destination;
        if (!std::isfinite(pos.x) || !std::isfinite(pos.y) ||
            !std::isfinite(pos.z) || !std::isfinite(pos.orientation))
            return CheckpointCatalogError::InvalidDestination;
    }
    return CheckpointCatalogError::None;
}

inline CheckpointCatalogError ValidateCheckpointCatalog(std::span<CheckpointDefinition const> candidates)
{
    for (std::size_t i = 0; i < candidates.size(); ++i)
    {
        CheckpointCatalogError const result = ValidateCheckpointDefinition(candidates[i]);
        if (result != CheckpointCatalogError::None)
            return result;
        for (std::size_t j = 0; j < i; ++j)
        {
            if (candidates[i].id == candidates[j].id)
                return CheckpointCatalogError::DuplicateId;
            if (candidates[i].gameobjectGuid == candidates[j].gameobjectGuid)
                return CheckpointCatalogError::DuplicateSource;
        }
    }
    return CheckpointCatalogError::None;
}

inline bool MatchesCheckpointSource(CheckpointDefinition const& candidate, CheckpointSource const& source)
{
    if (ValidateCheckpointDefinition(candidate) != CheckpointCatalogError::None ||
        !candidate.destination || candidate.kind != source.kind ||
        candidate.worldMapId != source.worldMapId)
        return false;
    if (candidate.gameobjectGuid != source.id || candidate.gameobjectEntry != source.gameobjectEntry)
        return false;

    CheckpointDestination const& pos = *candidate.destination;
    float const dx = pos.x - source.x;
    float const dy = pos.y - source.y;
    float const dz = pos.z - source.z;
    return std::isfinite(source.x) && std::isfinite(source.y) && std::isfinite(source.z) &&
        dx * dx + dy * dy + dz * dz <= 625.0f;
}

// Called only after CoAC has populated the world and DBC stores. Any invalid
// row fails the entire load closed; no partially trusted route set is served.
std::vector<CheckpointDefinition> LoadCheckpointCatalog();
}

#endif
