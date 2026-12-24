// The host's main (run.py is its CPython twin): the modules snakehead.build's register= names, and no others.
#include <cstdint>
#include <initializer_list>
#include <string>

// (the module form imports the runtime as a module)
#ifdef SNAKEHEAD_NO_MODULES
#include "snakehead/program.hpp"
#include "snakehead/snakehead.hpp"
#else
import snakehead;
#endif

namespace {

using namespace snakehead;

const registry::Program& p = program();

void show(const char* what, const registry::Result& r)
{
    if (r)
        print(what, r.value);
    else
        print(what, type_attr_name(descriptor_of(r.outcome.raised)), exception_str(r.outcome.raised));
}
Any number(std::int64_t n) { return box(Int(n)); }
Any text(const char* s) { return box(str(s)); }

registry::Result call(const char* name, registry::Args args = {}, registry::NamedArgs named = {})
{
    return registry::call(*p.find_function(name), args, named);
}
registry::Result make(const char* name, registry::Args args = {}, registry::NamedArgs named = {})
{
    return registry::make(*p.find_class(name), args, named);
}

void run()
{
    show("before start", call("roster.leave", {text("x")}));
    print("start", static_cast<bool>(registry::start(p)));
    for (std::uint16_t i = 0; i < p.nmodules; i++) {
        const registry::Module& m = *p.modules[i];
        std::string all;
        for (std::uint16_t k = 0; k < m.nclasses; k++)
            all += std::string(" ") + m.classes[k].name;
        for (std::uint16_t k = 0; k < m.nfunctions; k++)
            all += std::string(" ") + m.functions[k].name + "()";
        print(str(m.name), str(all.c_str()));
    }
    print("absent", p.find_module("kit.hidden") == nullptr, p.find_function("kit.tools.unlisted") == nullptr);
    show("level", call("kit.tools.level", {text("high")}));
    show("level", call("kit.tools.level", {text("none")}));
    show("odd", call("kit.tools._odd_name"));

    // an exception with fields of its own, and sys.exit()
    const registry::Result bad = call("kit.tools.raises", {number(7)});
    show("raises", bad);
    show("code", registry::get(p, bad.outcome.raised, "code"));
    const registry::Result left = call("roster.leave", {number(3)});
    print("leave", type_attr_name(descriptor_of(left.outcome.raised)), static_cast<bool>(left));

    // values: a named tuple and a value class
    Any a = make("kit.tools.Point", {number(1)}, {{"y", number(8)}}).value;
    const Any b = make("kit.tools.Point", {number(5)}).value;
    const Any mid = call("roster.middle", {a, b}).value;
    show("middle", registry::get(p, mid, "x"));
    show("middle", registry::get(p, mid, "y"));
    show("middle", call("roster.middle", {a}));
    show("Point", make("kit.tools.Point"));
    const Any grid = make("kit.tools.Grid", {number(3), box(1.5)}).value;
    show("area", registry::call_method(p, grid, "area"));
    show("w", registry::get(p, grid, "w"));

    // a list of the host's
    show("total", call("roster.total", {box(list<Any>{number(1), number(2)})}));
    show("total", call("roster.total", {box(list<Any>{number(1), text("2")})}));

    // a class with an abstract method, one that has them all, and its class-level methods
    show("Shape", make("kit.tools.Shape"));
    const Any sq = make("kit.tools.Square", {box(1.5)}).value;
    const Handle<Object*> keep(sq.object());
    collect();
    show("area", registry::call_method(p, keep.get(), "area"));
    show("tag", registry::call_method(p, keep.get(), "tag", {text("red"), text("big")}));
    show("tags", registry::get(p, keep.get(), "tags"));
    show("sized", registry::get(p, registry::call_method(p, keep.get(), "sized", {number(4)}).value, "side"));
    show("area as a field", registry::get(p, keep.get(), "area"));

    // what the record refuses, it says why
    for (const char* name : {"kit.tools.mark", "kit.tools.many", "kit.tools.open_all"}) {
        const registry::Function& f = *p.find_function(name);
        print(str(f.name), str(f.refused != nullptr ? f.refused : "callable"));
    }

    // a program of another version, or with records of another size
    registry::Program other = p;
    print("fits", p.misfit().empty());
    other.version++;
    print("misfit", str(other.misfit().c_str()));
    other = p;
    other.sizes[2] = 8;
    print("misfit", !other.misfit().empty(), other.misfit().starts_with("the program's Class record has 8 bytes"));
}

}  // namespace

int main(int argc, char** argv)
{
    return run_host(run, argc, argv);
}
