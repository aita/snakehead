// The program's driver (hand-written; run.py is its CPython twin). It makes an object, keeps a
// raw pointer to it with no root, against the collector's contract (the comment at the top of snakehead/gc/gc.hpp),
// collects twice (an object made while a mark is under way survives that one), and reads the
// object's bytes past its first word (the free-list link). A build with the runtime's debug
// checks (SNAKEHEAD_DEBUG) poisons freed cells with 0xdb: "freed cell poisoned". A build of
// gc.cpp that lost the collector's debug checks reads the dead object's fields instead.
#include <cstddef>

#ifdef SNAKEHEAD_NO_MODULES
#include "poison.hpp"
#else
import snakehead;
import poison;
#endif

namespace {

void run()
{
    snk::poison::Sample* sample = nullptr;
    if (snakehead::guarded_call([&] { sample = snk::poison::make(7); })) {
        snakehead::print("faulted", snakehead::str(snakehead::fault_name()));
        return;
    }
    snakehead::collect();
    snakehead::collect();
    const auto* bytes = reinterpret_cast<const unsigned char*>(sample);
    bool filled = true;
    for (std::size_t i = sizeof(void*); i < sizeof(snk::poison::Sample); ++i)
        filled = filled && bytes[i] == 0xdb;
    snakehead::print(filled ? "freed cell poisoned" : "freed cell not poisoned");
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
