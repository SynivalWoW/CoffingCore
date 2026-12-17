#ifndef MOD_LOOM_WIRE_H
#define MOD_LOOM_WIRE_H

#include <charconv>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <tuple>
#include <vector>

namespace LoomWire
{
constexpr std::string_view Prefix = "AAM0x9\t";
constexpr std::size_t MaxFrameBytes = 255;

constexpr std::string_view CapabilitiesReply()
{
    return "1|loom_hub|wallet";
}

constexpr bool NeedsChunk(std::string_view wire, std::string_view body)
{
    return wire.size() > MaxFrameBytes || body.starts_with('@');
}

struct Frame
{
    std::uint32_t opcode;
    std::string_view body;
};

inline std::optional<Frame> Decode(std::string_view wire)
{
    if (wire.size() > MaxFrameBytes || !wire.starts_with(Prefix))
        return std::nullopt;

    std::string_view payload = wire.substr(Prefix.size());
    std::size_t separator = payload.find('\t');
    std::string_view token = payload.substr(0, separator);
    if (token.empty())
        return std::nullopt;

    for (char digit : token)
        if (digit < '0' || digit > '9')
            return std::nullopt;

    std::uint32_t opcode = 0;
    auto const [end, error] = std::from_chars(token.data(), token.data() + token.size(), opcode);
    if (error != std::errc{} || end != token.data() + token.size())
        return std::nullopt;

    return Frame{opcode, separator == std::string_view::npos ? std::string_view{} : payload.substr(separator + 1)};
}

struct Message
{
    std::uint32_t opcode;
    std::string body;
};

class Reassembler
{
public:
    std::optional<Message> Accept(std::uint64_t player, Frame frame, std::uint32_t nowMs)
    {
        Expire(nowMs);
        if (!frame.body.starts_with('@'))
            return Message{frame.opcode, std::string(frame.body)};

        std::size_t firstTab = frame.body.find('\t');
        std::size_t secondTab = firstTab == std::string_view::npos
            ? std::string_view::npos : frame.body.find('\t', firstTab + 1);
        if (firstTab != 5 || secondTab == std::string_view::npos)
            return std::nullopt;

        std::string_view position = frame.body.substr(firstTab + 1, secondTab - firstTab - 1);
        std::string_view slice = frame.body.substr(secondTab + 1);
        if (position.size() != 7 || position[3] != '/' || slice.empty() || slice.size() > 180)
            return std::nullopt;

        std::uint32_t mid = 0;
        std::uint32_t index = 0;
        std::uint32_t total = 0;
        if (!ParseHex(frame.body.substr(1, 4), mid) || !ParseHex(position.substr(0, 3), index) ||
            !ParseHex(position.substr(4, 3), total) || total == 0 || total > MaxChunks ||
            index == 0 || index > total)
            return std::nullopt;

        Key key{player, frame.opcode, mid};
        auto entry = _pending.find(key);
        if (entry == _pending.end())
        {
            std::size_t owned = 0;
            for (auto const& [candidate, state] : _pending)
                if (std::get<0>(candidate) == player)
                    ++owned;
            if (owned >= MaxInflightPerPlayer)
                return std::nullopt;
            entry = _pending.emplace(key, State{total, nowMs, 0, 0,
                std::vector<std::string>(total)}).first;
        }
        else if (entry->second.total != total)
        {
            _pending.erase(entry);
            return std::nullopt;
        }

        State& state = entry->second;
        std::string& part = state.parts[index - 1];
        if (!part.empty())
        {
            if (part != slice)
                _pending.erase(entry);
            return std::nullopt;
        }

        if (state.bytes + slice.size() > MaxBodyBytes)
        {
            _pending.erase(entry);
            return std::nullopt;
        }

        part.assign(slice);
        state.bytes += slice.size();
        if (++state.received != state.total)
            return std::nullopt;

        Message message{frame.opcode, {}};
        message.body.reserve(state.bytes);
        for (std::string const& value : state.parts)
            message.body += value;
        _pending.erase(entry);
        return message;
    }

    void Forget(std::uint64_t player)
    {
        for (auto entry = _pending.begin(); entry != _pending.end();)
        {
            if (std::get<0>(entry->first) == player)
                entry = _pending.erase(entry);
            else
                ++entry;
        }
    }

    void Prune(std::uint32_t nowMs)
    {
        Expire(nowMs);
    }

private:
    using Key = std::tuple<std::uint64_t, std::uint32_t, std::uint32_t>;
    static constexpr std::uint32_t MaxChunks = 512;
    static constexpr std::size_t MaxBodyBytes = 65536;
    static constexpr std::size_t MaxInflightPerPlayer = 4;
    static constexpr std::uint32_t LifetimeMs = 30000;

    struct State
    {
        std::uint32_t total;
        std::uint32_t startedMs;
        std::uint32_t received;
        std::size_t bytes;
        std::vector<std::string> parts;
    };

    static bool ParseHex(std::string_view token, std::uint32_t& value)
    {
        auto const [end, error] = std::from_chars(token.data(), token.data() + token.size(), value, 16);
        return error == std::errc{} && end == token.data() + token.size();
    }

    void Expire(std::uint32_t nowMs)
    {
        for (auto entry = _pending.begin(); entry != _pending.end();)
        {
            if (nowMs - entry->second.startedMs > LifetimeMs)
                entry = _pending.erase(entry);
            else
                ++entry;
        }
    }

    std::map<Key, State> _pending;
};
}

#endif
