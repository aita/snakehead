// The program's driver (hand-written; run.py is its CPython twin): it calls the script's
// functions as the C++ path's, which the VM runs when snakehead vm builds it.
#include <cstdint>

import snakehead;
import driven;

namespace {

void run()
{
    snakehead::Int total{std::int64_t{0}};
    for (std::int64_t i = 0; i < 5; i++)
        total = snk::driven::step(snakehead::Int(i * 10));
    snakehead::print("total", total);
    snakehead::print("scaled", snk::driven::scale(1.5, snakehead::Int(std::int64_t{4})));
    snakehead::print(snk::driven::greet(snakehead::str("vm"), false), snk::driven::greet(snakehead::str("vm"), true));
    snk::driven::report();
    if (snakehead::guarded_call([] { (void)snk::driven::fail(snakehead::Int(std::int64_t{5})); }))
        snakehead::print("fail faulted");
    snakehead::print("after", snk::driven::fail(snakehead::Int(std::int64_t{1})));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
