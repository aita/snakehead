// The program's driver (hand-written; run.py is its CPython twin): it creates
// the script's movers and runs the host's frame loop. An ordinary translation
// unit, so it may import both the host and the script module.
//
//     reentry.exe [count] [frames] [batch|entry]
#include <cstdint>
#include <string>
#include <type_traits>

import snakehead;
import host;
import reentry;

namespace {

// make<T>() alone of a class with an __init__ gives no T*: only snakehead::init takes what it gives,
// so host code cannot skip the __init__. Host code that did fails to compile.
static_assert(!std::is_convertible_v<decltype(snakehead::make<snk::reentry::Mover>()), snk::reentry::Mover*>,
              "snakehead::make<T>() of a class with an __init__ must go through snakehead::init");
static_assert(std::is_same_v<decltype(snakehead::init(snakehead::make<snk::reentry::Mover>(), std::int64_t(0))), snk::reentry::Mover*>);

void run()
{
    snakehead::Int count = snakehead::len(snakehead::sys::argv) > 1 ? snakehead::parse_int(snakehead::sys::argv[1]) : 1000;
    snakehead::Int frames = snakehead::len(snakehead::sys::argv) > 2 ? snakehead::parse_int(snakehead::sys::argv[2]) : 60;
    bool per_entry = snakehead::len(snakehead::sys::argv) > 3 && snakehead::sys::argv[3].text() == "entry";
    snakehead::list<host::Node*> movers;
    for (std::int64_t i = 0; i < count; i++)
        movers.append(snakehead::init(snakehead::make<snk::reentry::Mover>(), i));   // made in two phases
    std::uint64_t allocations_before = snakehead::ctx().allocations;
    double start = snakehead::time::perf_counter();
    for (std::int64_t f = 0; f < frames; f++)
        host::frame(movers, 1.0 / 60.0, per_entry);
    double elapsed = snakehead::time::perf_counter() - start;
    std::uint64_t frame_allocations = snakehead::ctx().allocations - allocations_before;
    double sx = 0.0;
    snakehead::Int hits = 0;
    for (host::Node* n : movers) {
        auto* m = static_cast<snk::reentry::Mover*>(n);
        sx += m->x + m->y;
        hits += m->hits;
    }
    snakehead::print(snakehead::format(count, " movers, ", frames, " frames"));
    snakehead::print(sx, hits);
    snakehead::print("faults", host::faults(), snakehead::str(host::first_fault()));
    snakehead::print_stderr(snakehead::format("frame: ", snakehead::fixed(elapsed / snakehead::to_float(frames) * 1e3, 3), " ms"));
    snakehead::print_stderr(snakehead::format("allocations per frame: ",
                                      static_cast<double>(frame_allocations) / snakehead::to_float(frames)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
