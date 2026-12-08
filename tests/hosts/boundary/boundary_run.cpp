// The program's driver (hand-written; run.py is its CPython twin): each part of the script under
// a host entry of its own (snakehead::enter), then the class of the exception object that left
// it, which the entry hands to the host, and its traceback entries, outermost first. An exception
// a re-entering host function handed on keeps the frames of the script code it ran.
#include <cstdint>
#include <string>
#include <vector>

import snakehead;
import boundary;

namespace {

template <class F>
void show(const char* name, F&& f)
{
    const snakehead::Outcome o = snakehead::enter(f);
    if (o) {
        snakehead::print(name, "returned");
        return;
    }
    if (o.raised == nullptr) {
        snakehead::print(name, "stopped");
        return;
    }
    snakehead::print(name, snakehead::str(snakehead::descriptor_of(o.raised)->name),
                     snakehead::is_instance(o.raised, &snakehead::Exception::descriptor));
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
    for (const Entry& e : entries)
        snakehead::print(" ", snakehead::str(e.name.c_str()), snakehead::Int(e.line));
}

void run()
{
    snakehead::gc_test_mode(true);
    show("classes", [] { snk::boundary::classes(); });
    show("overrides", [] { snk::boundary::overrides(); });
    show("handed_on", [] { snk::boundary::handed_on(); });
    snakehead::collect();
    show("uncaught", [] { snk::boundary::uncaught(); });
    show("refused_finally", [] { snk::boundary::refused_finally(); });
    show("halted", [] { snk::boundary::halted(); });
    snakehead::collect();
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
