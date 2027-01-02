// The program's driver (hand-written; run.py is its CPython twin): every use of the program's objects is inside an entry, and between two
// it collects, or does nothing for a while. With OUTSIDE (tests/host_shares_test.py) it breaks its word at the end.
#include <chrono>
#include <thread>

#ifdef SNAKEHEAD_NO_MODULES
#include "snakehead/snakehead.hpp"
#include "enters.hpp"
#else
import snakehead;
import enters;
#endif

namespace {

void run()
{
    if (snakehead::guarded_call([] { snk::enters::snk_h_start(); }))
        return;
    snakehead::Handle<snk::enters::World*> world;
    if (snakehead::guarded_call([&] { world = snk::enters::setup(); }))
        return;
    for (int k = 1; k <= 400; ++k) {
        if (snakehead::guarded_call([&] { snk::enters::frame(world.get(), k); }))
            return;
        snakehead::collect_step();
        if (k % 20 == 0)
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    // (as run.py: on a busy machine the worker may not have come round once yet)
    for (bool begun = false; !begun;) {
        if (snakehead::guarded_call([&] { begun = snk::enters::begun(world.get()); }))
            return;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
#if defined(OUTSIDE)
    for (int k = 401; k <= 4000; ++k)
        snk::enters::frame(world.get(), k);
#endif
    if (snakehead::guarded_call([&] { snakehead::print(snk::enters::finish(world.get())); }))
        return;
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
