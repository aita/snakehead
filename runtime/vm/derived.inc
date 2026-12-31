// SPDX-License-Identifier: MIT
// Part of vm.cpp, after loading.inc: the classes of a loaded module that derive from the program's or the standard library's
// (docs/design/loading.md, 11).
//
// Compiled code knows every class below its own, so there is one below each that a loaded module may derive from
// (compiler/ocaml/src/driver/adapters.ml): the adapter, whose methods ask over_member for those of the object's class. A class
// statement of a loaded module is compiled as a class of its own, `own`, with what its body binds. The class that Python
// code sees is made here: below the adapter, with the members of `own`. Its objects are the adapter's but for their type, on the VM or in C++.
//
// In a program compiled to C++ an adapter is C++'s for the program's classes, and the VM's for those of the image of standard modules: `theirs`.
//
// An object whose base's __init__ has not run yet is of another type, `before`, which is below nothing: compiled code takes none.

// What the program says of a class (Adapters: a line of facts each)
struct Derivable {
    std::string module, name;
    std::string why;   // none derives from it, and why
    bool init = false;   // an __init__ that has to run
    std::vector<std::string> abstract, methods, properties, constants, fields;
    std::vector<std::pair<std::string, std::string>> refused;
    std::vector<std::string> class_level;   // (of the methods)
    struct Default {
        std::string method, at, value;
    };
    std::vector<Default> defaults;
    Handed get{};
};
std::vector<Derivable*>& derivables()
{
    static std::vector<Derivable*> all;
    return all;
}
bool among(const std::vector<std::string>& names, std::string_view name) { return std::find(names.begin(), names.end(), name) != names.end(); }

}  // namespace (the class's members name the type)
struct Derived {
    VClass vc, before;
    const VClass* own = nullptr;
    const VClass* first = nullptr;          // (line_of) the first form of the class, whose attributes it has; null: `own` has them
    const Descriptor* is = nullptr;         // the class that Python code sees: this one, or the one that it stands for in another line
    const Descriptor* base = nullptr;       // the program's class at the line's end; null: object
    Derived* above = nullptr;               // the loaded module's class it derives from, or null
    const Descriptor* adapter = nullptr;
    const Derivable* of = nullptr;
    std::vector<std::string> abstract;      // what has no implementation yet
#if SNAKEHEAD_VM_BORDER
    snakehead::dyn::ClassTable before_table{};
#endif
};
namespace {

#if SNAKEHEAD_VM_BORDER
bool theirs(const Descriptor* adapter) { return adapter->type->trace != trace_vobj; }
#else
constexpr bool theirs(const Descriptor*) { return false; }
#endif
const Descriptor* type_of_box(Word w) { return reinterpret_cast<const Descriptor*>(fields_of(w.p)[0].p); }
const VClass* class_named(const Descriptor* d)
{
    for (const auto& [n, c] : linker.classes)
        if (c->descp == d)
            return c;
    return nullptr;
}
std::unordered_map<const Descriptor*, Derived*>& derived_types()   // (both of each)
{
    static std::unordered_map<const Descriptor*, Derived*> all;
    return all;
}
Derived* derived_of(const Descriptor* d)
{
    const auto& all = derived_types();
    const auto it = all.find(d);
    return it == all.end() ? nullptr : it->second;
}
Derived* derived_of(const Object* o) { return o == nullptr ? nullptr : derived_of(descriptor_of(o)); }
const VClass* derived_class(const Descriptor* d)
{
    const Derived* const k = derived_of(d);
    return k == nullptr ? nullptr : &k->vc;
}

// CPython's error of making an object of the class d, which has these methods without an implementation
void note_abstract_class(const Descriptor* d, std::string_view name, std::vector<std::string> methods)
{
    std::sort(methods.begin(), methods.end());
    std::string text = "Can't instantiate abstract class " + std::string(name) + " without an implementation for abstract method" + (methods.size() == 1 ? " " : "s ");
    for (std::size_t i = 0; i < methods.size(); i++)
        text += (i == 0 ? "'" : ", '") + methods[i] + "'";
    snakehead::dyn::note_abstract(d, text);
}

void derivable_facts(const str& module, const str& facts, const Handed& get)
{
    Derivable* d = nullptr;
    const std::string text = facts.text();
    for (std::size_t i = 0; i < text.size();) {
        const std::size_t end = std::min(text.find('\n', i), text.size());
        const std::string line = text.substr(i, end - i);
        i = end + 1;
        const std::string rest = line.size() > 2 ? line.substr(2) : "";
        const std::size_t space = std::min(rest.find(' '), rest.size());
        const std::string name = rest.substr(0, space), why = space < rest.size() ? rest.substr(space + 1) : "";
        if (line[0] == 'c' || line[0] == 'n') {
            d = new Derivable;
            d->module = module.text();
            d->name = name;
            d->why = why;
            d->get = get;
            derivables().push_back(d);
            continue;
        }
        switch (line[0]) {
        case 'i': d->init = true; break;
        case 'a': d->abstract.push_back(name); break;
        case 'm': d->methods.push_back(name); break;
        case 's': d->class_level.push_back(name); break;
        case 'p': d->properties.push_back(name); break;
        case 'v': d->constants.push_back(name); break;
        case 'f': d->fields.push_back(name); break;
        case 'x': d->refused.emplace_back(name, why); break;
        case 'd': d->defaults.push_back({name, why.substr(0, why.find(' ')), why.substr(why.find(' ') + 1)}); break;
        default: break;
        }
    }
    // (one compiled to C++: note_given_class)
    for (const Derivable* x : derivables())
        if (!x->abstract.empty() && x->module == module.view())
            for (const auto& [n, c] : linker.classes)
                if (c->module == x->module && c->name == x->name && snakehead::dyn::abstract_text(c->descp) == nullptr)
                    note_abstract_class(c->descp, x->name, x->abstract);
}

// x, which a module of the program's gives by a name: a class with methods without an implementation is noted as such
void note_given_class(Word x)
{
    if (!is_typebox(x))
        return;
    const Descriptor* const d = type_of_box(x);
    const auto is = [&](const Derivable* k) { return k->name == snakehead::type_attr_qualname(d).view() && k->module == snakehead::type_attr_module(d).view(); };
    for (const Derivable* k : derivables())
        if (!k->abstract.empty() && is(k) && snakehead::dyn::abstract_text(d) == nullptr)
            note_abstract_class(d, k->name, k->abstract);
}

#if SNAKEHEAD_VM_OWN_ROOTS
void trace_derivables(Tracer& t) noexcept
{
    for (const Derivable* d : derivables()) {
#if SNAKEHEAD_VM_BORDER
        trace(t, d->get);
#else
        mark_raw(t, d->get);
#endif
    }
}
#endif

// The names of c's own class attributes
std::vector<std::string> attribute_names_of(const VClass* c)
{
    std::vector<std::string> names;
    if (const std::string prefix = attrs_prefix(c); !prefix.empty())
        for (const auto& [g, at] : linker.globals)
            if (g.starts_with(prefix))
                names.push_back(g.substr(prefix.size()));
    return names;
}
bool shown_member(std::string_view n) { return !n.empty() && n[0] != '$' && !n.starts_with("_snk_") && n.find('@') == std::string_view::npos; }

// A parameter's default as Driver.Adapters writes a constant's (shown_constant); empty: none that is written so
std::string default_text(const Func::Param& p)
{
    switch (p.dflt) {
    case 1: return "None";
    case 2: return "False";
    case 3: return "True";
    case 4: return "i" + std::to_string(p.i());
    case 5: {
        char text[40];
        // (as printf's "%.17g")
        return "f" + std::string(text, std::to_chars(text, text + sizeof text, p.f(), std::chars_format::general, 17).ptr);
    }
    case 6: return "s" + std::string(p.s());
    default: return "";
    }
}

bool is_class_level(const VClass* c, std::string_view name)
{
    return std::any_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 6 && m.first == name; });
}

bool no_override(const std::string& cls, std::string_view name, const Derivable& d, const std::string& why)
{
    throw_refused<TypeError>("class " + cls + ": '" + std::string(name) + "' of the class '" + d.name + "' cannot be overridden by a loaded module: " + why + " (Snakehead)");
    return false;
}
bool attributes_fit(const VClass* own, const std::string& cls, const Derivable& d);
// Whether what `own` binds may be there in a class below d's; false: a TypeError is pending
bool members_fit(const VClass* own, const std::string& cls, const Derivable& d)
{
    const auto no = [&](std::string_view name, const std::string& why) { return no_override(cls, name, d, why); };
    const auto refused = [&](std::string_view name) {
        for (const auto& [n, why] : d.refused)
            if (n == name)
                return no(name, why), true;
        return false;
    };
    for (const auto& [name, f] : own->methods) {
        if (!shown_member(name) || name == "__init__")
            continue;
        const bool property = is_property(own, name);
        if (refused(name))
            return false;
        if (property ? among(d.methods, name) : among(d.properties, name))
            return no(name, property ? "it is a method there, and a property here" : "it is a property there, and a method here");
        if (among(d.methods, name) && among(d.class_level, name) != is_class_level(own, name))
            return no(name, is_class_level(own, name) ? "it is a method there, and a static or a class method here" : "it is a static or a class method there, and a method here");
        if (among(d.constants, name) || among(d.fields, name))
            return no(name, "it is an attribute there, and a method or a property here");
        // (compiled code gives an argument that a call leaves out itself)
        for (const Derivable::Default& x : d.defaults) {
            if (x.method != name)
                continue;
            const Func::Param* p = nullptr;
            if (x.at[0] == '=') {
                for (const Func::Param& q : f->params)
                    if (q.name == std::string_view(x.at).substr(1))
                        p = &q;
            } else if (const std::size_t i = std::stoul(x.at) + 1; i < f->params.size())
                p = &f->params[i];
            if (p != nullptr && p->kind < 3 && p->dflt != 0 && default_text(*p) != x.value)
                return no(name, "its parameter " + std::string(p->name) + " has another default value there: write the same one");
        }
    }
    return attributes_fit(own, cls, d);
}
bool attributes_fit(const VClass* own, const std::string& cls, const Derivable& d)
{
    for (const std::string& name : attribute_names_of(own)) {
        if (name == "_snk_own_fields")   // (@dataclass is on it: Syntax.Loaded.data_class)
            for (const auto& [n, why] : d.refused)
                if (n == name)
                    return throw_refused<TypeError>("class " + cls + ": @dataclass is not supported yet on a class that derives from '" + d.name + "': " + why + " (Snakehead)"), false;
        if (!shown_member(name))
            continue;
        for (const auto& [n, why] : d.refused)
            if (n == name)
                return no_override(cls, name, d, why);
    }
    return true;
}

const Func* find_own(const Derived* k, std::string_view name)
{
    for (const auto& [n, m] : k->own->methods)
        if (n == name)
            return m;
    return nullptr;
}
// The first of `own`'s functions and class attributes that has the name, from k up; the class it is in
const VClass* own_member(const Derived* k, std::string_view name, const Func** f, Word** attr)
{
    for (; k != nullptr; k = k->above) {
        for (const auto& [n, m] : k->own->methods)
            if (n == name)
                return *f = m, k->own;
        if (const int g = class_attr_place(k->first != nullptr && !name.starts_with("_snk_") ? k->first : k->own, name, nullptr, true); g >= 0 && !not_given(*linker.globals[static_cast<std::size_t>(g)].second))
            return *attr = linker.globals[static_cast<std::size_t>(g)].second, k->own;
    }
    return nullptr;
}

snakehead::str derived_text(Object* o, std::string_view name)
{
#if SNAKEHEAD_VM_BORDER
    const Entered entered;
#endif
    const Func* f = nullptr;
    Word* attr = nullptr;
    Word self = wp(o);
    (void)own_member(derived_of(o), name, &f, &attr);
    const Word w = f == nullptr ? Word() : dyn_call(f, &self, 1, 1);
    if (raised())
        return str("");
    if (any_kind(w) != A_OBJ || w.p == nullptr || w.p->type != &StrObject::gc_type)
        return throw_text<TypeError>(std::string(name) + " returned non-string (type " + any_type_name(w) + ")"), str("");
    return as_str(w);
}
snakehead::str derived_exception_str(BaseException* e) { return derived_text(e, "__str__"); }
snakehead::str derived_exception_repr(BaseException* e) { return derived_text(e, "__repr__"); }

void name_class(VClass& c, const std::string& name, const VClass* own, const Descriptor* base)
{
    c.name = own->name.substr(0, own->name.rfind('.') + 1) + name;   // (f.<locals>.C, as any class in a function: module_end)
    c.module = own->module;
    c.qualname = own->qualname;
    if (const std::size_t at = c.qualname.rfind("_snk_own_"); at != std::string::npos)
        c.qualname = c.qualname.substr(0, at) + name;
    c.link = own->link;   // (its class attributes are there: attrs_prefix)
    c.descp = &c.desc;
    c.gctype.extension = &c.desc;
    c.display.clear();
    if (base != nullptr) {
        c.display.assign(base->display, base->display + base->depth);
        c.display.push_back(base);
    }
}

void retype(Object* o, const snakehead::gc::Type* t) { snakehead::store(o->type, t); }

// -- several bases, and classes of other loaded modules ------------------------------------------------
//
// A loaded module's class that derives from nothing of the program's is compiled as any other: its methods take its own objects alone, whose
// fields have their places. So it has a second form (Syntax.Loaded, twin), whose methods take any object, for the classes that derive
// from it elsewhere, or beside one of the program's. An object of such a class is none of the first form's to compiled code (is_subtype); isinstance()
// and issubclass() ask `stands` too.
//
// The classes of a class statement are put in one line, as CPython's __mro__ has them: those of loaded modules, each with what its own body
// binds, and then one of the program's or the library's (_snakehead_plain.Plain where there is none).

// A class of a loaded module in that line
struct Entry {
    const VClass* own;     // the methods
    const VClass* first;   // the first form, which has the class attributes; null: `own` has them
    const Descriptor* is;  // the class that Python code sees
    const std::vector<std::string>* abstract;
    bool operator==(const Entry& o) const { return is == o.is; }
};
struct Twin {
    const VClass* own;
    std::vector<std::string> abstract;
};
std::unordered_map<const Descriptor*, Twin>& twins()
{
    static std::unordered_map<const Descriptor*, Twin> all;
    return all;
}
struct Line {
    std::vector<Entry> loaded;
    const Descriptor* program = nullptr;   // the class after them, or null
};

bool own_form(const VClass* own)
{
    // (an image from outside may say anything: only a class whose methods the check takes as those of any object, verify.cpp's takes_any)
    return own != nullptr && own->derived == nullptr && own->image != nullptr && own->image->loaded && std::string_view(own->link).substr(own->link.rfind('.') + 1).starts_with("_snk_own_");
}
bool loaded_class(const Descriptor* b)
{
    const VClass* const c = class_named(b);
    return c != nullptr && c->image != nullptr && c->image->loaded && !own_form(c);
}
Derived* node_of(const Descriptor* d, const VClass* own)
{
    Derived* k = derived_of(d);
    while (k != nullptr && k->own != own)
        k = k->above;
    return k;
}
// The line of the class b; false: a TypeError is pending
bool line_of(const std::string& name, const Descriptor* b, Line& line)
{
    if (Derived* const k = derived_of(b); k != nullptr) {
        for (const Derived* n = k; n != nullptr; n = n->above)
            line.loaded.push_back({n->own, n->first, n->is, &n->abstract});
        line.program = k->base;
        return true;
    }
    if (!loaded_class(b)) {
        line.program = b;
        return true;
    }
    for (const Descriptor* d = b; d != nullptr; d = d->base) {
        if (!loaded_class(d)) {
            line.program = d == &snakehead::dyn::PlainObject::descriptor ? nullptr : d;
            return true;
        }
        const auto at = twins().find(d);
        if (at == twins().end())
            return throw_refused<TypeError>("class " + name + ": a loaded module cannot derive from the class '" + snakehead::type_attr_module(d).text() + "." + snakehead::type_attr_qualname(d).text()
                                            + "' of another one, or beside another base: it has something that is not supported there yet (Snakehead)"), false;
        line.loaded.push_back({at->second.own, class_named(d), d, &at->second.abstract});
    }
    return true;
}
// The lines of a class statement's bases as one (C3); false: a TypeError is pending
bool merged(const std::string& name, const std::vector<const Descriptor*>& bases, Line& out)
{
    std::vector<std::vector<Entry>> rest;
    std::vector<Entry> order;
    for (const Descriptor* const b : bases) {
        Line l;
        if (!line_of(name, b, l))
            return false;
        if (!l.loaded.empty() && b == l.loaded.front().is)
            order.push_back(l.loaded.front());
        if (l.program != nullptr) {
            if (out.program == nullptr || is_subtype(l.program, out.program))
                out.program = l.program;
            else if (!is_subtype(out.program, l.program))
                return throw_refused<TypeError>("class " + name + ": two bases of the program's or the standard library's, '" + snakehead::type_attr_qualname(out.program).text() + "' and '"
                                                + snakehead::type_attr_qualname(l.program).text() + "', are not supported yet (Snakehead)"), false;
        }
        // (the program's class comes last in the line: one written before a loaded module's has its methods first in CPython)
        if (l.loaded.empty() && b != bases.back() && l.program != nullptr)
            for (std::size_t i = static_cast<std::size_t>(std::find(bases.begin(), bases.end(), b) - bases.begin()) + 1; i < bases.size(); i++)
                if (derived_of(bases[i]) != nullptr || loaded_class(bases[i]))
                    return throw_refused<TypeError>("class " + name + ": its base '" + snakehead::type_attr_qualname(b).text() + "' is not supported before '"
                                                    + snakehead::type_attr_qualname(bases[i]).text() + "', a loaded module's class, yet: write that one first (Snakehead)"), false;
        rest.push_back(std::move(l.loaded));
    }
    rest.push_back(std::move(order));
    for (;;) {
        bool any = false;
        const Entry* next = nullptr;
        for (const auto& l : rest) {
            if (l.empty())
                continue;
            any = true;
            const Entry& e = l.front();
            if (std::none_of(rest.begin(), rest.end(), [&](const auto& o) { return !o.empty() && std::find(o.begin() + 1, o.end(), e) != o.end(); })) {
                next = &e;
                break;
            }
        }
        if (!any)
            return true;
        if (next == nullptr) {
            std::string text;
            for (const Descriptor* const b : bases)
                text += (text.empty() ? "" : ", ") + snakehead::type_attr_name(b).text();
            return throw_text<TypeError>("Cannot create a consistent method resolution order (MRO) for bases " + text), false;
        }
        const Entry e = *next;
        out.loaded.push_back(e);
        for (auto& l : rest)
            if (!l.empty() && l.front() == e)
                l.erase(l.begin());
    }
}

// What says of the class b; null: object
const Derivable* derivable_of(const Descriptor* b)
{
    const auto named = [](const std::string& module, const std::string& name) {
        const Derivable* d = nullptr;
        for (const Derivable* x : derivables())
            if (x->name == name && x->module == module)
                d = x;
        return d;
    };
    const std::string of = b == nullptr ? "Plain" : snakehead::type_attr_qualname(b).text(), module = b == nullptr ? "" : snakehead::type_attr_module(b).text();
    if (const Derivable* const d = named(module, of); d != nullptr)
        return d;
    if (b != nullptr && module != "builtins")
        return nullptr;
    // (of a library's module, which has a class below each built-in exception)
    if (const Word made = import_module("_snakehead_plain", false); raised() || made.p == nullptr)
        return nullptr;
    return named("_snakehead_plain", b == nullptr ? of : of + "_");
}

// -- what isinstance() and C.name of a first form ask -----------------------------------------------

bool stands(const Descriptor* d, const Descriptor* t)
{
    for (const Derived* k = derived_of(d); k != nullptr; k = k->above)
        if (k->is == t || (k->first != nullptr && is_subtype(k->is, t)))
            return true;
    return false;
}
// The compiler's own attribute `name` of the second form of the class d, or of a class above it
Word* own_form_attr(const Descriptor* d, std::string_view name)
{
    const Func* f = nullptr;
    Word* attr = nullptr;
    if (const Derived* const k = derived_of(d); k != nullptr)
        return own_member(k, name, &f, &attr) != nullptr ? attr : nullptr;
    for (; d != nullptr; d = d->base)
        if (const auto at = twins().find(d); at != twins().end())
            if (const int g = class_attr_place(at->second.own, name, nullptr, true); g >= 0)
                return linker.globals[static_cast<std::size_t>(g)].second;
    return nullptr;
}
// t.name for the object o, of a class that stands for t; null: o is no such object
const Func* own_form_method(Word o, const Descriptor* t, std::string_view name)
{
    const Derived* k = any_kind(o) == A_OBJ ? derived_of(o.p) : nullptr;
    while (k != nullptr && k->is != t)
        k = k->above;
    const Func* f = nullptr;
    Word* attr = nullptr;
    return k != nullptr && own_member(k, name, &f, &attr) != nullptr ? f : nullptr;
}
Derived* made_class(const VClass* own, const VClass* first, const Descriptor* is, Derived* above, const Descriptor* program, const Descriptor* adapter, const Derivable* d, const std::string& name, const std::vector<std::string>& abstract);

// The class e.is in a line with `above` and the program's class after it: itself, or one that stands for it there
Derived* placed(const Entry& e, Derived* above, const Descriptor* program, const Descriptor* adapter, const Derivable* d)
{
    for (const auto& [desc, k] : derived_types())
        if (k->is == e.is && k->above == above && k->adapter == adapter)
            return k;
    return made_class(e.own, e.first, e.is, above, program, adapter, d, snakehead::type_attr_name(e.is).text(), *e.abstract);
}

// class NAME(base): `own`. (A tuple: several bases. NAME "": the second form of the class `base`)
Word derive_class(Word own_type, Word base, const std::string& name, const std::string& abstract)
{
    const VClass* const own = is_typebox(own_type) ? class_named(type_of_box(own_type)) : nullptr;
    if (!own_form(own))
        return throw_refused<TypeError>("class " + name + ": it has no body of its own (Snakehead)"), Word();
    std::vector<std::string> missing;
    for (std::size_t i = 0; i < abstract.size();) {
        const std::size_t end = std::min(abstract.find(' ', i), abstract.size());
        missing.push_back(abstract.substr(i, end - i));
        i = end + 1;
    }
    if (name.empty()) {
        if (is_typebox(base) && loaded_class(type_of_box(base)) && class_named(type_of_box(base))->image == own->image)
            twins().insert_or_assign(type_of_box(base), Twin{own, missing});
        return base;
    }
    std::vector<const Descriptor*> bases;
    for (std::int64_t i = 0, n = is_tuple_w(base) ? tuple_size(base.p) : 1; i < n; i++) {
        const Word b = is_tuple_w(base) ? fields_of(base.p)[i] : base;
        if (!is_typebox(b))
            return throw_refused<TypeError>("class " + name + ": its base is a '" + any_type_name(b) + "', no class"), Word();
        if (type_of_box(b) != &snakehead::dyn::PlainObject::descriptor)
            bases.push_back(type_of_box(b));
    }
    Line line;
    if (!merged(name, bases, line))
        return Word();
    const Derivable* const d = derivable_of(line.program);
    if (raised())
        return Word();
    if (d == nullptr || !d->why.empty()) {
        const Descriptor* const b = line.program == nullptr ? &snakehead::dyn::PlainObject::descriptor : line.program;
        return throw_refused<TypeError>("class " + name + ": a loaded module cannot derive from the class '" + snakehead::type_attr_module(b).text() + "." + snakehead::type_attr_qualname(b).text() + "'"
                                        + (d != nullptr ? ": " + d->why : ": it is none of those that the program and the standard library have ready for that") + " (Snakehead)"), Word();
    }
    if (!members_fit(own, name, *d))
        return Word();
    for (const Entry& e : line.loaded) {
        if (e.own == own)   // (super() goes by the statement: class_of_super)
            return throw_refused<TypeError>("class " + name + ": it derives from a class that the same statement made (Snakehead)"), Word();
        if (!members_fit(e.own, snakehead::type_attr_name(e.is).text(), *d) || (e.first != nullptr && !attributes_fit(e.first, snakehead::type_attr_name(e.is).text(), *d)))
            return Word();
    }
    const Descriptor* adapter = nullptr;
    for (const auto& [desc, k] : derived_types())
        if (k->of == d)
            adapter = k->adapter;
    if (adapter == nullptr) {
        Word x[] = {handed(d->get), of_str(str(std::string_view(d->name)))};
        const Word made = dyn_call_any(x, 2, no_names);
        if (raised())
            return Word();
        if (!is_typebox(made))
            return throw_refused<TypeError>("class " + name + ": the program has no class below '" + d->name + "' for it (Snakehead)"), Word();
        adapter = type_of_box(made);
    }
    snakehead::dyn::stands_for.store(&stands, std::memory_order_relaxed);
    Derived* above = nullptr;
    for (std::size_t i = line.loaded.size(); i-- > 0;)
        above = placed(line.loaded[i], above, line.program, adapter, d);
    Derived* const k = made_class(own, nullptr, nullptr, above, line.program, adapter, d, name, missing);
    return box_type(&k->vc.desc);
}
Derived* made_class(const VClass* own, const VClass* first, const Descriptor* is, Derived* above, const Descriptor* program, const Descriptor* adapter, const Derivable* d, const std::string& name, const std::vector<std::string>& abstract)
{
    auto* const k = new Derived;   // (as long as the program)
    k->own = own;
    k->above = above;
    k->adapter = adapter;
    k->of = d;
    k->first = first;
    k->is = is != nullptr ? is : &k->vc.desc;
    k->base = program;
    const Descriptor* const base_desc = above != nullptr ? above->vc.descp : adapter;
    VClass& c = k->vc;
    if (theirs(adapter)) {
        c.gctype = *adapter->type;
        c.base_vc = above != nullptr ? &above->vc : nullptr;
        c.image = own->image;
    } else {
        c = above != nullptr ? above->vc : *class_named(adapter);
        c.base_vc = above != nullptr ? &above->vc : class_named(adapter);
        c.covers = -1;
        c.hides = false;
#if SNAKEHEAD_VM_JIT
        c.by_identity = 0;
#endif
    }
    c.derived = k;
    // its methods, and its base's kinds of members after its own
    c.methods = own->methods;
    std::vector<std::pair<std::string, std::uint8_t>> members = own->members;
    members.insert(members.end(), c.members.begin(), c.members.end());
    if (above != nullptr && theirs(adapter))
        members.insert(members.end(), above->vc.members.begin(), above->vc.members.end());
    c.members = std::move(members);
    name_class(c, name, own, base_desc);
    if (first != nullptr) {   // (whose class attributes are its: attrs_prefix)
        c.link = first->link;
        c.name = first->name;
        c.qualname = first->qualname;
        c.module = first->module;
    }
    const auto described = [&](VClass& v, const Descriptor* up) {
        v.desc = Descriptor{v.qualname.c_str(), up, &v.gctype, v.module.c_str(), 0, Kind::Class, adapter->flags, adapter->object_offset,
                            static_cast<std::uint32_t>(v.display.size()), v.display.empty() ? nullptr : v.display.data()};
    };
    described(c, base_desc);
    k->before = c;
    name_class(k->before, name, own, nullptr);
    k->before.base_vc = nullptr;
    k->before.vtable.clear();
    for (std::string_view& f : k->before.fields)
        if (f != "<attrs>")
            f = "";
    described(k->before, nullptr);
    linker.classes.emplace_back(own->link + "$" + std::to_string(derived_types().size()), &c);
    derived_types()[&c.desc] = k;
    derived_types()[&k->before.desc] = k;

    // (as CPython names them: f of the class C is C.f)
    if (const std::string written = "_snk_own_" + name + "."; own->image != nullptr)
        for (Func* f : own->image->funcs)
            if (const std::size_t at = f->qualname.find(written); at != std::string_view::npos && f->name.starts_with(own->link + "."))
                f->qualname = *new std::string(std::string(f->qualname.substr(0, at)) + name + std::string(f->qualname.substr(at + written.size() - 1)));

    // the methods without an implementation
    const std::vector<std::string>& before = above != nullptr ? above->abstract : d->abstract;
    k->abstract = abstract;
    const std::vector<std::string> given = attribute_names_of(first != nullptr ? first : own);
    for (const std::string& n : before)
        if (!among(k->abstract, n) && !among(given, n) && std::none_of(own->methods.begin(), own->methods.end(), [&](const auto& m) { return m.first == n; }))
            k->abstract.push_back(n);
    if (!k->abstract.empty())
        note_abstract_class(&c.desc, name, k->abstract);

    if (is_subtype(adapter, &BaseException::descriptor)) {
        const Func* f = nullptr;
        Word* attr = nullptr;
        if (own_member(k, "__str__", &f, &attr) != nullptr)
            snakehead::register_exception_str(&c.desc, derived_exception_str);
        if (own_member(k, "__repr__", &f, &attr) != nullptr)
            snakehead::register_exception_repr(&c.desc, derived_exception_repr);
    }
#if SNAKEHEAD_VM_BORDER
    if (theirs(adapter)) {
        file_class(&c);
        class_over(&c)->table.clone = [](const Object* o) {
            const Derived* const its = derived_of(o);
            const Any made = snakehead::dyn::border::clone_of(its->adapter, o);
            if (made.object() == nullptr)
                return made;
            retype(made.object(), &its->vc.gctype);
            return Any::of_object(&its->vc.desc, made.object());
        };
        k->before_table = class_over(&c)->table;
        k->before_table.type = &k->before.desc;
        k->before_table.extras = snakehead::dyn::border::extras_from(adapter);
        (void)snakehead::dyn::register_class(&k->before_table);
    }
#endif
    if (!c.exception && (c.str_ != nullptr || c.repr != nullptr || c.dataclass_repr)) {
        snakehead::register_object_str(&c.desc, vm_object_str);
        snakehead::register_object_repr(&c.desc, vm_object_repr);
    }
    return k;
}

// -- its objects ------------------------------------------------------------------------------------

// What a loaded module has of o: v.name as its class k's member; a property's getter is called
Word member_of(const VClass* in, const Func* f, const Word* attr, Word self, std::string_view name)
{
    if (f == nullptr)
        return of_class(self, *attr);
    return is_property(in, name) ? dyn_call(f, &self, 1, 1) : wp(new_fn(f, self.p, 0));
}

#if SNAKEHEAD_VM_BORDER
// f(self, x...) of the program's class d, or one above it; false: there is none
bool program_call(const Descriptor* d, std::string_view name, Word* x, std::uint32_t n, const Names& kws, Word* out)
{
    Few<Any> a(n);
    for (std::uint32_t i = 0; i < n; i++)
        a[i] = over(x[i]);
    if (raised())
        return true;
    const Left left;
    Any r;
    if (!snakehead::dyn::border::call_from(d, name, a.data(), n, kws.data(), kws.size(), r))
        return false;
    *out = raised() ? Word() : back(r);
    return true;
}
#endif

// The base's __init__ of x[0], with the arguments after it
void base_init(Word* x, std::uint32_t n, const Names& kws)
{
    Object* const o = x[0].p;
    const Derived* const k = derived_of(o);   // (of the object's own class, whichever's __init__ calls)
    const bool first = o->type == &k->before.gctype;
    if (first)
        retype(o, &k->vc.gctype);
#if SNAKEHEAD_VM_BORDER
    if (Word r; theirs(k->adapter))
        (void)program_call(k->adapter, "__init__", x, n, kws, &r);
    else
#endif
    if (const Func* const f = find_method(class_named(k->adapter), "__init__"); f != nullptr)
        (void)dyn_call(f, x, n, 1, kws);
    if (raised() && first)   // (some of its fields may have no value)
        retype(o, &k->before.gctype);
}

Word blank_of(const Derived* k)
{
#if SNAKEHEAD_VM_BORDER
    if (theirs(k->adapter)) {
        const Left left;
        return wp(snakehead::dyn::border::blank_of(k->adapter).object());
    }
#endif
    return wp(new_object(const_cast<VClass*>(&k->vc)));
}

// The class as an object that no __init__ ran on, which its static and class methods run on when they are called on it
Word class_object_of(const Derived* k)
{
    const Word o = blank_of(k);
    if (raised() || o.p == nullptr)
        return raised() ? Word() : (throw_refused<TypeError>("a method of the class '" + k->vc.name + "' cannot be called on it by a loaded module (Snakehead)"), Word());
    retype(o.p, &k->vc.gctype);
    return o;
}
// self, or what stands for it where it is such a class (the `cls` of a class method)
Word object_or_class(Word self)
{
    const Derived* const k = is_typebox(self) ? derived_of(type_of_box(self)) : nullptr;
    return k == nullptr ? self : class_object_of(k);
}
const Derived* derived_or_class(Word self) { return is_typebox(self) ? derived_of(type_of_box(self)) : any_kind(self) == A_OBJ ? derived_of(self.p) : nullptr; }

#if SNAKEHEAD_VM_BORDER
// What the class k (v), below one compiled to C++, has from that one: C.name
bool theirs_type_attr(const Derived* k, Word v, std::string_view name, Word* out)
{
    if (!theirs(k->adapter))
        return false;
    if (among(k->of->class_level, name))
        return *out = new_native_bound(v, name), true;
    const Word above = box_type(k->adapter->base);
    if (const Word there = defer(DOp::Builtin, "hasattr", {above, of_str(str(name))}); raised() || there.u != anyw::true_)
        return *out = Word(), raised();
    return *out = defer(DOp::GetAttr, name, {above}), true;
}
// ... and C.name(x[1]...) of its static or class method, on the class k; false: it is none of those
bool theirs_class_call(const Descriptor* t, std::string_view name, Word* x, std::uint32_t n, const Names& kws, Word* out)
{
    const Derived* const k = derived_of(t);
    const Func* f = nullptr;
    Word* attr = nullptr;
    if (k == nullptr || !theirs(k->adapter) || !among(k->of->class_level, name) || own_member(k, name, &f, &attr) != nullptr)
        return false;
    *out = Word();
    Few<Word> all(n);
    all[0] = class_object_of(k);
    if (raised())
        return true;
    SNAKEHEAD_VM_HOLD(all[0].p);
    for (std::uint32_t i = 1; i < n; i++)
        all[i] = x[i];
    return program_call(k->adapter->base, name, &all[0], n, kws, out);
}
#endif

// C(x[1]...)
Word make_derived(Derived* k, Word* x, std::uint32_t n, const Names& kws)
{
    const Func* init = nullptr;
    Word* attr = nullptr;
    (void)own_member(k, "__init__", &init, &attr);
    const bool exception = is_subtype(k->adapter, &BaseException::descriptor);
    const Word made = blank_of(k);
    if (raised() || made.p == nullptr)
        return raised() ? Word() : (throw_refused<TypeError>("an object of the class '" + k->vc.name + "' cannot be made by a loaded module (Snakehead)"), Word());
    SNAKEHEAD_VM_HOLD(made.p);
    shade_word(x[0] = made);
    retype(made.p, init != nullptr && k->of->init ? &k->before.gctype : &k->vc.gctype);
    if (exception && kws.empty() && !k->of->init)   // (BaseException.__new__ keeps them)
        set_exception_args_from(x, n);
    if (init != nullptr)
        (void)dyn_call(init, x, n, 1, kws);
    else if (k->of->init)
        base_init(x, n, kws);
    else if (exception ? !kws.empty() : n > 1)
        throw_text<TypeError>(k->vc.name + (exception ? "() takes no keyword arguments" : "() takes no arguments"));
    if (raised())
        return Word();
    if (made.p->type == &k->before.gctype)
        return throw_refused<TypeError>("the __init__ of the class '" + k->vc.name + "' has not called super().__init__(): '" + k->of->name + "' needs it (Snakehead)"), Word();
    return made;
}

// super() of the class `cls` (what its statement was compiled as, or the class itself) with the object self: the class above, or null with
// an exception pending
Derived* class_of_super(Word cls, Word self, std::string_view name)
{
    Derived* k = is_typebox(cls) ? derived_of(type_of_box(cls)) : nullptr;
    const VClass* const own = k == nullptr && is_typebox(cls) ? class_named(type_of_box(cls)) : nullptr;
    auto* o = const_cast<Derived*>(derived_or_class(self));
    while (o != nullptr && o != k && (own == nullptr || o->own != own))
        o = o->above;
    k = k == nullptr ? o : k;
    if (k == nullptr && own != nullptr && !own_form(own) && own->image != nullptr && own->image->loaded)   // (Syntax.Loaded.mixin)
        return throw_text<AttributeError>("'super' object has no attribute '" + std::string(name) + "'"), nullptr;
    if (k == nullptr || o == nullptr)
        return throw_text<TypeError>("super(type, obj): obj (instance of " + std::string(any_type_name(self)) + ") is not an instance or subtype of type ("
                                     + (k == nullptr ? "?" : k->vc.name) + ")."), nullptr;
    return k;
}
bool is_made(const Derived* k, Word self, const std::string& name)
{
    (void)k;
    if (self.p->type != &derived_of(self.p)->before.gctype)
        return true;
    return throw_refused<TypeError>("super()." + name + " before super().__init__() has run: '" + derived_of(self.p)->of->name + "' has no value of its own then (Snakehead)"), false;
}
void no_super_attribute(const std::string& name) { throw_text<AttributeError>("'super' object has no attribute '" + name + "'"); }

// super().name
Word above_get(Word cls, Word self, const std::string& name)
{
    const Derived* const k = class_of_super(cls, self, name);
    if (k == nullptr)
        return Word();
    if (name == "$class")   // (__class__)
        return box_type(k->is);
    if (is_typebox(self)) {
        self = object_or_class(self);
        if (raised())
            return Word();
    }
    SNAKEHEAD_VM_HOLD(self.p);
    const Func* f = nullptr;
    Word* attr = nullptr;
    if (const VClass* const in = own_member(k->above, name, &f, &attr); in != nullptr)
        return member_of(in, f, attr, self, name);
    if (!is_made(k, self, name))
        return Word();
#if SNAKEHEAD_VM_BORDER
    if (theirs(k->adapter)) {
        const Any v = over(self);
        const Left left;
        if (Any r; snakehead::dyn::border::member_from(k->adapter->base, v, name, r))
            return raised() ? Word() : back(r);
        return no_super_attribute(name), Word();
    }
#endif
    const VClass* const c = base_of(class_named(k->adapter));
    if ((f = find_method(c, name)) != nullptr) {
        if (!is_property(c, name))
            return wp(new_fn(f, self.p, 0));
        const Word r = call_function(f, &self, 1);
        return raised() || f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
    }
    if ((f = class_value(c, name)) != nullptr) {
        const Word r = call_function(f, &self, 1);
        return raised() || f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
    }
    if (Word* const x = class_attr(c, name); x != nullptr)
        return of_class(self, *x);
    return no_super_attribute(name), Word();
}

// What `object` and BaseException have of a method that the program's class has not; false: none
bool object_method(const std::string& name, Word* x, std::uint32_t n, Word* out)
{
    Object* const o = x[0].p;
    const bool exception = is_subtype(derived_of(o)->adapter, &BaseException::descriptor);
    if (n == 1 && (name == "__str__" || name == "__repr__")) {
        const bool as_str = name == "__str__";
        if (exception)
            *out = of_str(as_str ? snakehead::exception_str(static_cast<BaseException*>(o)) : snakehead::exception_repr(static_cast<BaseException*>(o)));
        else
            *out = of_str(str(std::string_view(as_str ? any_text(x[0], false) : plain_object_text(o))));
        return true;
    }
    if (n == 2 && name == "__eq__") {
        if (any_same(x[0], x[1]))
            *out = box_bool(true);
        else
            *out = box_type(&snakehead::dyn::not_implemented);
        return true;
    }
    if (n == 1 && name == "__hash__")
        return *out = box_int(static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(o) >> 4)), true;
    if (n == 3 && name == "__setattr__" && any_kind(x[1]) == A_OBJ && x[1].p != nullptr && x[1].p->type == &StrObject::gc_type)
        return dyn_setattr(x[0], as_str(x[1]).view(), x[2]), *out = wp(nullptr), true;
    return false;
}

// super().name(*args, **kws)
Word above_call(Word cls, Word self, const std::string& name, Word args, Word kws)
{
    const Derived* const k = class_of_super(cls, self, name);
    if (k == nullptr)
        return Word();
    if (!is_tuple_w(args))
        return throw_refused<TypeError>("super()." + name + "(...): its arguments are no tuple (Snakehead)"), Word();
    if (is_typebox(self)) {
        self = object_or_class(self);
        if (raised())
            return Word();
    }
    SNAKEHEAD_VM_HOLD(self.p);
    const auto given = static_cast<std::uint32_t>(tuple_size(args.p));
    const Word names = dyn_aslist(kws);
    if (raised())
        return Word();
    const auto named = static_cast<std::uint32_t>(list_size(names.p));
    Few<Word> x(1 + given + named);
    Names by_name;
    x[0] = self;
    for (std::uint32_t i = 0; i < given; i++)
        x[1 + i] = fields_of(args.p)[i];
    for (std::uint32_t i = 0; i < named; i++) {
        const Word key = any_of_element(names.p, i);
        if (any_kind(key) != A_OBJ || key.p == nullptr || key.p->type != &StrObject::gc_type)
            return throw_text<TypeError>("keywords must be strings"), Word();
        x[1 + given + i] = dyn_getitem(kws, key);
        if (raised())
            return Word();
        by_name.push_back(as_str(key).view());   // (the dict keeps it)
    }
    const auto n = static_cast<std::uint32_t>(x.size());
    const Func* f = nullptr;
    Word* attr = nullptr;
    if (name == "$init") {   // (the program's own, of a dataclass: it calls no other's, _snakehead_data.py)
        if (k->of->init)
            base_init(x.data(), n, by_name);
        return raised() ? Word() : wp(nullptr);
    }
    if (const VClass* const in = own_member(k->above, name, &f, &attr); in != nullptr) {
        if (f != nullptr && !is_property(in, name))
            return dyn_call(f, x.data(), n, 1, by_name);
        x[0] = member_of(in, f, attr, self, name);
        return raised() ? Word() : dyn_call_any(x.data(), n, by_name);
    }
    if (name == "__init__") {
        if (k->of->init)
            base_init(x.data(), n, by_name);
        else if (is_subtype(k->adapter, &BaseException::descriptor) && by_name.empty())
            set_exception_args_from(x.data(), n);
        else if (n > 1)
            throw_text<TypeError>("object.__init__() takes exactly one argument (the instance to initialize)");
        return raised() ? Word() : wp(nullptr);
    }
    Word out = wp(nullptr);
    if (!is_made(k, self, name))
        return Word();
#if SNAKEHEAD_VM_BORDER
    if (theirs(k->adapter) && program_call(k->adapter->base, name, x.data(), n, by_name, &out))
        return raised() ? Word() : out;
#endif
    if (!theirs(k->adapter))
        if (const VClass* const c = base_of(class_named(k->adapter)); (f = find_method(c, name)) != nullptr && !is_property(c, name))
            return dyn_call(f, x.data(), n, 1, by_name);
    if (f == nullptr && object_method(name, x.data(), n, &out))
        return raised() ? Word() : out;
    x[0] = above_get(cls, self, name);
    return raised() ? Word() : dyn_call_any(x.data(), n, by_name);
}

// -- what compiled code asks --------------------------------------------------------------------------

// What the class of `self` has for the program's method or property `name`: a function of its arguments; None: nothing
// ("$set_x": a property's setter, Hir.setter_prefix; a class that has the property without one is asked no further)
// ("$class": the class itself, for the cls(...) of a class method of the program's, Decl.add_makers)
Word over_member(Word self, std::string_view name)
{
    const Derived* const k = derived_or_class(self);
    if (k != nullptr && name == "$class")
        return box_type(&k->vc.desc);
    if (name.starts_with("$set_"))
        for (const Derived* c = k; c != nullptr && find_own(c, name) == nullptr; c = c->above)
            if (find_own(c, name.substr(5)) != nullptr)
                return snakehead::dyn::no_setter(to_any(self), name.substr(5)), Word();
    const Func* f = nullptr;
    Word* attr = nullptr;
    if (k == nullptr || own_member(k, name, &f, &attr) == nullptr)
        return wp(nullptr);
    if (f == nullptr)
        return of_class(self, *attr);
    self = object_or_class(self);
    if (raised())
        return Word();
    SNAKEHEAD_VM_HOLD(self.p);
    return wp(new_fn(f, self.p, 0));
}
Word over_value(Object* self, std::string_view name, Word value)
{
    const Derived* const k = derived_of(self);
    const Func* f = nullptr;
    Word* attr = nullptr;
    Word x = wp(self);
    if (k == nullptr || own_member(k, name, &f, &attr) == nullptr)
        return value;
    return attr != nullptr ? *attr : dyn_call(f, &x, 1, 1);
}

std::string plain_object_text(Object* o)
{
    const Descriptor* const d = descriptor_of(o);
    return "<" + snakehead::type_attr_module(d).text() + "." + snakehead::type_attr_qualname(d).text() + " object at " + snakehead::detail::address_text(o) + ">";
}

#if SNAKEHEAD_VM_BORDER
// (the ones of the program's side: border.inc)
const Func* derived_function(Object* self, const char* name)
{
    const Func* f = nullptr;
    Word* attr = nullptr;
    (void)own_member(derived_of(self), name, &f, &attr);
    return f;
}
void derivable_classes(const str& module, const str& facts, Word get) { derivable_facts(module, facts, over(get)); }
#else
void derivable_classes(const str& module, const str& facts, Word get) { derivable_facts(module, facts, get); }
#endif
