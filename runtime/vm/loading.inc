// SPDX-License-Identifier: MIT
// Part of vm.cpp, where the VM is built to load modules (build.py --loading): importlib.import_module and the
// imports of a loaded module (docs/design/loading.md, 3).
//
// An image ends with a table of its modules (compiler/ocaml/src/vm/vmgen.ml, exports_table): a program's, with the
// names of those that it exports, or a loaded module's own. A module of the table is an object of dynamic
// code (`module_class`), whose attributes are the module's variables where they are, its functions and its classes.

// What the check of an image asks of the runtime (verify.hpp)
const Known known{
    [](std::string_view name, bool* makes) -> const void* {
        for (const BuiltinExc& e : builtin_excs)
            if (name == e.name) {
                *makes = e.make != nullptr;
                return e.desc;
            }
        return nullptr;
    },
    [](const void* a, const void* b) { return is_subtype(static_cast<const Descriptor*>(a), static_cast<const Descriptor*>(b)); },
    [](std::string_view name) { return snakehead::dyn::builtin_type(name) != nullptr; },
};
#define X(name) static_assert(static_cast<int>(CheckedOp::name) == static_cast<int>(DOp::name));
SNAKEHEAD_DYN_OPS(X)
#undef X
static_assert(given_ways == static_cast<std::uint32_t>(Given::Bytes) + 1 && given_ways == static_cast<std::uint32_t>(Given::Loop));   // (a parameter's are those before)

#if SNAKEHEAD_VM_BORDER
using Handed = snakehead::Any;   // (the program's own, or the VM's)
Word handed(const Handed& f) { return back(f); }
#else
using Handed = Word;
Word handed(Handed f) { return f; }
#endif

struct ModuleEntry {
    std::string name;
    std::string file;   // the image's, of a module that was loaded; else empty
    const Image* im = nullptr;
    const Func* init = nullptr;
    bool shown = false;      // whether it may be imported: a program's only where modules in [exports] names it
    bool imported = false;   // its code ran, or is running (`running`)
    bool running = false;
    struct Name {
        std::string_view name;   // (where the image is)
        std::uint8_t kind;       // 0 a variable, 1 a function, 2 a class, 3 a module, 4 a constant, 5 none that is dynamic code's;
                                 // of a module that dynamic code gives: 6 a variable, 7 what stays the same, 8 a module, 10 a variable that
                                 // may be set; of one on the VM: 9 a variable that may not
        std::uint32_t at;
        std::uint32_t line;      // that binds it in the module; of a constant its type
    };
    std::vector<Name> names;
    Word object{};   // (the module's: trace_modules)
    // (of a module that dynamic code gives, `im` null: one compiled to C++, Driver.Exports, or a standard one, Semantic.Given_std)
    Handed get{}, set{};       // functions: the value of a name, and what sets it
    std::vector<Word> got;     // the values of what stays the same, once they were asked for (UNBOUND: not yet)
    std::vector<std::string> about;   // the modules that names are, and why a name cannot be used
    std::vector<char> text;    // the names
};

std::vector<ModuleEntry*>& module_entries()
{
    static std::vector<ModuleEntry*> entries;
    return entries;
}
ModuleEntry* module_named(std::string_view name)
{
    for (ModuleEntry* m : module_entries())
        if (m->name == name)
            return m;
    return nullptr;
}

// The standard modules that the program does not import itself: an image of them (Driver.Standard) and their names, a space between;
// and the modules that the program refuses
struct Standard {
    const std::uint8_t* bytes = nullptr;
    std::size_t size = 0;
    std::string_view names;
    std::string_view refused;
    bool loaded = false;
};
Standard standard;
#if SNAKEHEAD_VM_BORDER
// Whether the program itself is on this VM (shvm), not one compiled to C++ that holds it
bool program_on_vm() { return !linker.images.empty() && !linker.images.front()->loaded && !standard.loaded; }
#endif

bool lists(std::string_view names, std::string_view name)
{
    for (std::size_t i = 0; i < names.size();) {
        const std::size_t end = std::min(names.find(' ', i), names.size());
        if (names.substr(i, end - i) == name)
            return true;
        i = end + 1;
    }
    return false;
}

// The modules of an image that was loaded, by its table (checked, of one from outside the program)
void note_modules(const Image* im, const std::string& file)
{
    // (of the program's images the first alone: another is the standard library's, and a program compiled to C++ has none)
    const bool own = im == linker.images.front() && !im->loaded && !standard.loaded;
    if (im->table == nullptr || (file.empty() && !own))
        return;
    Reader r{im->table, im->table_end};
    (void)r.u32();
    (void)r.text();
    (void)r.text();   // (source_of)
    const std::uint32_t n = r.u32();
    for (std::uint32_t i = 0; i < n && r.error == nullptr; i++) {
        auto* m = new ModuleEntry;
        m->name = r.text();
        m->file = file;
        m->im = im;
        if (const std::uint32_t init = r.u32(); init != 0)
            m->init = im->funcrefs[init - 1];
        m->shown = r.u8() != 0;
        const std::uint32_t count = r.u32();
        for (std::uint32_t k = 0; k < count && r.error == nullptr; k++) {
            ModuleEntry::Name name;
            name.name = r.vtext();
            name.kind = r.u8();
            name.at = r.u32();
            name.line = r.u32();
            m->names.push_back(name);
        }
        module_entries().push_back(m);
    }
    if (!file.empty())
        return;
    standard.names = r.vtext();
    standard.refused = r.vtext();
    standard.size = r.u32();
    standard.bytes = r.p + (4 - (reinterpret_cast<std::uintptr_t>(r.p) & 3)) % 4;
}

// -- a module's object ------------------------------------------------------------------------

VClass module_class;   // its words: the attributes given to it from outside (a dict of strs, or None), its place among the entries

bool is_module_class(const VClass* c) { return c == &module_class; }
#if SNAKEHEAD_VM_BORDER
const Descriptor* module_type() { return module_class.descp; }
#endif
bool is_module(Word w) { return any_kind(w) == A_OBJ && w.p->type == &module_class.gctype; }
ModuleEntry* entry_of(Word m) { return module_entries()[static_cast<std::size_t>(any_Int(fields_of(m.p)[1]).value())]; }

Word module_object(ModuleEntry* m)
{
    if (m->object.p == nullptr) {
        Object* o = new_words(module_class, "module", 2, 0);
        const auto at = std::find(module_entries().begin(), module_entries().end(), m) - module_entries().begin();
        shade_word(fields_of(o)[1] = box_int(at));
        m->object = wp(o);
    }
    return m->object;
}

std::string module_text(Word w)
{
    const ModuleEntry* m = entry_of(w);
    return "<module " + repr(str(std::string_view(m->name))).text() + (m->file.empty() ? ">" : " from " + repr(str(std::string_view(m->file))).text() + ">");
}

const ModuleEntry::Name* module_name(const ModuleEntry* m, std::string_view name)
{
    for (const ModuleEntry::Name& n : m->names)
        if (n.name == name)
            return &n;
    return nullptr;
}

Word* module_extra(Word m, std::string_view name)
{
    Object* const more = fields_of(m.p)[0].p;
    return more == nullptr ? nullptr : dict<str, Word>::of_object(static_cast<VDictS*>(more)).find(str(name));
}

// Whether the module's own code, which is running, has not come to what binds n yet: its functions and classes are
// there from the start, and its variables hold None
bool not_bound_yet(const ModuleEntry* m, const ModuleEntry::Name& n)
{
    if (!m->running || (n.kind > 3 && n.kind != 9))
        return false;
    for (int i = nframes - 1; i >= 0; i--)
        if (frames[i].fn == m->init)
            return frames[i].fn->own_line_at(static_cast<std::uint32_t>(frames[i].ip - frames[i].fn->code) - 1) <= n.line;
    return false;
}

// The image whose code gives a standard module; null where none does, or the program's C++
const Image* image_giving(std::string_view module)
{
    const ModuleEntry* const m = module_named(module);
    if (m == nullptr || m->im != nullptr)
        return nullptr;
    const Word get = handed(m->get);
    return any_kind(get) == A_OBJ && get.p->type == &fn_class_gctype() ? static_cast<const FnObj*>(get.p)->fn->image : nullptr;
}

void note_given_class(Word x);   // (derived.inc)
// The value of `name` in a module that dynamic code gives
Word given(const ModuleEntry* m, std::string_view name)
{
    Word x[] = {handed(m->get), of_str(str(name))};
    return dyn_call_any(x, 2, no_names);
}

// Why a loaded module cannot use a name of the program's, where that is known
std::string why_unused(const ModuleEntry* m, const ModuleEntry::Name* n)
{
    if (m->im != nullptr)
        return !m->im->loaded && n->at != 0 && n->at <= m->im->consts.size() ? ": " + as_str_text(m->im->consts[n->at - 1]) : "";
    return !m->about[n->at].empty() ? ": " + m->about[n->at] : "";
}

// The names that m has, a space between, for dir(m) (stdlib/_dyn_classes.py): of its variables those that have a value
std::string names_of_module(Word w)
{
    const ModuleEntry* const m = entry_of(w);
    std::string all;
    const auto add = [&](std::string_view name) { all.append(name).push_back(' '); };
    for (const ModuleEntry::Name& n : m->names) {
        if (not_bound_yet(m, n))
            continue;
        if (n.kind == 0 || n.kind == 9) {
            const Word x = *m->im->globals[n.at];
            const TypeTag tag = m->im->types[m->im->global_types[n.at]].tag;
            const bool object = tag != T_INT && tag != T_FLOAT && tag != T_BOOL && tag != T_NONE && tag != T_ENUM && tag != T_ANY && tag != T_OPT;
            if (tag == T_ANY ? x.u == UNBOUND : object && x.u == 0)
                continue;
        } else if (n.kind == 6 || n.kind == 10) {
            const Word x = given(m, n.name);
            if (raised()) {   // (no value yet)
                snakehead::take_raised();
                continue;
            }
            if (x.u == UNBOUND)
                continue;
        }
        add(n.name);
    }
    const std::string below = m->name + ".";   // (a package's modules, once they were imported)
    for (const ModuleEntry* const x : module_entries())
        if ((x->imported || (x->im == nullptr && x->shown)) && x->name.starts_with(below) && x->name.find('.', below.size()) == std::string::npos)
            add(std::string_view(x->name).substr(below.size()));
    if (Object* const more = fields_of(w.p)[0].p; more != nullptr)
        for (auto [name, value] : dict<str, Word>::of_object(static_cast<VDictS*>(more)).items())
            add(name.view());
    return all;
}

// m.name where it exists (true too with an exception pending)
bool module_getattr(Word w, std::string_view name, Word* out)
{
    ModuleEntry* m = entry_of(w);
    if (const Word* x = module_extra(w, name)) {
        *out = *x;
        return true;
    }
    const ModuleEntry::Name* const n = module_name(m, name);
    // (a module below it that was imported is bound in it)
    if (n == nullptr)
        if (ModuleEntry* const x = module_named(m->name + "." + std::string(name)); x != nullptr && x->imported && x->shown) {
            *out = module_object(x);
            return true;
        }
    if (n != nullptr && !not_bound_yet(m, *n)) {
        switch (n->kind) {
        case 0: case 9: {
            const Word x = *m->im->globals[n->at];
            const std::uint32_t t = m->im->global_types[n->at];
            const TypeTag tag = m->im->types[t].tag;
            const bool object = tag != T_INT && tag != T_FLOAT && tag != T_BOOL && tag != T_NONE && tag != T_ENUM && tag != T_ANY && tag != T_OPT;
            if (tag == T_ANY ? x.u == UNBOUND : object && x.u == 0)
                break;   // (not set yet)
            *out = box_field(x, m->im, t);
            return true;
        }
        case 1: *out = wp(function_value(m->im->funcrefs[n->at])); return true;
        case 2: *out = box_type(m->im->classrefs[n->at].desc); return true;
        case 3:
            if (ModuleEntry* const x = module_named(as_str_text(m->im->consts[n->at])); x != nullptr && x->imported) {
                *out = module_object(x);
                return true;
            }
            break;
        case 4: *out = box_as(m->im->consts[n->at], m->im, n->line); return true;
        case 6: case 10: *out = given(m, name); return true;
        case 7:
            if (m->got[n->at].u == UNBOUND)
                if (const Word x = given(m, name); !raised()) {
                    note_given_class(x);
                    m->got[n->at] = x;
                }
            *out = m->got[n->at];
            return true;
        case 8:
            if (ModuleEntry* const x = module_named(m->about[n->at]); x != nullptr && x->shown) {
                *out = module_object(x);
                return true;
            }
            break;
        case 5:   // (hasattr() asks here too, and is told that there is none)
            snakehead::loading::note_refused("module '" + m->name + "' has no attribute '" + std::string(name) + "' that a loaded module can use" + why_unused(m, n) + " (Snakehead)");
            break;
        default: break;
        }
    }
    if (ModuleEntry* const x = module_named(m->name + "." + std::string(name)); x != nullptr && (x->imported || (x->im == nullptr && x->shown))) {   // a package's module
        *out = module_object(x);
        return true;
    }
    if (name == "__name__" || (name == "__file__" && !m->file.empty())) {
        *out = of_str(str(std::string_view(name == "__name__" ? m->name : m->file)));
        return true;
    }
    if (name == "_snk_names") {
        *out = of_str(str(std::string_view(names_of_module(w))));
        return true;
    }
    return false;
}

Callee callees[256];
#if SNAKEHEAD_VM_BORDER
// (each function's once, by its word, whatever the places that call it)
std::unordered_map<std::uint64_t, Any>& overs()
{
    static std::unordered_map<std::uint64_t, Any> all;
    return all;
}
#endif
void forget_callees() { std::fill(std::begin(callees), std::end(callees), Callee{}); }
Callee& callee_at(const Object* module, const char* name)
{
    return callees[(reinterpret_cast<std::uintptr_t>(module) / 32 ^ reinterpret_cast<std::uintptr_t>(name) / 4) % std::size(callees)];
}
[[gnu::noinline]] bool find_callee(Callee& c, Word m, std::string_view name)
{
    const ModuleEntry* const e = entry_of(m);
    const ModuleEntry::Name* const n = module_name(e, name);
    if (n == nullptr || e->running)
        return false;
    const Word f = n->kind == 1 ? wp(function_value(e->im->funcrefs[n->at])) : n->kind == 7 && e->got[n->at].u != UNBOUND ? e->got[n->at] : Word();
    if (any_kind(f) != A_OBJ || f.p == nullptr)
        return false;
    c = Callee{};
    c.f = f;
    c.module = m.p;
    c.name = name.data();
    return true;
}
// What m.name(...) calls (spec: "name", or "name/k1,k2" with keywords), m a module; null where module_getattr has to look
Callee* module_callee(Word m, std::string_view spec)
{
    Callee& c = callee_at(m.p, spec.data());
    if (c.module == m.p && c.name == spec.data()) [[likely]]
        return &c;
    if (!find_callee(c, m, spec.substr(0, spec.find('/'))))
        return nullptr;
    c.keywords = spec.find('/') != std::string_view::npos;
    return &c;
}
#if SNAKEHEAD_VM_BORDER
// ... in the program's code; null: as above
const Any* module_callee_over(const Object* m, const char* name, std::size_t size)
{
    Callee& c = callee_at(m, name);
    if ((c.module != m || c.name != name) && !find_callee(c, wp(const_cast<Object*>(m)), std::string_view(name, size))) [[unlikely]]
        return nullptr;
    if (c.over.is_none()) [[unlikely]] {
        const auto [at, is_new] = overs().try_emplace(c.f.u);
        if (is_new)
            at->second = over(c.f);
        c.over = at->second;
    }
    return &c.over;
}
#endif

void no_module_attribute(Word w, std::string_view name)
{
    const ModuleEntry* m = entry_of(w);
    const ModuleEntry::Name* n = module_name(m, name);
    if (m->name == "pytest")   // (stdlib/snakehead_test/pytest.py, which has what it has of the real one)
        return throw_refused<AttributeError>("pytest." + std::string(name) + " is not supported by Snakehead's pytest yet");
    snakehead::dyn::note_absent(to_any(w), name);
    throw_text<AttributeError>((m->running && n != nullptr ? "partially initialized module '" : "module '") + m->name + "' has no attribute '" + std::string(name) + "'"
                               + (n != nullptr && n->kind == 5 ? " that a loaded module can use" + why_unused(m, n) + " (Snakehead)" : m->running && n != nullptr ? " (most likely due to a circular import)" : ""));
}

// m.name = x
void module_setattr(Word w, std::string_view name, Word x)
{
    const ModuleEntry* m = entry_of(w);
    const ModuleEntry::Name* n = module_name(m, name);
    if (n != nullptr && n->kind == 0) {
        const std::string where = "'" + std::string(name) + "' of the module '" + m->name + "'";
        const Word made = dyn_convert(x, m->im, m->im->global_types[n->at], where.c_str(), Given::Keep);
        if (!raised())
            *m->im->globals[n->at] = made;
        return;
    }
    if (n != nullptr && n->kind == 10) {
        (void)given(m, "");   // (its top runs first)
        if (!raised()) {
            Word a[] = {handed(m->set), of_str(str(name)), x};
            (void)dyn_call_any(a, 3, no_names);
        }
        return;
    }
    if (n != nullptr && (n->kind == 6 || n->kind == 9))   // (a Final, or of a type that no hint in its module says)
        return throw_refused<AttributeError>("'" + std::string(name) + "' of the module '" + m->name + "' cannot be set by a loaded module: the program has it as a Final, or its type needs a hint (Snakehead)");
    if (n != nullptr)   // (its code has it by its place, not by its name)
        return throw_refused<AttributeError>("'" + std::string(name) + "' of the module '" + m->name + "' cannot be replaced (Snakehead)");
    if (fields_of(w.p)[0].p == nullptr) {
        dict<str, Word> d;
        d.object()->type = dict_variant<str, v_refs>();   // (its values Anys)
        shade_word(fields_of(w.p)[0] = wp(d.object()));
    }
    dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(w.p)[0].p)).set(str(name), x);
}

// dir(m)
std::vector<std::string> module_names(Word w)
{
    const ModuleEntry* m = entry_of(w);
    std::vector<std::string> names{"__name__"};
    if (!m->file.empty())
        names.emplace_back("__file__");
    for (const ModuleEntry::Name& n : m->names)
        if (n.kind != 5)
            names.emplace_back(n.name);
    if (Object* const more = fields_of(w.p)[0].p)
        for (const str& k : dict<str, Word>::of_object(static_cast<VDictS*>(more)).keys())
            names.push_back(k.text());
    std::sort(names.begin(), names.end());
    return names;
}

// -- importing ----------------------------------------------------------------------------------

// sys.path: a list[str], empty until the program adds to it
Word& search_path_slot()
{
    static Word* const slot = new Word{};
    return *slot;
}
Object* search_path()
{
    Word& slot = search_path_slot();
    if (slot.p == nullptr)
        slot = wp(new_list(K_R));
    return slot.p;
}

#if SNAKEHEAD_VM_OWN_ROOTS
void trace_derivables(Tracer& t) noexcept;   // (derived.inc)
// What this file holds outside the heap: the modules' objects and sys.path (the mini collector scans the C heap)
void trace_modules(Tracer& t) noexcept
{
    for (const ModuleEntry* m : module_entries()) {
        mark_raw(t, m->object);
#if SNAKEHEAD_VM_BORDER
        trace(t, m->get);
        trace(t, m->set);
#else
        mark_raw(t, m->get);
        mark_raw(t, m->set);
#endif
        for (const Word& w : m->got)
            mark_raw(t, w);
    }
#if SNAKEHEAD_VM_BORDER
    for (const auto& [f, a] : overs())
        trace(t, a);
#endif
    mark_raw(t, search_path_slot());
    trace_derivables(t);
}
#endif

// The first directory on sys.path, from number `at` on, that has one of the files, the first of them there: its descriptor, or -1 where there is none
int found_on_path(std::initializer_list<std::string> names, std::string* file, std::int64_t* at = nullptr)
{
    const list<str> dirs = list<str>::of_object(static_cast<ListObject<str>*>(search_path()));
    std::int64_t from = 0;
    for (std::int64_t& i = at != nullptr ? *at : from; i < dirs.size().value(); i++) {
        const std::string dir = dirs[Int(i)].text();
        if (dir.find('\0') != std::string::npos)
            continue;
        for (const std::string& name : names) {
            *file = dir + (dir.empty() || dir.back() == '/' || (SNAKEHEAD_VM_BACKSLASH && dir.back() == '\\') ? "" : "/") + name;
#if defined(_WIN32)
            wchar_t wide[4096];
            const int f = MultiByteToWideChar(CP_UTF8, 0, file->c_str(), -1, wide, 4096) == 0 ? -1 : snakehead::detail::open_file(wide);
#else
            const int f = snakehead::detail::open_file(file->c_str(), false);
#endif
            if (f >= 0)
                return f;
        }
    }
    return -1;
}

void not_loaded(const std::string& file, const std::string& why) { throw_refused<ImportError>("cannot load " + file + ": " + why); }

// The file of a compiled module, by the system's own name for a library (compiler/ocaml/src/driver/loadable.ml, file_name)
std::string library_name(const std::string& name)
{
#if defined(_WIN32)
    return name + ".dll";
#elif defined(__APPLE__)
    return "lib" + name + ".dylib";
#else
    return "lib" + name + ".so";
#endif
}

#if SNAKEHEAD_VM_BORDER
// The modules of the compiled file libNAME.so (docs/design/loading.md, 4), which its code hands over as the program's own are: provide_module
bool open_compiled(const std::string& name, const std::string& file)
{
    const std::size_t before = module_entries().size();
    std::string why;
    {
        const Left left;
        why = border::open_native(file);
    }
    if (why.empty() && !raised() && module_named(name) == nullptr)
        why = "it has no module " + name;
    if (!why.empty())
        not_loaded(file, why);
    for (std::size_t i = before; i < module_entries().size(); i++)
        module_entries()[i]->file = file;
    return !raised();
}

// SNAKEHEAD_LOAD_LOG=1: which file a module comes from where a compiled one was there, and why that was not used, on stderr
void log_load(const std::string& text)
{
    static const bool asked = [] {
        const char* const v = std::getenv("SNAKEHEAD_LOAD_LOG");
        return v != nullptr && *v != 0 && std::string_view(v) != "0";
    }();
    if (asked)
        snakehead::write_line(snakehead::Stream::err, "snakehead: " + text);
}

// The digest of the sources that the image in the file was made of ("": no such file, or it does not say)
std::string source_of(const std::string& file)
{
    const int f = snakehead::detail::open_file(file.c_str(), false);
    if (f < 0)
        return "";
    const std::string bytes = snakehead::detail::read_rest(f);
    snakehead::detail::close_file(f);
    const std::string_view before = "snakehead-source ";   // (vmgen.ml, exports_table: at the image's end)
    const std::size_t at = bytes.rfind(before), from = at + before.size();
    return at == std::string::npos ? "" : bytes.substr(from, bytes.find('\n', from) - from);
}

// The file of the module's code on sys.path, where compiled ones are loaded too (docs/design/libraries.md, 5.3 and 5.4). In a directory that has both
// the compiled one goes first, unless it does not go with this program: then the image beside it, or further on. An image is given back open (>= 0);
// a compiled one was loaded then (*done), or an exception is pending. passed: each that was not used, and why
int find_either(const std::string& name, std::string* file, std::string* passed, bool* done)
{
    const std::string library = library_name(name), image = name + ".shbc";
    for (std::int64_t at = 0;; at++) {
        const int f = found_on_path({library, image}, file, &at);
        if (f < 0 || file->ends_with(image)) {
            if (f >= 0 && !passed->empty())
                log_load("the module " + name + " is " + *file);
            return f;
        }
        snakehead::detail::close_file(f);
        const std::string beside = file->substr(0, file->size() - library.size()) + image;
        const border::Native it = border::look_at_native(*file, name);
        const std::string other = it.source.empty() ? "" : source_of(beside);
        if (!other.empty() && other != it.source)
            return not_loaded(*file, "it and " + beside + " were made of different sources, so that it matters which of them is used: build both again, or remove one"), *done = true, -1;
        if (it.why.empty())
            return log_load("the module " + name + " is " + *file), *done = true, (void)open_compiled(name, *file), -1;
        if (it.broken)
            return not_loaded(*file, it.why), *done = true, -1;
        log_load(*file + " is not used: " + it.why);
        *passed += (passed->empty() ? "" : "; ") + *file + ": " + it.why;
        if (const int g = snakehead::detail::open_file(beside.c_str(), false); g >= 0) {
            *file = beside;
            log_load("the module " + name + " is " + *file);
            return g;
        }
    }
}
#endif

// The modules of the image NAME.shbc on sys.path among the entries, or of the compiled libNAME.so where the program loads those; false: an
// exception is pending
bool find_image(const std::string& name)
{
    std::string file;
#if SNAKEHEAD_VM_BORDER
    std::string passed;
    bool done = false;
    const int f = border::look_at_native != nullptr ? find_either(name, &file, &passed, &done) : found_on_path({name + ".shbc"}, &file);
    if (done)
        return !raised();
    if (f < 0 && !passed.empty())
        return throw_refused<ImportError>("cannot load " + passed + " (there is no " + name + ".shbc either, which would be used instead)"), false;
#else
    const int f = found_on_path({name + ".shbc"}, &file);
#endif
    if (f < 0) {
        if (const int compiled = found_on_path({library_name(name)}, &file); compiled >= 0) {
            snakehead::detail::close_file(compiled);
            throw_text<ModuleNotFoundError>("No module named '" + name + "' (" + file + " is there, but this program loads no modules compiled to C++: native = false in [load] of its snakehead.toml, or a build that has none, as a release's own VM: native = true there builds one that has; bytecode is made with `snakehead build --lib --vm`)");
        } else if (const int source = found_on_path({name + ".py"}, &file); source >= 0) {
            snakehead::detail::close_file(source);
            throw_text<ModuleNotFoundError>("No module named '" + name + "' (" + file + " is there, but a program loads bytecode: make it with `snakehead build --lib --vm "
                                            + file + "`)");
        } else if (!SNAKEHEAD_BIGINT && lists("decimal ipaddress statistics", name)) {   // (Given_std.too_large)
            throw_refused<ModuleNotFoundError>("No module named '" + name + "' (it needs ints of any size, and this program's have a fixed one: --int)");
        } else if (lists("bz2 lzma zlib gzip sqlite3 compression", name)) {   // (Semantic.Given_std.with_library)
            throw_refused<ModuleNotFoundError>("No module named '" + name + "' (it needs a C library: a program that imports it itself gives it to the modules that it loads)");
        } else {
            throw_text<ModuleNotFoundError>("No module named '" + name + "'");
        }
        return false;
    }
    const std::string bytes = snakehead::detail::read_rest(f);
    snakehead::detail::close_file(f);
    // (what an image defines goes by its module's name; the program's first module is __main__ to Python, but not there)
    if (std::any_of(linker.funcs.begin(), linker.funcs.end(), [&](const auto& k) { return std::string_view(k.first).starts_with(name + "."); })) {
        not_loaded(file, "the program's first file has the same name, " + name + ".py: rename one");
        return false;
    }
    // (kept, where it is loaded: its code and its names are read there)
    auto* const words = new std::uint32_t[bytes.size() / 4 + 1];
    std::memcpy(words, bytes.data(), bytes.size());
    const auto* const at = reinterpret_cast<const std::uint8_t*>(words);
    std::string why = verify_image(at, bytes.size(), name, known);
    Image* im = nullptr;
    if (why.empty())
        if (const char* err = load(at, bytes.size(), &im))
            why = err;
    if (!why.empty()) {
        delete[] words;
        not_loaded(file, why);
        return false;
    }
    note_modules(im, file);
    return true;
}

// -- the standard library's modules that the program does not import itself ------------------------

// (a package with all that is below it)
bool refused_by_program(const std::string& name)
{
    for (std::size_t end = name.find('.');; end = name.find('.', end + 1)) {
        if (lists(standard.refused, std::string_view(name).substr(0, end)))
            return true;
        if (end == std::string::npos)
            return false;
    }
}

// Whether `name` is one of them, among the entries now. The image is loaded for the first of them: its top gives all of them
// (importlib._provide), but not those that the program gives. Unchecked, as it is a part of the program.
bool load_standard(const std::string& name)
{
    if (standard.loaded || !lists(standard.names, name))
        return standard.loaded;
    standard.loaded = true;
    Image* im = nullptr;
    if (const char* const wrong = load(standard.bytes, standard.size, &im)) {
        not_loaded("the standard library", wrong);
        return false;
    }
    (void)call_function(im->entry, nullptr, 0);
    return !raised();
}

// The module `name` with its packages, imported (first: the first of them given back)
Word import_module(const std::string& name, bool first)
{
    ModuleEntry* m = nullptr;
    ModuleEntry* top = nullptr;
    for (std::size_t end = 0; end != std::string::npos;) {
        end = name.find('.', end == 0 ? 0 : end + 1);
        const std::string part = name.substr(0, end);
        ModuleEntry* next = module_named(part);
        if (refused_by_program(part))
            return throw_refused<ImportError>("the program does not let the modules that it loads import '" + part + "' (refuse in [load] of its snakehead.toml)"), Word();
        if (next == nullptr && load_standard(part))
            next = module_named(part);
        if (raised())
            return Word();
        if (next == nullptr && m == nullptr) {
            if (part.empty() || part.find_first_of("/\\") != std::string::npos || part.find('\0') != std::string::npos)
                return throw_text<ModuleNotFoundError>("No module named '" + part + "'"), Word();
            if (!find_image(part))
                return Word();
            next = module_named(part);
        }
        if (next == nullptr) {
            const bool package = std::any_of(module_entries().begin(), module_entries().end(), [&](const ModuleEntry* e) { return e->name.starts_with(m->name + "."); });
            return throw_text<ModuleNotFoundError>("No module named '" + part + "'" + (package ? "" : "; '" + m->name + "' is not a package")), Word();
        }
        if (!next->shown)
            return throw_refused<ImportError>("the program has the module '" + part + "' but does not export it: name it in modules in [exports] of snakehead.toml"), Word();
#if SNAKEHEAD_VM_THREADS
        // (another thread that runs its top is waited for)
        bool runs = (!next->imported || next->running) && import_begins("import " + part);
        if (runs && next->imported) {   // (it has run meanwhile)
            import_ends("import " + part, false);
            runs = false;
        }
        if (runs) {
#else
        if (!next->imported) {
#endif
            next->imported = next->running = true;
            forget_callees();
            if (next->init != nullptr)
                (void)call_function(next->init, nullptr, 0);
            // (an Enum of its typed code is a class of another module here, which may not have run: enum_twins.ml)
            for (const ModuleEntry::Name& n : next->names)
                if (const VClass* const c = n.kind == 2 && !raised() ? next->im->classrefs[n.at].vc : nullptr; c != nullptr)
                    if (const std::string& link = c->link; link.rfind('.') != std::string::npos)
                        if (const Func* const f = find_named(linker.funcs, link.substr(0, link.rfind('.')) + ".$init"); f != nullptr && f != next->init)
                            (void)call_function(f, nullptr, 0);
            if (next->im == nullptr)
                (void)given(next, "");   // (its top runs now, where the program has not imported it yet)
            next->running = false;
#if SNAKEHEAD_VM_THREADS
            import_ends("import " + part, false);   // (what has run is said by `imported`)
#endif
            if (raised()) {
                next->imported = false;   // (CPython forgets it too: the next import runs it again)
                return Word();
            }
        }
        m = next;
        top = top == nullptr ? m : top;
    }
    return module_object(first ? top : m);
}

// from module import name
Word import_from(const std::string& module, const std::string& name)
{
    const Word m = import_module(module, false);
    if (raised())
        return Word();
    Word out{};
    if (module_getattr(m, name, &out))
        return out;
    if (module_named(module + "." + name) != nullptr)
        return import_module(module + "." + name, false);
    const ModuleEntry* e = entry_of(m);
    const ModuleEntry::Name* n = module_name(e, name);
    if (e->running)
        return throw_text<ImportError>("cannot import name '" + name + "' from partially initialized module '" + module + "' (most likely due to a circular import) ("
                                       + (e->file.empty() ? "unknown location" : e->file) + ")"), Word();
    if (module == "pytest")
        return throw_refused<ImportError>("pytest." + std::string(name) + " is not supported by Snakehead's pytest yet"), Word();
    return throw_text<ImportError>("cannot import name '" + name + "' from '" + module + "' (" + (e->file.empty() ? "unknown location" : e->file) + ")"
                                   + (n != nullptr && n->kind == 5 ? ": a loaded module cannot use it" + why_unused(e, n) + " (Snakehead)" : "")), Word();
}

// Whether `from module import *` gives the name: one of its __all__, or any that is public
bool star_has(const std::string& module, const std::string& name)
{
    const Word m = import_module(module, false);
    if (raised())
        return false;
    Word all{}, out{};
    if (module_getattr(m, "__all__", &all) && !raised()) {
        const Word names = dyn_aslist(all);
        for (std::int64_t i = 0; !raised() && i < list_size(names.p); i++)
            if (const Word n = any_of_element(names.p, i); any_kind(n) == A_OBJ && n.p != nullptr && n.p->type == &StrObject::gc_type && as_str(n).view() == name)
                return true;   // (CPython's error where it has none: import_from's)
        return false;
    }
    return !raised() && name[0] != '_' && module_getattr(m, name, &out) && !raised();
}
// from module import *: `taken`, the names that it would bind over what the module reads by them already
void import_star(const std::string& module, const std::string& taken)
{
    (void)import_module(module, false);
    for (std::size_t i = 0; !raised() && i < taken.size();) {
        const std::size_t end = std::min(taken.find(' ', i), taken.size());
        if (const std::string name = taken.substr(i, end - i); star_has(module, name))
            return throw_refused<ImportError>("from " + module + " import *: it gives '" + name + "' another value, a built-in or a name that this module has bound before: name what this module uses (Snakehead)");
        i = end + 1;
    }
}

// -- what dynamic code gives ----------------------------------------------------------------------

// A module, `names` what a loaded module may ask of it: "KIND LINE NAME ABOUT;" each (Driver.Exports, Semantic.Given_std)
void provide_module(const str& name, const str& names, const Handed& get, const Handed& set)
{
    if (module_named(name.view()) != nullptr)   // (a standard one that the program has too: its own)
        return;
    auto* const m = new ModuleEntry;
    m->name = name.text();
    m->shown = any_kind(handed(get)) != A_NONE;
    m->get = get;
    m->set = set;
    const std::string_view given = names.view();
    m->text.assign(given.begin(), given.end());
    const std::string_view text(m->text.data(), m->text.size());
    for (std::size_t i = 0; i < text.size();) {
        const std::size_t line = i + 2, at = text.find(' ', line) + 1, end = text.find(' ', at), last = text.find(';', end);
        ModuleEntry::Name n;
        n.name = text.substr(at, end - at);
        n.line = 0;
        for (std::size_t k = line; k + 1 < at; k++)
            n.line = n.line * 10 + static_cast<std::uint32_t>(text[k] - '0');
        n.at = 0;
        switch (text[i]) {
        case 'v': n.kind = 6; break;
        case 's': n.kind = 10; break;
        case 'f': {
            n.kind = 7;
            n.at = static_cast<std::uint32_t>(m->got.size());
            Word none;
            none.u = UNBOUND;
            m->got.push_back(none);
            break;
        }
        default:
            n.kind = text[i] == 'm' ? 8 : 5;
            n.at = static_cast<std::uint32_t>(m->about.size());
            m->about.emplace_back(text.substr(end + 1, last - end - 1));
            break;
        }
        m->names.push_back(n);
        i = last + 1;
    }
    module_entries().push_back(m);
}
