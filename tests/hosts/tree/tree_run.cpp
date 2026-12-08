// The program's driver (hand-written; run.py is its CPython twin): the script's steps, each under
// a host entry, with collector steps after each (script depth 0 between them) in the collector's
// test mode: one object marked per collector step (a thousand after each script step), so a mark
// runs across several script steps while they re-link nodes, and each mark is checked against a
// stop-the-world one before it sweeps. Only the
// root is held here, in a Handle; the other nodes live through the host's links (traced by the
// function snakehead stubgen generated, tree_trace.cpp). Every fifth step the host dispatches the
// queued link events to the script's handler, inside host entries of its own.
#include <cstdint>

import snakehead;
import tree;
import forest;

namespace {

void collector_steps()
{
    for (int k = 0; k < 1000; k++)
        snakehead::collect_step();
}

void run()
{
    snakehead::gc_test_mode(true);
    tree::install();
    if (snakehead::guarded_call([] { snk::forest::install(); })) {
        snakehead::print("install faulted", snakehead::str(snakehead::fault_name()));
        return;
    }
    snakehead::Handle<tree::TreeNode*> root(nullptr);
    if (snakehead::guarded_call([&] { root = snk::forest::build(40); })) {
        snakehead::print("build faulted", snakehead::str(snakehead::fault_name()));
        return;
    }
    for (std::int64_t i = 0; i < 120; i++) {
        if (snakehead::guarded_call([&] { snk::forest::step(root.get(), i); })) {
            snakehead::print("step faulted", snakehead::str(snakehead::fault_name()));
            return;
        }
        collector_steps();
        if (i % 5 == 4) {
            if (tree::dispatch()) {
                snakehead::print("dispatch faulted", snakehead::str(snakehead::fault_name()));
                return;
            }
            collector_steps();
        }
    }
    // a mark that ran across the steps keeps what was made meanwhile (born grey); the next
    // collection frees that floating garbage
    snakehead::collect();
    snakehead::collect();
    if (snakehead::guarded_call([&] { snk::forest::report(root.get()); }))
        snakehead::print("report faulted", snakehead::str(snakehead::fault_name()));
    if (snakehead::guarded_call([&] { snk::forest::downcasts(root.get()); }))
        snakehead::print("downcasts faulted", snakehead::str(snakehead::fault_name()));
    // a host-class pointer narrowed to the script's subclass by the host: its descriptor
    // (snakehead::is<T>, snakehead::as<T>: a checked static_cast; snakehead::type_name)
    {
        tree::TreeNode* r = root.get();
        snk::forest::Item* item = snakehead::as<snk::forest::Item>(r);
        snakehead::print(snakehead::format("host: ", snakehead::str(snakehead::type_name(r)), " is Item ", snakehead::is<snk::forest::Item>(r),
                                   ", name ", item != nullptr ? item->name : snakehead::str("?")));
    }
    if (snakehead::guarded_call([] { snk::forest::boundary(); }))
        snakehead::print("boundary faulted", snakehead::str(snakehead::fault_name()));
    if (snakehead::guarded_call([] { snk::forest::shrinking(); }))
        snakehead::print(snakehead::format("shrinking: ", snakehead::str(snakehead::fault_name())));
    else
        snakehead::print("shrinking: returned");
    const snakehead::HeapStats s = snakehead::heap_stats();
    // the tree holds a few hundred items; the steps made tens of thousands of objects
    snakehead::print(s.collections >= 3 && s.live_objects < 20000 ? "collector ok" : "collector kept too much");
    snakehead::print_stderr(snakehead::format("collections: ", static_cast<std::int64_t>(s.collections),
                                      ", live objects: ", static_cast<std::int64_t>(s.live_objects),
                                      ", live bytes: ", static_cast<std::int64_t>(s.live_bytes),
                                      ", queued: ", tree::queued()));
}

}  // namespace

int main(int argc, char** argv)
{
    return snakehead::run_host(run, argc, argv);
}
