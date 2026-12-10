// The program's driver (hand-written; run.py is its CPython twin): each of the script's
// functions under a host entry of its own, then the traceback entries of the exception that
// left it, outermost first: the function and the line of each.
#include <cstdint>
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
    // the frames as the report shows them (snakehead::each_traceback_frame: an operation's error
    // that jumped has native entries, which it turns into the program's frames)
    struct Entry {
        std::string name;
        std::int32_t line;
    };
    std::vector<Entry> entries;
    snakehead::each_traceback_frame(
        o.raised,
        [](void* data, const char* fname, const char*, std::int32_t line) {
            static_cast<std::vector<Entry>*>(data)->push_back({fname, line});
        },
        &entries);
    if (snakehead::is_instance(o.raised, &snakehead::RecursionError::descriptor)) {
        // the ends only: the depth differs (run.py)
        snakehead::print("  entries > 100:", entries.size() > 100);   // 200 deep on WebAssembly (SPEC.md 4.3)
        if (entries.size() > 4)
            entries.erase(entries.begin() + 2, entries.end() - 2);
    }
    for (const Entry& e : entries)
        snakehead::print(" ", snakehead::str(e.name.c_str()), snakehead::Int(e.line));
}

void run()
{
    show("closing_loop", [] { snk::tracebacks::closing_loop(); });
    show("exit_raises", [] { snk::tracebacks::exit_raises(); });
    show("enter_raises", [] { snk::tracebacks::enter_raises(); });
    show("nested_with", [] { snk::tracebacks::nested_with(); });
    show("continuation_line", [] { (void)snk::tracebacks::continuation_line(); });
    show("recursion", [] { (void)snk::tracebacks::recursion(); });
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_main(run, argc, argv);
}
