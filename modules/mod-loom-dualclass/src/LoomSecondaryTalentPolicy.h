#ifndef LOOM_SECONDARY_TALENT_POLICY_H
#define LOOM_SECONDARY_TALENT_POLICY_H

#include <charconv>
#include <cmath>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <string_view>

namespace Loom::SecondaryTalents
{
using U32 = std::uint32_t;
struct HeroBudget { U32 ability, talent; };
constexpr bool IsSecondaryEssenceRow(U32 owner, U32 mode, U32 wildcard, U32 extra, U32 other)
{
    return owner >= 1 && owner <= 11 && !mode && !extra && !other && wildcard == U32(owner == 10);
}
class HeroBudgetTable
{
    std::map<U32, HeroBudget> levels;
    bool valid = true;
public:
    bool Add(U32 level, U32 ability, U32 talent)
    {
        valid = valid && level && level <= 255 && levels.emplace(level, HeroBudget{ability, talent}).second;
        return valid;
    }
    std::optional<HeroBudget> At(U32 level) const
    {
        auto it = levels.upper_bound(level);
        if (!valid || it == levels.begin()) return {};
        return (--it)->second;
    }
};
struct State { U32 secondary, dual, revision, spec; };
struct Request { U32 dual, revision, secondary, spec; };

inline U32 NativePoints(U32 secondary, U32 level, bool ebonHold, float rate)
{
    // Wildcard Hero (10) is not a stock native tree. Primary bonuses and quest
    // rewards have no secondary ownership and are deliberately not copied.
    if (!secondary || secondary == 10 || secondary > 11 || !std::isfinite(rate) || rate <= 0)
        return 0;
    U32 const threshold = secondary == 6 && ebonHold ? 55 : 9;
    float const total = (level > threshold ? level - threshold : 0) * rate;
    return total >= float(std::numeric_limits<U32>::max()) ? std::numeric_limits<U32>::max() : U32(total);
}

inline std::optional<Request> Parse(std::string_view body)
{
    Request r{};
    for (U32* out : {&r.dual, &r.revision, &r.secondary, &r.spec})
    {
        auto const end = body.find('\t');
        if ((end == body.npos) != (out == &r.spec))
            return {};
        auto token = body.substr(0, end);
        if (token.empty() || (token.size() > 1 && token[0] == '0'))
            return {};
        auto [ptr, ec] = std::from_chars(token.data(), token.data() + token.size(), *out);
        if (ec != std::errc{} || ptr != token.data() + token.size())
            return {};
        if (end != body.npos)
            body.remove_prefix(end + 1);
    }
    return r.secondary && r.secondary <= 32 && r.dual && r.spec ? std::optional<Request>(r) : std::nullopt;
}

constexpr std::string_view Check(State const& s, Request const& r, bool allowed, bool owned)
{
    if (s.secondary != r.secondary || s.dual != r.dual || s.revision != r.revision)
        return "stale";
    if (!allowed) return "blocked";
    if (!owned) return "invalid";
    if (s.spec == r.spec) return "unchanged";
    return s.revision == std::numeric_limits<U32>::max() ? "unavailable" : "ok";
}
}
#endif
