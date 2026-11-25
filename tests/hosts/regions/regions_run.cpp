// The program's driver (hand-written; run.py is its CPython twin): generators suspended inside
// try, finally and with regions, resumed one step per round, each step under a host entry. The
// generators are held only in Handles. Between rounds the script makes garbage and the collector
// runs at depth 0 in its test mode (one object marked per step, each mark checked against a
// stop-the-world one), with a whole collection every third round: what only a region's fields
// hold (held_k, with_k, an inner generator) must be traced, and rescanned at a mark's end.
#include <cstdint>

// Built either way: with C++ modules (the default), or as headers (snakehead build --no-modules,
// which defines SNAKEHEAD_NO_MODULES and puts the generated headers on the include path).
#ifdef SNAKEHEAD_NO_MODULES
#include "regions.hpp"
#else
import snakehead;
import regions;
#endif

namespace {

template <class G>
struct Slot {
    const char* name;
    snakehead::Handle<G*> gen;
    bool alive = true;
};

template <class G>
void advance(Slot<G>& s)
{
    if (!s.alive)
        return;
    snakehead::Int out = 0;
    bool more = false;
    if (snakehead::guarded_call([&] { more = s.gen.get()->next(out); })) {
        snakehead::print(s.name, "faulted", snakehead::str(snakehead::fault_name()));
        s.alive = false;
        return;
    }
    if (more) {
        snakehead::print(s.name, out);
    } else {
        snakehead::print(s.name, "done");
        s.alive = false;
        s.gen = nullptr;   // dropped: garbage for the next collection
    }
}

void run()
{
    snakehead::gc_test_mode(true);
    Slot<regions::held> held{"held", snakehead::make<regions::held>(snakehead::Int(5))};
    Slot<regions::scoped> scoped{"scoped", snakehead::make<regions::scoped>(snakehead::Int(7))};
    Slot<regions::outer> outer{"outer", snakehead::make<regions::outer>(snakehead::Int(2))};
    std::int64_t churned = 0;
    for (std::int64_t r = 0; held.alive || scoped.alive || outer.alive; r++) {
        advance(held);
        advance(scoped);
        advance(outer);
        if (snakehead::guarded_call([&] { churned += regions::churn(r).value(); })) {
            snakehead::print("churn faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        for (int k = 0; k < 300; k++)
            snakehead::collect_step();
        if (r % 3 == 2)
            snakehead::collect();
    }
    snakehead::collect();
    snakehead::print("churned", churned);
    const snakehead::HeapStats s = snakehead::heap_stats();
    snakehead::print(s.collections >= 3 && s.live_objects < 2000 ? "collector ok" : "collector kept too much");
    snakehead::print_stderr(snakehead::format("collections: ", static_cast<std::int64_t>(s.collections),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
