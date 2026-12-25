// The program's driver (hand-written; run.py is its CPython twin): a worker of the script's makes garbage that all threads may reach,
// while the host makes no call. Once as it is, and once under snakehead::HostWaits, where the shared heap is collected without the host
// as well. Then frames, each with a step of the collector and no such scope: the shared heap has to be collected by these.
// The host waits for what has to happen, not for a time: a worker under a sanitizer on a busy machine is many times slower. One that
// a stop holds until the host's next call never gets there, and the wait ends at its limit.
#include <chrono>
#include <thread>

#ifdef SNAKEHEAD_NO_MODULES
#include "snakehead/snakehead.hpp"
#include "waits.hpp"
#else
import snakehead;
import waits;
#endif

namespace {

using Clock = std::chrono::steady_clock;

// Until `seen` or the limit: whether it was seen.
template <class Seen>
bool wait_until(Clock::time_point limit, Seen seen)
{
    while (!seen()) {
        if (Clock::now() >= limit)
            return false;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return true;
}

// `wait(world, limit)`: whether the worker went on meanwhile.
template <class Wait>
void while_waiting(const char* name, Wait wait)
{
    snakehead::Handle<snk::waits::World*> world;
    if (snakehead::guarded_call([&] { world = snk::waits::setup(); }))
        return;
    const bool went_on = wait(world.get(), Clock::now() + std::chrono::seconds(60));
    if (snakehead::guarded_call([&] { snakehead::print(snakehead::str(name), snk::waits::finish(world.get(), went_on)); }))
        return;
}

std::uint64_t collections() { return snakehead::memory_figures().shared_collections; }

void run()
{
    if (snakehead::guarded_call([] { snk::waits::snk_h_start(); }))
        return;
    // The worker asks for a stop, gives it up as the host is outside, goes on, and asks again.
    while_waiting("no call:", [](snk::waits::World*, Clock::time_point limit) {
        const std::uint64_t before = snakehead::threading::pause_stats().withdrawn;
        return wait_until(limit, [&] { return snakehead::threading::pause_stats().withdrawn >= before + 2; });
    });
    bool collected = false;
    const auto tell = [&] { snakehead::print(snakehead::str(collected ? "collected meanwhile" : "not collected meanwhile")); };
    while_waiting("HostWaits:", [&](snk::waits::World*, Clock::time_point limit) {
        const std::uint64_t before = collections();
        for (;;) {
            // (counted outside the scope, as that looks at this thread's heap)
            collected = collections() >= before + 2;
            if (collected)
                return true;
            const snakehead::HostWaits waits;
            // Each scope sees a stop of the worker's. One that it gives up would be this thread's doing: not for ever, as the heap grows.
            const auto was = snakehead::threading::pause_stats();
            bool given_up = false;
            const bool went_on = wait_until(limit, [&] {
                const auto now = snakehead::threading::pause_stats();
                given_up = now.withdrawn >= was.withdrawn + 1000;
                return given_up || now.stops > was.stops;
            });
            if (given_up || !went_on)
                return went_on;
        }
    });
    tell();
    while_waiting("steps:", [&](snk::waits::World* w, Clock::time_point limit) {
        const std::uint64_t before = collections();
        collected = false;
        for (int i = 0; i < 1000 && !collected && Clock::now() < limit; ++i) {
            if (snakehead::guarded_call([&] { (void)snk::waits::frame(w, 0.008); }))
                return false;
            snakehead::collect_step();
            std::this_thread::sleep_for(std::chrono::milliseconds(8));
            collected = collections() >= before + 2;
        }
        return collected;
    });
    tell();
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
