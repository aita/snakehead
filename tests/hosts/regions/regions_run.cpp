// The program's driver (hand-written; run.py is its CPython twin): generators suspended inside
// try, finally and with regions, resumed one step per round, each step under a host entry. The
// generators are held only in Handles. Between rounds the script makes garbage and the collector
// runs at depth 0 in its test mode (one object marked per step, each mark checked against a
// stop-the-world one), with a whole collection every third round: what only a region's fields
// hold (held_k, with_k, an inner generator) must be traced, and rescanned at a mark's end. Two
// generators are dropped while suspended (SPEC.md 5.2 A8): the first before a whole collection,
// which hands it over and closes it after; the second before steps run until a mark finishes, so
// that it is closed by the step that finished the mark, while the lazy sweep is under way. Their
// finally clauses save payloads only they held, which later collections must keep intact.
#include <cstdint>
#include <cstdio>

// Built either way: with C++ modules (the default), or as headers (snakehead build, cxx-modules = false,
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

// The driver lets go of a suspended generator: garbage, which the collector hands over.
template <class G>
void drop(Slot<G>& s)
{
    snakehead::print("drop", s.name);
    s.gen = nullptr;
    s.alive = false;
}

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
    Slot<snk::regions::held> held{"held", snakehead::make<snk::regions::held>(snakehead::Int(5))};
    Slot<snk::regions::scoped> scoped{"scoped", snakehead::make<snk::regions::scoped>(snakehead::Int(7))};
    Slot<snk::regions::outer> outer{"outer", snakehead::make<snk::regions::outer>(snakehead::Int(2))};
    snk::regions::Saved* made = nullptr;
    if (snakehead::guarded_call([&] { made = snk::regions::new_saved(); }))
        return;
    snakehead::Handle<snk::regions::Saved*> sink{made};
    Slot<snk::regions::dropped> dropped{"dropped", snakehead::make<snk::regions::dropped>(snakehead::Int(11), sink.get())};
    Slot<snk::regions::nest> nest{"nest", snakehead::make<snk::regions::nest>(snakehead::Int(13), sink.get())};
    Slot<snk::regions::faulty> faulty{"faulty", snakehead::make<snk::regions::faulty>(snakehead::Int(17), sink.get())};
    std::int64_t churned = 0;
    for (std::int64_t r = 0; held.alive || scoped.alive || outer.alive || dropped.alive || nest.alive || faulty.alive; r++) {
        advance(held);
        advance(scoped);
        advance(outer);
        advance(dropped);
        advance(nest);
        advance(faulty);
        if (snakehead::guarded_call([&] { churned += snk::regions::churn(r).value(); })) {
            snakehead::print("churn faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        if (r == 1 && dropped.alive) {
            drop(dropped);
            snakehead::collect();   // closes it after the collection
        }
        if (r == 3 && faulty.alive) {
            drop(faulty);
            snakehead::collect();   // its close fails in its finally: reported as ignored
        }
        if (r == 2 && nest.alive) {
            drop(nest);
            // Steps only (each mark checked against a stop-the-world one), twice: garbage enough to
            // make a mark due, then steps until a mark finishes. A mark that began after the drop
            // finishes by the second: the step that finishes it closes nest, its sweep still under
            // way. (Garbage made while marking in test mode would keep the mark from finishing.)
            const std::uint64_t first = snakehead::heap_stats().collections;
            for (std::uint64_t round = 1; round <= 2; round++) {
                if (snakehead::guarded_call([&] {
                        for (std::int64_t k = 0; k < 20000; k++)
                            (void)snk::regions::garbage(snakehead::Int(k));
                    })) {
                    snakehead::print("garbage faulted", snakehead::str(snakehead::fault_name()));
                    return;
                }
                for (std::int64_t k = 0; k < 100000000 && snakehead::heap_stats().collections < first + round; k++)
                    snakehead::collect_step();
            }
            if (snakehead::heap_stats().collections < first + 2)
                snakehead::print("no mark finished by steps");
        }
        for (int k = 0; k < 300; k++)
            snakehead::collect_step();
        if (r % 3 == 2)
            snakehead::collect();
    }
    snakehead::collect();
    snakehead::print("churned", churned);
    snakehead::Int saved = 0;
    if (snakehead::guarded_call([&] { saved = snk::regions::saved_total(sink.get()); }))
        snakehead::print("saved_total faulted", snakehead::str(snakehead::fault_name()));
    snakehead::print("saved", saved);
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
