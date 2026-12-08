// The program's driver (hand-written; run.py is its CPython twin): the script's parts, each under
// a host entry, with collector steps after each (script depth 0 between them) in the collector's
// test mode, so a mark runs across the parts while the host keeps a dict in a Handle and the
// script changes it. Then the parts that must end with a fault, each reported by name.
#include <cstdint>

import snakehead;
import ledger;

namespace {

void collector_steps()
{
    for (int k = 0; k < 1000; k++)
        snakehead::collect_step();
}

// A part that must return: false (and a report) when it faulted.
bool part(const char* name, void (*f)())
{
    const bool faulted = snakehead::guarded_call([&] { f(); });
    if (faulted)
        snakehead::print(snakehead::format(snakehead::str(name), " faulted: ", snakehead::str(snakehead::fault_name())));
    collector_steps();
    return !faulted;
}

// A part that may end with a fault: which one, or that it returned.
void attempt(const char* name, void (*f)())
{
    if (snakehead::guarded_call([&] { f(); }))
        snakehead::print(snakehead::format(snakehead::str(name), ": ", snakehead::str(snakehead::fault_name())));
    else
        snakehead::print(snakehead::format(snakehead::str(name), ": returned"));
    collector_steps();
}

void run()
{
    snakehead::gc_test_mode(true);
    if (!part("dicts", [] { snk::ledger::dicts(); }) || !part("sets", [] { snk::ledger::sets(); }) ||
        !part("keep", [] { snk::ledger::keep(); }) || !part("churn", [] { snk::ledger::churn(); }))
        return;
    // the kept dict is reachable only through the host's Handle now
    snakehead::collect();
    snakehead::collect();
    if (!part("check_kept", [] { snk::ledger::check_kept(); }) || !part("shelves", [] { snk::ledger::shelves(); }))
        return;
    attempt("growing", [] { snk::ledger::growing(); });
    attempt("overfull", [] { snk::ledger::overfull(); });
    attempt("empty_audit", [] { snk::ledger::empty_audit(); });
    attempt("missing", [] { snk::ledger::missing(); });
    attempt("nan_key", [] { snk::ledger::nan_key(); });
    const snakehead::HeapStats s = snakehead::heap_stats();
    snakehead::print_stderr(snakehead::format("collections: ", static_cast<std::int64_t>(s.collections),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects)));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
