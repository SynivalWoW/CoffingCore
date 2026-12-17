#ifndef LOOM_DUAL_CLASS_RULES_H
#define LOOM_DUAL_CLASS_RULES_H

#include <charconv>
#include <cstdint>
#include <limits>
#include <optional>
#include <string_view>

namespace Loom::DualClass
{
constexpr std::uint32_t LastClass = 32;

struct Selection
{
    std::uint32_t primaryClass;
    std::uint32_t secondaryClass;
    std::uint32_t revision;
};

struct SelectionRequest
{
    std::uint32_t expectedRevision;
    std::uint32_t secondaryClass;
};

enum class ChangeResult
{
    Ok,
    Unavailable,
    Stale,
    Blocked,
    Class,
    Unchanged
};

inline std::optional<SelectionRequest> ParseSelectionRequest(std::string_view body)
{
    std::size_t const separator = body.find('\t');
    if (separator == std::string_view::npos)
        return std::nullopt;

    auto parse = [](std::string_view token, std::uint32_t& value)
    {
        if (token.empty() || token.front() < '0' || token.front() > '9' ||
            (token.size() > 1 && token.front() == '0'))
            return false;

        auto const [end, error] = std::from_chars(token.data(), token.data() + token.size(), value);
        return error == std::errc{} && end == token.data() + token.size();
    };

    SelectionRequest request{};
    if (!parse(body.substr(0, separator), request.expectedRevision) ||
        !parse(body.substr(separator + 1), request.secondaryClass) || request.secondaryClass > LastClass)
        return std::nullopt;
    return request;
}

constexpr bool IsValidPair(std::uint32_t primary, std::uint32_t secondary)
{
    return primary > 0 && primary <= LastClass && secondary <= LastClass && primary != secondary;
}

constexpr std::uint32_t ActiveSecondaryClass(std::uint32_t nativeClass, Selection const& selection)
{
    if (selection.primaryClass != nativeClass || !IsValidPair(nativeClass, selection.secondaryClass))
        return 0;
    return selection.secondaryClass;
}

// The caller supplies the active spec belonging to this secondary, not the native spec slot.
constexpr bool SecondaryGrantEligible(std::uint32_t secondary, std::uint32_t ownerClass,
    std::uint32_t selectedSpec, std::uint32_t requiredSpec)
{
    return secondary && secondary <= LastClass && secondary == ownerClass &&
        (!requiredSpec || selectedSpec == requiredSpec);
}

constexpr ChangeResult CheckSelectionChange(Selection const& current, SelectionRequest const& request,
    std::uint32_t nativeClass, bool allowedState, bool availableClass)
{
    if (request.expectedRevision != current.revision)
        return ChangeResult::Stale;
    if (!allowedState)
        return ChangeResult::Blocked;
    if (!IsValidPair(nativeClass, request.secondaryClass) || !availableClass)
        return ChangeResult::Class;
    if (current.primaryClass == nativeClass && current.secondaryClass == request.secondaryClass)
        return ChangeResult::Unchanged;
    if (current.revision == std::numeric_limits<std::uint32_t>::max())
        return ChangeResult::Unavailable;
    return ChangeResult::Ok;
}
}

#endif
