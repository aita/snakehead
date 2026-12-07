// The program's driver (hand-written; run.py is its CPython twin): each of the script's
// functions under a host entry of its own, then the traceback entries of the exception that
// left it, outermost first: the function and the line of each.
#include <string>
#include <vector>

#ifdef SNAKEHEAD_NO_MODULES
#include "tracebacks.hpp"
#else
import snakehead;
import tracebacks;
#endif

namespace {

template <class F>
void show(const char* name, F&& f)
{
    snakehead::Outcome o = snakehead::enter(f);
    if (o) {
        snakehead::print(name, "returned");
        return;
    }
    snakehead::print(name, snakehead::str(snakehead::descriptor_of(o.raised)->name));
    std::vector<const snakehead::Traceback*> entries;
    for (snakehead::Traceback* t = o.raised->traceback; t != nullptr; t = t->next)
        entries.push_back(t);
    if (snakehead::is_instance(o.raised, &snakehead::RecursionError::descriptor)) {
        // the ends only: the depth differs (run.py)
        snakehead::print("  entries > 900:", entries.size() > 900);
        if (entries.size() > 4)
            entries.erase(entries.begin() + 2, entries.end() - 2);
    }
    for (const snakehead::Traceback* t : entries)
        snakehead::print(" ", snakehead::str(t->function->name), snakehead::Int(t->line));
}

void run()
{
    show("closing_loop", [] { tracebacks::closing_loop(); });
    show("exit_raises", [] { tracebacks::exit_raises(); });
    show("enter_raises", [] { tracebacks::enter_raises(); });
    show("nested_with", [] { tracebacks::nested_with(); });
    show("continuation_line", [] { (void)tracebacks::continuation_line(); });
    show("recursion", [] { (void)tracebacks::recursion(); });
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
