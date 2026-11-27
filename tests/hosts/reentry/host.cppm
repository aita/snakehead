// The mock engine of the reentry test, as a C++ module (hand-written host code,
// not generated), in the shape a real host API takes: it names only its own types.
// movers.cppm in the shape a real host API takes: it names only its own types.
// Script classes derive from host::Node and override its virtual functions;
// `snakehead stubgen` (host.snkstub) describes the API to the script as host.pyi.
module;

#include <cstdint>
#include <string>

export module host;

import snakehead;

export namespace host {

// A node the engine updates every frame.
struct Node : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    virtual void update(double dt) { (void)dt; }
    virtual void on_bounce() {}
};

// Calls node->on_bounce() under its own recovery point, as emitting a signal
// would: true when that script code faulted (the host has reported it).
bool emit(Node* node) noexcept;

// -- for the program's driver (reentry_run.cpp), not for script code -------------------

// One frame: update() on every node, one recovery point per frame (or per call).
void frame(snakehead::list<Node*> movers, double dt, bool per_entry) noexcept;
std::int64_t faults() noexcept;
std::string first_fault() noexcept;

}  // namespace host

const snakehead::GcType host::Node::gc_type = snakehead::heap_type<host::Node>();
const snakehead::Descriptor host::Node::descriptor = snakehead::describe<host::Node>("Node", "host");

namespace host {

namespace {

std::int64_t fault_count = 0;
std::string first;
bool reported = false;   // the fault being unwound was reported by an inner entry

void report(const char* where)
{
    fault_count += 1;
    if (first.empty())
        first = std::string(snakehead::fault_name()) + " in " + where;
}

void on_update_fault()
{
    if (!reported)
        report("update");
    reported = false;
}

}  // namespace

bool emit(Node* node) noexcept
{
    if (snakehead::guarded_call([&] { node->on_bounce(); })) {
        report("on_bounce");
        reported = true;
        return true;
    }
    return false;
}

void frame(snakehead::list<Node*> movers, double dt, bool per_entry) noexcept
{
    if (per_entry) {
        for (Node* n : movers) {
            if (snakehead::guarded_call([&] { n->update(dt); }))
                on_update_fault();
        }
        return;
    }
    snakehead::guarded_loop(
        movers.size().value(),
        [&](std::int64_t i) { movers.unchecked(i)->update(dt); },
        [&](std::int64_t) { on_update_fault(); });
}

std::int64_t faults() noexcept { return fault_count; }
std::string first_fault() noexcept { return first; }

}  // namespace host
