#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <string_view>

// The main thread publishes the last checkpoint it passed. This is not a stack:
// the work may already have finished, or another coroutine may have resumed.
// The worker never follows game pointers or reads Lua from another thread.
namespace map_progress
{
enum class Step : std::uint16_t
{
    Startup,
    Heartbeat,
    ZoneLua,
    Mobs,
    Aggro,
    Npcs,
    Pets,
    Trusts,
    Characters,
    Cleanup,
    ZoneYield,
    TimeServer,
    DaySave,
    Timers,
    TimeLua,
    Reload,
    TimeModules,
    TimeDone,
    Ingress,
    IngressDone,
    Collect,
    Sessions,
    Persistence,
};

struct Checkpoint
{
    std::uint32_t sequence;
    std::uint16_t zone;
    Step          step;
};

inline std::atomic<Checkpoint> latest{ Checkpoint{} };

inline void mark(Step step, std::uint16_t zone = 0)
{
    // One writer, the map main thread. No locks, formatting or timers per entity.
    static thread_local std::uint32_t sequence = 0;
    latest.store({ ++sequence, zone, step }, std::memory_order_relaxed);
}

inline auto read() -> Checkpoint
{
    return latest.load(std::memory_order_relaxed);
}

// Report at most once per four seconds during one continuous pause. A long
// worker interval can also indicate that the whole process was delayed.
struct Sampler
{
    using Clock = std::chrono::steady_clock;

    Clock::time_point previous{};
    Clock::time_point next{};

    auto due(Clock::time_point now, Clock::time_point heartbeat) -> bool
    {
        const bool late = now - previous >= std::chrono::seconds(3);
        previous        = now;
        if (now - heartbeat < std::chrono::seconds(2))
        {
            next = {};
            return late;
        }
        if (now < next && !late)
        {
            return false;
        }
        next = now + std::chrono::seconds(4);
        return true;
    }
};
} // namespace map_progress
