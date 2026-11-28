// The driver (hand-written): it makes core Node2Ds on the collector's heap (the core built with
// ENGINE_CORE_GC, linked through snakehead.build's libraries=), sets their transforms and reads the
// world transform back. Plain C++ on the core's headers, so it builds in the header form too.
//
// The runtime a core object needs is what this file supplies, as a compiled game's runtime
// does (tests/core/cpp/gc_runtime.cpp is the fuller test one): a heap object type with a
// gc::Type that traces and finalizes its node, the two hooks the core leaves undefined
// (engine::core::fault, engine::core::idle) and the core's roots linked to the collector.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <new>

#include "the engine's core/node2d.hpp"
#include "the engine's core/object.hpp"
#include "gc/gc.hpp"

// a header in a subdirectory of an include directory, which project_options_test.py writes and
// edits: the object is compiled again when it changes
#if defined(__has_include)
#if __has_include("project_options_marker/marker.hpp")
#include "project_options_marker/marker.hpp"
#endif
#endif

namespace {

namespace core = engine::core;
namespace node = engine::core::node;

struct Thing : core::Object {
    node::Node2D node;
};

Thing *thing_of(snakehead::gc::Object *g) noexcept
{
    return static_cast<Thing *>(static_cast<core::Object *>(g));
}

void trace_thing(snakehead::gc::Object *g, snakehead::gc::Tracer &t) noexcept
{
    node::trace_node(thing_of(g)->node, t);
}

void finalize_thing(snakehead::gc::Object *g) noexcept
{
    Thing *o = thing_of(g);
    node::finalize_node(o->node);
    o->~Thing();
}

const snakehead::gc::Type THING_TYPE = [] {
    snakehead::gc::Type t;
    t.size = sizeof(Thing);
    t.trace = &trace_thing;
    t.finalize = &finalize_thing;
    t.id = 0x7e58;
    return t;
}();

int failures = 0;

void check(bool ok, const char *what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what);
        ++failures;
    }
}

bool near(double a, double b)
{
    return std::fabs(a - b) < 1e-9;
}

Thing *make_thing()
{
    void *cell = nullptr;
    if (snakehead::gc::allocate(sizeof(Thing), &cell) != snakehead::gc::Status::ok || !cell)
        std::abort();
    static_cast<snakehead::gc::Object *>(cell)->type = &THING_TYPE;   // before the constructor runs (gc.hpp)
    const snakehead::gc::Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(&THING_TYPE);
    Thing *o = new (cell) Thing();
    snakehead::gc::set_constructing(outer);
    if (snakehead::gc::adopt(cell, o) != snakehead::gc::Status::ok)
        std::abort();
    core::Object *base = o;
    node::set_node_offset(reinterpret_cast<char *>(&o->node) - reinterpret_cast<char *>(base));
    return o;
}

Thing *pinned = nullptr;

void trace_pinned(snakehead::gc::Tracer &t, void *) noexcept
{
    if (pinned)
        t.mark(pinned);
}

}  // namespace

namespace engine::core {

void fault(const char *message) noexcept
{
    std::printf("FAIL core fault: %s\n", message);
    ++failures;
}

void idle() noexcept {}

}  // namespace engine::core

int main()
{
    check(core::link_roots() == snakehead::gc::Status::ok, "link_roots");
    check(snakehead::gc::add_root_tracer(&trace_pinned, nullptr) == snakehead::gc::Status::ok, "add_root_tracer");

    // a parent at (10, 5) turned a quarter turn, and a child at (2, 0) in its space, turned 0.25
    const double quarter = std::acos(0.0);
    Thing *parent = make_thing();
    pinned = parent;
    Thing *child = make_thing();
    parent->node.set_pos(10.0, 5.0);
    parent->node.set_rotation(quarter);
    child->node.set_pos(2.0, 0.0);
    child->node.set_rotation(0.25);
    check(node::add_child(parent->node, child->node) == node::AddResult::Added, "add_child");

    // the child's origin: the parent's origin plus (2, 0) turned a quarter turn
    node::Matrix m = child->node.world_matrix();
    check(near(m[4], 10.0) && near(m[5], 7.0), "world position");
    // the matrix turns by the summed rotation
    const double turn = quarter + 0.25;
    check(near(m[0], std::cos(turn)) && near(m[1], std::sin(turn)), "world rotation");
    check(near(child->node.world()[6], turn), "summed rotation");

    // a point of the child's space, in the world and back
    double wx = 0, wy = 0, lx = 0, ly = 0;
    node::to_world(child->node, 1.0, 0.0, wx, wy);
    check(near(wx, 10.0 + std::cos(turn)) && near(wy, 7.0 + std::sin(turn)), "to_world");
    check(node::to_local(child->node, wx, wy, lx, ly) && near(lx, 1.0) && near(ly, 0.0), "to_local");

    // moving the parent moves the child's world transform
    parent->node.set_pos(0.0, 0.0);
    check(near(child->node.world_matrix()[4], 0.0) && near(child->node.world_matrix()[5], 2.0),
          "after the parent moved");

    // the collector keeps what the root reaches (the child through the parent's links)
    check(snakehead::gc::collect() == snakehead::gc::Status::ok, "collect");
    check(near(child->node.world_matrix()[5], 2.0), "child kept");

    snakehead::gc::remove_root_tracer(&trace_pinned, nullptr);
    pinned = nullptr;
    core::unlink_roots();
    std::puts(failures == 0 ? "core ok" : "core FAILED");
    return failures == 0 ? 0 : 1;
}
