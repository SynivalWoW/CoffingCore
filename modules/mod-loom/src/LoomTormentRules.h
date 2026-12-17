#pragma once

#include <cstdint>
#include <string_view>

namespace Loom::Torment
{
// Deliberately unrelated to native dungeon/raid Difficulty.
enum class Tier : std::uint8_t { Normal, I, II, III, IV, V, VI, VII, VIII, IX, X };

struct Conditions
{
    bool alive;
    bool inCombat;
    bool inTransit;
    bool publicWorldMap;
    bool resting;
};

enum class Decision { Invalid, AlreadyActive, Dead, Combat, Transit, UnsupportedMap, NotResting, Eligible };

constexpr bool ParseWireTier(std::string_view wire, Tier& tier)
{
    if (wire.empty() || wire.size() > 2 || (wire.size() > 1 && wire.front() == '0'))
        return false;

    unsigned value = 0;
    for (char digit : wire)
    {
        if (digit < '0' || digit > '9')
            return false;
        value = value * 10 + unsigned(digit - '0');
    }

    if (value < 1 || value > 11)
        return false;

    tier = Tier(value - 1);
    return true;
}

constexpr Decision Decide(std::string_view wire, Tier active, Conditions state)
{
    Tier requested{Tier::Normal};
    if (!ParseWireTier(wire, requested))
        return Decision::Invalid;

    if (requested == active)
        return Decision::AlreadyActive;
    if (!state.alive)
        return Decision::Dead;
    if (state.inCombat)
        return Decision::Combat;
    if (state.inTransit)
        return Decision::Transit;
    if (!state.publicWorldMap)
        return Decision::UnsupportedMap;
    if (!state.resting)
        return Decision::NotResting;
    return Decision::Eligible;
}

constexpr std::string_view DecisionMessage(Decision decision)
{
    switch (decision)
    {
        case Decision::Invalid: return "Unknown difficulty. Choose Normal or Torment I through X.";
        case Decision::AlreadyActive: return "This tier is already active; your difficulty has not changed.";
        case Decision::Dead: return "You must be alive.";
        case Decision::Combat: return "Leave combat first.";
        case Decision::Transit: return "Finish travel or transfer first.";
        case Decision::UnsupportedMap: return "Return to the public world first.";
        case Decision::NotResting: return "Visit a rested city or inn.";
        case Decision::Eligible: return "Transfer accepted; your difficulty changes when you arrive.";
    }
    return "Tier unavailable.";
}
}
