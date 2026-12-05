// The program's driver (hand-written; run.py is its CPython twin): each of the script's
// functions under a host entry of its own, then the traceback entries of the exception that
// left it, outermost first: the function and the line of each.
#include <string>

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
    for (snakehead::Traceback* t = o.raised->traceback; t != nullptr; t = t->next)
        snakehead::print(" ", snakehead::str(t->function->name), snakehead::Int(t->line));
}

void run()
{
    show("closing_loop", [] { tracebacks::closing_loop(); });
    show("exit_raises", [] { tracebacks::exit_raises(); });
    show("enter_raises", [] { tracebacks::enter_raises(); });
    show("nested_with", [] { tracebacks::nested_with(); });
    show("continuation_line", [] { (void)tracebacks::continuation_line(); });
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
