#ifndef MOD_LOOM_OUTBOX_H
#define MOD_LOOM_OUTBOX_H

#include "LoomWire.h"

#include <cstddef>
#include <cstdint>
#include <deque>
#include <map>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace LoomWire
{
struct QueuedFrame
{
    std::uint64_t player;
    std::string wire;
};

class Outbox
{
public:
    bool Queue(std::uint64_t player, std::uint32_t opcode, std::string_view body)
    {
        if (body.empty() || body.size() > MaxBodyBytes)
            return false;

        std::size_t total = (body.size() + ChunkBytes - 1) / ChunkBytes;
        auto countIt = _counts.find(player);
        std::size_t queued = countIt == _counts.end() ? 0 : countIt->second;
        if (total > MaxChunks || total > MaxPendingFrames - _frames.size() ||
            queued > MaxFramesPerPlayer || total > MaxFramesPerPlayer - queued)
            return false;

        std::uint32_t mid = _nextMid++ & 0xFFFF;
        std::string head = std::string(Prefix) + std::to_string(opcode) + "\t@" + Hex(mid, 4) + "\t";
        std::string count = Hex(static_cast<std::uint32_t>(total), 3);
        std::vector<QueuedFrame> pending;
        pending.reserve(total);
        for (std::size_t index = 0; index < total; ++index)
        {
            std::string wire = head + Hex(static_cast<std::uint32_t>(index + 1), 3) + "/" + count + "\t" +
                std::string(body.substr(index * ChunkBytes, ChunkBytes));
            if (wire.size() > MaxFrameBytes)
                return false;
            pending.push_back({player, std::move(wire)});
        }

        for (QueuedFrame& frame : pending)
            _frames.push_back(std::move(frame));
        _counts[player] += total;
        return true;
    }

    std::vector<QueuedFrame> Drain(std::size_t limit)
    {
        std::vector<QueuedFrame> batch;
        while (limit > 0 && !_frames.empty())
        {
            --limit;
            QueuedFrame frame = std::move(_frames.front());
            _frames.pop_front();
            if (--_counts[frame.player] == 0)
                _counts.erase(frame.player);
            batch.push_back(std::move(frame));
        }
        return batch;
    }

    void Forget(std::uint64_t player)
    {
        for (auto frame = _frames.begin(); frame != _frames.end();)
        {
            if (frame->player == player)
                frame = _frames.erase(frame);
            else
                ++frame;
        }
        _counts.erase(player);
    }

private:
    static constexpr std::size_t ChunkBytes = 180;
    static constexpr std::size_t MaxBodyBytes = 65536;
    static constexpr std::size_t MaxChunks = 512;
    static constexpr std::size_t MaxFramesPerPlayer = 512;
    static constexpr std::size_t MaxPendingFrames = 8192;

    static std::string Hex(std::uint32_t value, std::size_t digits)
    {
        constexpr char alphabet[] = "0123456789ABCDEF";
        std::string result(digits, '0');
        for (std::size_t index = digits; index > 0; --index)
        {
            result[index - 1] = alphabet[value & 15];
            value >>= 4;
        }
        return result;
    }

    std::uint32_t _nextMid = 0;
    std::deque<QueuedFrame> _frames;
    std::map<std::uint64_t, std::size_t> _counts;
};
}

#endif
