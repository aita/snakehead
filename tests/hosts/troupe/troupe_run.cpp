// The host's main (run.py is its CPython twin): it knows no class or function of the script's, only names.
#include <initializer_list>
#include <string>

#include "circus.hpp"
#include "snakehead/program.hpp"

namespace {

using namespace snakehead;

const registry::Program& p = program();

// What a call gave, or what left it
void show(const char* what, const registry::Result& r)
{
    if (r)
        print(what, r.value);
    else
        print(what, type_attr_name(descriptor_of(r.outcome.raised)), exception_str(r.outcome.raised));
}
void show(const char* what, const Outcome& o)
{
    if (o)
        print(what, "done");
    else
        print(what, type_attr_name(descriptor_of(o.raised)), exception_str(o.raised));
}
Any text(const char* s) { return box(str(s)); }
Any number(std::int64_t n) { return box(Int(n)); }

void list_all()
{
    for (std::uint16_t i = 0; i < p.nmodules; i++) {
        const registry::Module& m = *p.modules[i];
        print("module", str(m.name));
        for (std::uint16_t k = 0; k < m.nfunctions; k++) {
            const registry::Function& f = m.functions[k];
            std::string params;
            for (std::uint16_t a = 0; a < f.nparams; a++)
                params += std::string(a == 0 ? "" : ", ") + f.params[a].name + (f.params[a].has_default ? "=" : "");
            print(" ", str((std::string(f.name) + "(" + params + ")").c_str()), str(f.refused != nullptr ? "no" : "yes"));
        }
        for (std::uint16_t k = 0; k < m.nclasses; k++) {
            const registry::Class& c = m.classes[k];
            std::string own;
            for (std::uint16_t a = 0; c.table != nullptr && a < c.table->nfields; a++)
                own += std::string(" ") + c.table->fields[a].name + (c.field_refused[a] != nullptr ? "(no)" : "");
            for (std::uint16_t a = 0; c.table != nullptr && a < c.table->nmethods; a++)
                own += std::string(" ") + c.table->methods[a].name + "()" + (c.method_refused[a] != nullptr ? "(no)" : "");
            for (std::uint16_t a = 0; a < c.noverrides; a++)
                own += std::string(" ") + c.overrides[a] + "!";
            print("  class", str(c.name), str(c.refused != nullptr ? "no" : "yes"), str(own.c_str()));
        }
    }
}

void run()
{
    if (const std::string why = p.misfit(); !why.empty()) {
        print("misfit", str(why.c_str()));
        return;
    }
    show("start", registry::start(p));
    show("start again", registry::start(p));
    list_all();

    // functions: by position, by keyword, defaults, and what is wrong with a call
    show("total", registry::call(*p.find_function("troupe.total"), {box(1.5), number(2)}, {{"scale", box(2.0)}}));
    show("total", registry::call(*p.find_function("troupe.total")));
    show("pair", registry::call(*p.find_function("troupe.pair"), {number(17), number(5)}));
    show("pair", registry::call(*p.find_function("troupe.pair"), {number(17), number(0)}));
    show("pair", registry::call(*p.find_function("troupe.pair"), {number(17)}));
    show("pair", registry::call(*p.find_function("troupe.pair"), {number(17)}, {{"c", number(1)}}));
    show("shows", registry::call(*p.find_function("troupe.shows")));
    print("absent", p.find_function("troupe._private") == nullptr, p.find_function("troupe.nothing") == nullptr,
          p.find_function("pair") == nullptr, p.find_class("acts._Stagehand") == nullptr);

    // a call by name inside a script's call of the host: counted, so that one without an end is a RecursionError
    show("echo", registry::call(*p.find_function("troupe.echo"), {number(5)}));
    show("echo", registry::call(*p.find_function("troupe.echo"), {number(1000000)}));

    // objects made by name, held by the host, collected in between
    Handle<circus::Act*> acts[2]{Handle<circus::Act*>(nullptr), Handle<circus::Act*>(nullptr)};
    const char* const classes[] = {"acts.Juggler", "acts.Star"};
    for (int i = 0; i < 2; i++) {
        auto r = registry::make(*p.find_class(classes[i]), {text(i == 0 ? "Ann" : "Bo")}, {{"balls", number(3 + i)}});
        if (r)
            acts[i] = static_cast<circus::Act*>(r.value.object());
        else
            show(classes[i], r);
        collect();
    }
    show("Juggler", registry::make(*p.find_class("acts.Juggler")));
    show("names", registry::call(*p.find_function("troupe.names"), {text("- ")}));
    for (Handle<circus::Act*>& a : acts) {
        const registry::Class* c = p.class_of(a.get());
        print(str(c->name), c->overrides_method("update"), c->overrides_method("on_end"));
        show("give", registry::call_method(p, a.get(), "give", {registry::make(*p.find_class("acts.Prop"), {text("club")}).value}, {{"count", number(2)}}));
        show("balls", registry::get(p, a.get(), "balls"));
        // the host's own call of the virtual, under an entry
        show("update", enter([&] { a.get()->update(0.5); }));
        print("at", a.get()->at);
        show("juggle", registry::call(*p.find_function("troupe.juggle"), {box(static_cast<const Object*>(a.get()))}));
        collect();
        const auto prop = registry::get(p, a.get(), "prop");
        Object* const o = prop.value.object();
        show("label", registry::get(p, o, "label"));
        show("weight", registry::set(p, o, "weight", box(4.0)));
        show("weight", registry::set(p, o, "weight", text("much")));
        show("label", registry::set(p, o, "label", text("x")));
        const auto more = registry::call_method(p, o, "heavier", {box(1.0), box(2.0), box(3.0)});
        show("heavier", registry::get(p, more.value.object(), "weight"));
        show("nothing", registry::get(p, o, "nothing"));
        show("nothing", registry::call_method(p, o, "nothing"));
    }
}

}  // namespace

bool circus::encore(std::int64_t n) noexcept
{
    return !registry::call(*p.find_function("troupe.echo"), {number(n)});
}

int main(int argc, char** argv)
{
    return run_host(run, argc, argv);
}
