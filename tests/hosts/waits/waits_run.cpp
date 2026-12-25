// The program's driver (hand-written; run.py is its CPython twin): a worker of the script's makes garbage that all threads may reach,
// while the host makes no call for a second, as one that draws and waits for the screen. Once as it is, and once under
// snakehead::HostWaits, where the shared heap is collected without the host as well.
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

void idle() { std::this_thread::sleep_for(std::chrono::seconds(1)); }

template <class Wait>
void while_waiting(const char* name, Wait wait)
{
    snakehead::Handle<snk::waits::World*> world;
    if (snakehead::guarded_call([&] { world = snk::waits::setup(); }))
        return;
    wait();
    if (snakehead::guarded_call([&] { snakehead::print(snakehead::str(name), snk::waits::finish(world.get())); }))
        return;
}

void run()
{
    if (snakehead::guarded_call([] { snk::waits::snk_h_start(); }))
        return;
    while_waiting("no call:", [] { idle(); });
#ifndef NO_SCOPE
    std::uint64_t before = 0, after = 0;
    while_waiting("HostWaits:", [&] {
        before = snakehead::memory_figures().shared_collections;
        {
            const snakehead::HostWaits waits;
            idle();
        }
        after = snakehead::memory_figures().shared_collections;
    });
    snakehead::print(snakehead::str(after > before + 1 ? "collected meanwhile" : "not collected meanwhile"));
#endif
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
