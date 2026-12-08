// The program's driver (hand-written; run.py is its CPython twin): the script's setup() under a
// host entry, then one frame at a time the mock scheduler's tasks stage (each resume under a
// host entry of its own), with garbage made and the collector run between frames in its test
// mode (one object marked per step, each mark checked against a stop-the-world one) and a whole
// collection every third frame. The coroutines, what they wait on and the Tasks are held only
// by the scheduler's table (a root tracer) and the coroutines' own fields (rescanned at a
// mark's end), so a field the trace functions missed would show.
#include <cstdint>

import snakehead;
import mockcore;
import tasks;

namespace {

void run()
{
    snakehead::gc_test_mode(true);
    mockcore::install();
    if (snakehead::guarded_call([] { snk::tasks::setup(); })) {
        snakehead::print("setup faulted", snakehead::str(snakehead::fault_name()));
        return;
    }
    std::int64_t churned = 0;
    bool more = true;
    for (std::int64_t r = 0; more; r++) {
        more = mockcore::run_frame();
        if (snakehead::guarded_call([&] { churned += snk::tasks::churn(r).value(); })) {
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
    snakehead::print("all tasks ended");
    const snakehead::HeapStats s = snakehead::heap_stats();
    snakehead::print(s.collections >= 3 ? "collector ok" : "collector did not run");
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
