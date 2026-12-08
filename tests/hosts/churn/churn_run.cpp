// The program's driver (hand-written; run.py is its CPython twin): 300 steps of the script,
// each under a host entry, a collector step after each (script depth 0 between them), in the
// collector's test mode: one object marked per step, so the mark runs across many steps while
// the script changes the heap, and the mark is checked against a stop-the-world one before it
// sweeps. Then a whole collection and the script's report. The state is held in a Handle, so
// it survives; the garbage does not. "collector ok" when the live objects stay bounded. One
// step in ten also makes a HalfBuilt, whose constructor faults every other time: the
// half-built objects are traced while a mark is under way and finalized (SPEC.md 5.2 A1).
#include <cstdint>
#include <string_view>

import snakehead;
import pool;
import churn;

namespace {

void run()
{
    snakehead::gc_test_mode(true);
    snakehead::Handle<snk::churn::State*> state(snk::churn::new_state());
    std::int64_t faulted = 0;
    for (std::int64_t i = 0; i < 300; i++) {
        if (snakehead::guarded_call([&] { snk::churn::step(state.get(), i); })) {
            snakehead::print("faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        snakehead::collect_step();
        if (i % 10 == 0) {
            const std::int64_t k = (i / 10) % 2;
            const bool f = snakehead::guarded_call([&] { snk::churn::half_built(state.get(), k); });
            if (f != (k == 1) || (f && std::string_view(snakehead::fault_name()) != "IndexError")) {
                snakehead::print("half-built: unexpected", snakehead::str(f ? snakehead::fault_name() : "no fault"));
                return;
            }
            faulted += f ? 1 : 0;
            snakehead::collect_step();
        }
    }
    // the mark that ran across the steps keeps what was made meanwhile (born grey); the next
    // collection frees that floating garbage. The generators dropped meanwhile are handed over
    // by the second and closed after it; the third frees them and their Resources.
    snakehead::collect();
    snakehead::collect();
    snakehead::collect();
    snakehead::str text = snk::churn::report(state.get());
    snakehead::print(text);
    snakehead::print(snakehead::format("half-built: ", faulted, " faulted, ", snk::churn::halves(state.get())));
    const snakehead::HeapStats s = snakehead::heap_stats();
    // 300 steps make about 30,000 objects; about 2,000 stay reachable
    snakehead::print(s.collections >= 1 && s.live_objects < 10000 ? "collector ok" : "collector kept too much");
    // 600 Resources made (two per step), 60 kept: the finalizer ran for the other 540, and for
    // the 15 HalfBuilt objects whose constructor faulted (the 15 others are kept); and for the
    // 270 Resources of the generators dropped and closed (30 are kept open)
    snakehead::print(pool::released() == 540 + faulted + 270 ? "finalizers ok" : "finalizers ran for the wrong objects");
    snakehead::print_stderr(snakehead::format("collections: ", static_cast<std::int64_t>(s.collections),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects),
                                      ", live bytes: ", static_cast<std::int64_t>(s.live_bytes)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
