// The program's driver (hand-written; run.py is its CPython twin): 600 steps of the script,
// each under a host entry, forty collector steps after each (script depth 0 between them), in the
// collector's test mode: one object marked per collector step, so a mark runs across many steps while the
// script stores new objects into fields by name, and each mark is checked against a
// stop-the-world one before it sweeps (a store that skipped the write barrier stops the program).
// The state is held in a Handle. "collector ok" when the live objects stay bounded.
#include <cstdint>

// Built either way: with C++ modules (the default), or as headers (snakehead build, cxx-modules = false,
// which defines SNAKEHEAD_NO_MODULES and puts the generated headers on the include path).
#ifdef SNAKEHEAD_NO_MODULES
#include "reflect_gc.hpp"
#else
import snakehead;
import reflect_gc;
#endif

namespace {

void run()
{
    snakehead::gc_test_mode(true);
    snakehead::Handle<snk::reflect_gc::State*> state(snk::reflect_gc::new_state());
    for (std::int64_t i = 0; i < 600; i++) {
        if (snakehead::guarded_call([&] { snk::reflect_gc::step(state.get(), i); })) {
            snakehead::print("faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        // a few objects traced per step (more than a step makes), so marks end, and verify,
        // while the script keeps moving objects
        for (int k = 0; k < 40; k++)
            snakehead::collect_step();
    }
    const std::uint64_t during = snakehead::heap_stats().collections;
    snakehead::collect();
    snakehead::collect();
    snakehead::print(snk::reflect_gc::report(state.get()));
    const snakehead::HeapStats s = snakehead::heap_stats();
    // 600 steps make about 4,000 objects; a few dozen stay reachable
    snakehead::print(during >= 10 && s.live_objects < 2000 ? "collector ok" : "collector kept too much");
    snakehead::print_stderr(snakehead::format("collections during the steps: ", static_cast<std::int64_t>(during),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
