#ifndef MOD_LOOM_CHECKPOINT_REQUEST_H
#define MOD_LOOM_CHECKPOINT_REQUEST_H

#include <charconv>
#include <cstdint>
#include <optional>
#include <string_view>

namespace Loom
{
inline std::optional<std::uint32_t> ParseCheckpointRequest(std::string_view body)
{
    if (body.empty() || body.size() > 10 || body.front() == '0')
        return std::nullopt;
    for (char c : body)
        if (c < '0' || c > '9')
            return std::nullopt;

    std::uint32_t id = 0;
    auto const [end, error] = std::from_chars(body.data(), body.data() + body.size(), id);
    if (error != std::errc{} || end != body.data() + body.size() || !id)
        return std::nullopt;
    return id;
}
}

#endif
