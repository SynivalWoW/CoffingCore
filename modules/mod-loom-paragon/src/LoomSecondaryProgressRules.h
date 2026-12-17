#ifndef LOOM_SECONDARY_PROGRESS_RULES_H
#define LOOM_SECONDARY_PROGRESS_RULES_H

#include <cstdint>
#include <limits>
#include <optional>
#include <string>

namespace Loom::SecondaryProgress
{
// 2968 is the secondary track snapshot. The addon treats the body "0" as "no
// secondary track"; otherwise it is six tab-separated fields.
inline constexpr std::uint32_t SnapshotOpcode = 2968;
inline constexpr std::uint32_t PersistIntervalMs = 5000;
inline constexpr std::uint32_t SendIntervalMs = 500;

struct Snapshot
{
    std::uint8_t classId;
    std::uint8_t level;
    std::uint64_t xp;
    std::uint64_t nextXp;
    std::uint8_t maxLevel;
};

inline std::string SnapshotBody(std::optional<Snapshot> const& snapshot)
{
    if (!snapshot)
        return "0";
    return "1\t" + std::to_string(snapshot->classId) + "\t" + std::to_string(snapshot->level) + "\t" +
        std::to_string(snapshot->xp) + "\t" + std::to_string(snapshot->nextXp) + "\t" +
        std::to_string(snapshot->maxLevel);
}

struct AdvanceResult
{
    std::uint8_t level;
    std::uint64_t xp;
    bool leveled;
    bool atMax;
};

// Advances a stored track by one award. The loop consumes whole levels, stops
// at maxLevel, clears the bar at max, and saturates instead of wrapping.
template <typename NextLevelXp>
inline AdvanceResult Advance(std::uint8_t level, std::uint64_t xp, std::uint64_t amount,
    std::uint8_t maxLevel, NextLevelXp nextLevelXp)
{
    if (level >= maxLevel)
        return AdvanceResult{level, 0, false, true};

    std::uint64_t total = amount > std::numeric_limits<std::uint64_t>::max() - xp
        ? std::numeric_limits<std::uint64_t>::max() : xp + amount;
    bool leveled = false;
    while (level < maxLevel)
    {
        std::uint64_t const next = nextLevelXp(level);
        if (!next || total < next)
            break;
        total -= next;
        ++level;
        leveled = true;
    }
    bool const atMax = level >= maxLevel;
    return AdvanceResult{level, atMax ? 0 : total, leveled, atMax};
}

inline bool PersistDue(bool leveled, std::uint32_t now, std::uint32_t lastPersist)
{
    return leveled || !lastPersist || now - lastPersist >= PersistIntervalMs;
}

inline bool SendDue(bool leveled, std::uint32_t now, std::uint32_t lastSent)
{
    return leveled || !lastSent || now - lastSent >= SendIntervalMs;
}

// The complete Award decision: new track state plus whether the caller must
// persist and send. Award() applies this plan verbatim, so the test drives the
// same branch the server runs.
struct AwardPlan
{
    std::uint8_t level;
    std::uint64_t xp;
    bool leveled;
    bool atMax;
    bool persist;
    bool send;
};

template <typename NextLevelXp>
inline AwardPlan PlanAward(std::uint8_t level, std::uint64_t xp, std::uint64_t amount,
    std::uint8_t maxLevel, std::uint32_t now, std::uint32_t lastPersist,
    std::uint32_t lastSent, NextLevelXp nextLevelXp)
{
    AdvanceResult const advanced = Advance(level, xp, amount, maxLevel, nextLevelXp);
    if (advanced.atMax && !advanced.leveled)
        return AwardPlan{advanced.level, advanced.xp, false, true, false, false};
    return AwardPlan{advanced.level, advanced.xp, advanced.leveled, advanced.atMax,
        PersistDue(advanced.leveled, now, lastPersist),
        SendDue(advanced.leveled, now, lastSent)};
}
}

#endif
