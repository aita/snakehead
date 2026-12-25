// The program's driver (hand-written; run.py is its CPython twin): a worker of the script's makes garbage that all threads may reach,
// while the host makes no call for a second, as one that draws and waits for the screen. Once as it is, and once under
// snakehead::HostWaits, where the shared heap is collected without the host as well. Then frames, each with a step of the collector
// and no such scope: the shared heap has to be collected by these.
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
    wait(world.get());
    if (snakehead::guarded_call([&] { snakehead::print(snakehead::str(name), snk::waits::finish(world.get())); }))
        return;
}

void run()
{
    if (snakehead::guarded_call([] { snk::waits::snk_h_start(); }))
        return;
    while_waiting("no call:", [](snk::waits::World*) { idle(); });
    std::uint64_t before = 0, after = 0;
    const auto counted = [&](auto body) {
        return [&, body](snk::waits::World* w) {
            before = snakehead::memory_figures().shared_collections;
            body(w);
            after = snakehead::memory_figures().shared_collections;
        };
    };
    const auto tell = [&] { snakehead::print(snakehead::str(after > before + 1 ? "collected meanwhile" : "not collected meanwhile")); };
    while_waiting("HostWaits:", counted([](snk::waits::World*) {
                      const snakehead::HostWaits waits;
                      idle();
                  }));
    tell();
    while_waiting("steps:", counted([&before](snk::waits::World* w) {
                      // (until two cycles were seen: a sanitizer's worker makes less garbage in a frame)
                      for (int i = 0; i < 1000 && snakehead::memory_figures().shared_collections < before + 2; ++i) {
                          if (snakehead::guarded_call([&] { (void)snk::waits::frame(w, 0.008); }))
                              return;
                          snakehead::collect_step();
                          std::this_thread::sleep_for(std::chrono::milliseconds(8));
                      }
                  }));
    tell();
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
