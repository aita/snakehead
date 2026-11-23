// The program's driver (hand-written; run.py is its CPython twin): 300 steps of the script,
// each under a host entry, a collection after each (script depth 0 between them), then the
// script's report. The state is held in a Handle, so it survives the collections; the
// garbage of each step does not. "collector ok" when the live objects stay bounded.
#include <cstdint>

import snakehead;
import churn;

namespace {

void run()
{
    snakehead::Handle<churn::State*> state(churn::new_state());
    for (std::int64_t i = 0; i < 300; i++) {
        if (snakehead::guarded_call([&] { churn::step(state.get(), i); })) {
            snakehead::print("faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        snakehead::collect();
    }
    snakehead::str text = churn::report(state.get());
    snakehead::print(text);
    const snakehead::HeapStats s = snakehead::heap_stats();
    // 300 steps make about 30,000 objects; about 2,000 stay reachable
    snakehead::print(s.collections == 300 && s.live_objects < 10000 ? "collector ok" : "collector kept too much");
    snakehead::print_stderr(snakehead::format("collections: ", static_cast<std::int64_t>(s.collections),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects),
                                      ", live bytes: ", static_cast<std::int64_t>(s.live_bytes)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
