// SPDX-License-Identifier: MIT
// The border between the VM and the program compiled to C++ that holds it (docs/design/vm-in-programs.md, 3):
// a value of the VM's as the runtime's Any (over), and back. Included by vm.cpp, after dynamic.inc, in a VM
// built with SNAKEHEAD_VM_BORDER; no other has any of it.
//
// A list of Anys that goes over becomes the runtime's own list, where it is: its elements are converted once, and
// the VM hands every operation on such an object, as on any other of the program's, to the runtime (defer).
// So one object is one object on both sides. What a container of the runtime's holds has always the runtime's form.

using snakehead::Any;

// The collector's types of the objects that came from the program: what the VM has no operation of its own for
std::vector<const snakehead::gc::Type*> foreign_types;
const snakehead::gc::Type *last_foreign = nullptr, *last_own = nullptr;   // the last one asked about of each

// A class of the program's, as a value: none of a loaded image's, and no built-in
bool foreign_class(const Descriptor* d)
{
    return d->type != nullptr && (d->module == nullptr || std::string_view(d->module) != "builtins")
           && std::none_of(linker.classes.begin(), linker.classes.end(), [&](const auto& k) { return k.second->descp == d; });
}
bool foreign(Word w)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr)
        return false;
    const auto* const t = w.p->type;
    if (t == last_own)
        return false;
    if (t == last_foreign)
        return true;
    if (is_typebox(w))
        return foreign_class(reinterpret_cast<const Descriptor*>(fields_of(w.p)[0].p));
    const bool is = std::find(foreign_types.begin(), foreign_types.end(), t) != foreign_types.end();
    (is ? last_foreign : last_own) = t;
    return is;
}

// -- the VM's functions and objects, as the program sees them ---------------------------------

// A function value of the VM's: one FuncObj a crossing, told by the function it holds (`is`: closure)
struct VmFunction final : snakehead::dyn::FuncObj {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* fn = nullptr;
    snakehead::dyn::FuncInfo own{"", nullptr, 0};
    void trace_fields(Tracer& t) const { t.edge(fn); }
};
const GcType VmFunction::gc_type = snakehead::heap_type<VmFunction>();
const Descriptor VmFunction::descriptor{"function", nullptr, &VmFunction::gc_type, "builtins", 0, Kind::Function,
                                        snakehead::DescFlags::dyn_function, snakehead::object_offset_of<VmFunction>};

// A function's parameters as the runtime binds them, made once and kept as the function is (skip: a method's self).
// (The image's names have no NUL after them.)
const std::vector<snakehead::dyn::Param>& params_of(const Func* f, std::uint32_t skip)
{
    static std::vector<std::pair<std::pair<const Func*, std::uint32_t>, std::vector<snakehead::dyn::Param>*>> made;
    for (const auto& [k, v] : made)
        if (k.first == f && k.second == skip)
            return *v;
    auto* v = new std::vector<snakehead::dyn::Param>;
    for (std::size_t i = skip; i < f->params.size(); i++)
        v->push_back({(new std::string(f->params[i].name))->c_str(), f->params[i].kind, f->params[i].dflt != 0});
    made.push_back({{f, skip}, v});
    return *v;
}

Any over(Word w);
Word back(const Any& a);

// Arguments bound to f's parameters (an omitted one missing) as the ones of a call: by position as long as none is
// omitted, then by keyword. first: what stands before them (the callee, a method's object)
struct Passed {
    list<Word> all;
    Names names;
    Passed(Word first, const std::vector<snakehead::dyn::Param>& params, const Any* args)
    {
        all.append(first);
        bool by_name = false;
        for (std::size_t i = 0; i < params.size(); i++) {
            if (params[i].kind >= 3) {
                const Word rest = back(args[i]);
                if (params[i].kind == 3)
                    for (std::int64_t k = 0; k < tuple_size(rest.p); k++)
                        all.append(fields_of(rest.p)[k]);
                continue;
            }
            if (snakehead::dyn::missing(args[i])) {
                by_name = true;
                continue;
            }
            all.append(back(args[i]));
            if (by_name || params[i].kind == 2) {
                names.push_back(params[i].name);
                by_name = true;
            }
        }
    }
    Word* begin() { return items_of(all.object()); }
    std::uint32_t size() const { return static_cast<std::uint32_t>(all.size().value()); }
};

// The registers above the top frame are dead once the program has called the VM and has its answer
void leave_registers()
{
    if (nframes != 0)
        return;
    for (Word* x = regs; x < regs_used; x++)
        x->u = 0;
    regs_used = regs;
}

Any call_over(Word fn, const std::vector<snakehead::dyn::Param>& params, const Any* args)
{
    own_register_file();
    Passed p(fn, params, args);
    const Word r = raised() ? Word() : dyn_call_any(p.begin(), p.size(), p.names);
    const Any out = raised() ? Any() : over(r);
    leave_registers();
    return out;
}

Any function_over(Word w)
{
    auto* const o = static_cast<FnObj*>(w.p);
    const auto& params = params_of(o->fn, o->self_ != nullptr ? 1 : 0);
    VmFunction* const f = make<VmFunction>();
    f->own = snakehead::dyn::FuncInfo(o->fn->qualname.data(), params.data(), static_cast<std::uint16_t>(params.size()));
    f->info = &f->own;
    f->fn = snakehead::stored(f, w.p);
    f->closure = [](const snakehead::dyn::FuncObj* self) -> const Object* { return static_cast<const VmFunction*>(self)->fn; };
    f->invoke = [](snakehead::dyn::FuncObj* self, const Any* a) -> Any {
        auto* const own = static_cast<FnObj*>(static_cast<VmFunction*>(self)->fn);
        return call_over(wp(own), params_of(own->fn, own->self_ != nullptr ? 1 : 0), a);
    };
    return Any::of_object(&VmFunction::descriptor, f);
}

// The classes of the VM's objects, by name: a ClassTable each, with all that its bases have, so that a member's place
// in the table is its place for the object's own class. The table's functions take the object alone: there is one
// for each place.
constexpr std::size_t max_members = 128;
struct ClassOver {
    const VClass* c = nullptr;
    std::vector<snakehead::dyn::Field> fields, attrs;
    std::vector<snakehead::dyn::Method> methods;
    std::vector<const Func*> code;   // the methods'
    snakehead::dyn::ClassTable table{};
};
std::vector<ClassOver*> classes_over;
ClassOver* class_over(const VClass* c)
{
    for (ClassOver* k : classes_over)
        if (k->c == c)
            return k;
    return nullptr;
}
ClassOver* class_over(const Object* self) { return class_over(class_of(self)); }

Any get_over(Object* self, const char* name)
{
    own_register_file();
    const Word r = dyn_getattr(wp(self), name);
    const Any out = raised() ? Any() : over(r);
    leave_registers();
    return out;
}
void set_over(Object* self, const char* name, const Any& v)
{
    own_register_file();
    dyn_setattr(wp(self), name, back(v));
    leave_registers();
}
template <std::size_t I>
struct Member {
    static Any field(Object* self) { return get_over(self, class_over(self)->fields[I].name); }
    static void set_field(Object* self, const Any& v) { set_over(self, class_over(self)->fields[I].name, v); }
    static bool has(Object* self)
    {
        const VClass* const c = class_of(self);
        Word w;
        return read_field(self, static_cast<std::uint32_t>(field_of(c, class_over(c)->fields[I].name)), &w);
    }
    static Any attr(Object* self) { return get_over(self, class_over(self)->attrs[I].name); }
    static void set_attr(Object* self, const Any& v) { set_over(self, class_over(self)->attrs[I].name, v); }
    static Any call(Object* self, const Any* args)
    {
        const ClassOver* const k = class_over(self);
        own_register_file();
        Passed p(wp(self), params_of(k->code[I], 1), args);
        const Word r = raised() ? Word() : dyn_call(k->code[I], p.begin(), p.size(), 1, p.names);
        const Any out = raised() ? Any() : over(r);
        leave_registers();
        return out;
    }
};
struct Places {
    snakehead::dyn::Field field, attr;
    Any (*call)(Object*, const Any*);
};
template <std::size_t... I>
constexpr auto places_of(std::index_sequence<I...>)
{
    return std::array<Places, sizeof...(I)>{Places{{"", &Member<I>::field, &Member<I>::set_field, false, nullptr, &Member<I>::has},
                                                   {"", &Member<I>::attr, &snakehead::dyn::property_set, false, nullptr, nullptr, &Member<I>::set_attr}, &Member<I>::call}...};
}
constexpr auto places = places_of(std::make_index_sequence<max_members>());

void file_class(const VClass* c)
{
    if (class_over(c) != nullptr)
        return;
    auto* const k = new ClassOver;   // (as long as the class, which is never freed)
    k->c = c;
    for (const std::string_view f : c->fields)
        if (!f.starts_with('<') && k->fields.size() < max_members) {
            k->fields.push_back(places[k->fields.size()].field);
            k->fields.back().name = f.data();
        }
    for (const VClass* b = c; b != nullptr; b = b->base_vc)
        for (const auto& [name, f] : b->methods) {
            const auto same = [&](const auto& m) { return name == m.name; };
            if (name.starts_with('$') || std::any_of(k->methods.begin(), k->methods.end(), same) || std::any_of(k->attrs.begin(), k->attrs.end(), same))
                continue;
            if (is_property(c, name)) {
                if (k->attrs.size() < max_members) {
                    k->attrs.push_back(places[k->attrs.size()].attr);
                    k->attrs.back().name = name.data();
                }
            } else if (k->methods.size() < max_members) {
                const auto& params = params_of(f, 1);
                k->methods.push_back({name.data(), params.data(), static_cast<std::uint16_t>(params.size()), places[k->methods.size()].call});
                k->code.push_back(f);
            }
        }
    k->table.type = c->descp;
    k->table.fields = k->fields.data();
    k->table.nfields = static_cast<std::uint16_t>(k->fields.size());
    k->table.methods = k->methods.data();
    k->table.nmethods = static_cast<std::uint16_t>(k->methods.size());
    k->table.attrs = k->attrs.data();
    k->table.nattrs = static_cast<std::uint16_t>(k->attrs.size());
    k->table.extras = nullptr;
    classes_over.push_back(k);
    (void)snakehead::dyn::register_class(&k->table);
}

// -- values ----------------------------------------------------------------------------------

// The tuples of one crossing that went over already: one that a list in it holds is one tuple there too
struct Crossing {
    std::vector<std::pair<const Object*, Object*>> tuples;
};
Any over(Word w, Crossing& c);

static_assert(sizeof(ListObject<Word>) == sizeof(ListObject<Any>));
// A list of the VM's becomes the runtime's list[Any]. (Its type first: it may hold itself.)
Any list_over(Object* o, Crossing& c)
{
    decltype(ListObject<Word>::items) words;
    words.swap(static_cast<ListObject<Word>*>(o)->items);
    o->type = &ListObject<Any>::gc_type;
    const auto l = list<Any>::of_object(static_cast<ListObject<Any>*>(o));
    for (const auto& x : words)
        l.append(over(x, c));
    return snakehead::box(l);
}

Any over(Word w, Crossing& c)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr || foreign(w) || is_typebox(w))
        return to_any(w);
    Object* const o = w.p;
    if (o->type == &ListObject<Word>::gc_type)
        return list_over(o, c);
    if (o->type == &fn_class_gctype())
        return function_over(w);
    if (is_tuple_object(o)) {
        for (const auto& [from, to] : c.tuples)
            if (from == o)
                return Any::of_object(&snakehead::tuple_type, to);
        list<Any> t;
        c.tuples.push_back({o, t.object()});
        for (std::int64_t i = 0; i < tuple_size(o); i++)
            t.append(over(fields_of(o)[i], c));
        return Any::of_object(&snakehead::tuple_type, t.object());
    }
    if (const VClass* const k = script_class(w)) {
        file_class(k);
        return to_any(w);
    }
    if (is_own_object(o) || is_gen(w) || is_dyniter(w))
        return throw_text<TypeError>(std::string("a ") + any_type_name(w) + " of a loaded module does not go to the program yet"), Any();
    return to_any(w);   // (a str, bytes, an exception)
}
Any over(Word w)
{
    Crossing c;
    return over(w, c);
}

Word back(const Any& a)
{
    if (a.type() == &VmFunction::descriptor)
        return wp(static_cast<VmFunction*>(a.object())->fn);
    if (a.kind() == Kind::None || a.object() == nullptr)
        return from_any(a);
    if (a.type() == &snakehead::tuple_type) {
        const auto items = list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
        const std::int64_t n = items.size().value();
        Object* const t = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::int64_t i = 0; i < n; i++)
            fields_of(t)[i] = back(items[Int(i)]);
        return wp(t);
    }
    const Word w = from_any(a);
    if (any_kind(w) != A_OBJ || w.p == nullptr || foreign(w))
        return w;
    const auto* const t = w.p->type;
    if (t == &StrObject::gc_type || t == &BytesObject::gc_type || t == &snakehead::ByteArrayObject::gc_type || t->trace == trace_vobj || is_typebox(w)
        || is_instance(w.p, &BaseException::descriptor))
        return w;
    foreign_types.push_back(t);
    last_own = nullptr;
    return w;
}

// An operation on an object of the program's: the runtime's
constexpr std::size_t max_operands = 16;
template <std::size_t... I>
Any eval_of(DOp op, std::string_view name, const Any* a, std::index_sequence<I...>) { return snakehead::dyn::eval(op, name, {a[I]...}); }
template <std::size_t N = 1>
Any eval_of(DOp op, std::string_view name, const Any* a, std::uint32_t n)
{
    if constexpr (N < max_operands)
        if (n != N)
            return eval_of<N + 1>(op, name, a, n);
    return eval_of(op, name, a, std::make_index_sequence<N>());
}
Word defer(DOp op, std::string_view name, const Word* x, std::uint32_t n)
{
    if (n > max_operands)
        return throw_text<TypeError>("a call of the program's code from a loaded module takes at most 15 arguments yet"), Word();
    Any a[max_operands];
    for (std::uint32_t i = 0; i < n; i++)
        a[i] = over(x[i]);
    if (raised())
        return Word();
    const Any r = eval_of(op, name, a, n);
    return raised() ? Word() : back(r);
}
Word defer(DOp op, std::string_view name, std::initializer_list<Word> x) { return defer(op, name, x.begin(), static_cast<std::uint32_t>(x.size())); }
bool any_foreign(const Word* x, std::uint32_t n) { return std::any_of(x, x + n, foreign); }
bool defer_truth(DOp op, std::initializer_list<Word> x)
{
    const Word r = defer(op, {}, x.begin(), static_cast<std::uint32_t>(x.size()));
    return !raised() && r.u == anyw::true_;
}
std::int64_t defer_len(Word v)
{
    const Word r = defer(DOp::Len, {}, {v});
    return raised() ? 0 : any_Int(r).value();
}
// int(), float() and format() as their instructions take them: a raw int or float
Word raw_result(DOp op, Word r)
{
    if (raised() || (op != DOp::Int && op != DOp::Float))
        return r;
    return op == DOp::Int ? wI(any_Int(r)) : wf(any_float(r));
}
bool hash_foreign(Word w, std::int64_t* out)
{
    const Word r = defer(DOp::Builtin, "hash", {w});
    *out = raised() ? 0 : any_Int(r).value();
    return true;
}
std::string text_foreign(Word w, bool as_str)
{
    const Word r = defer(as_str ? DOp::Str : DOp::Repr, {}, {w});
    return raised() ? std::string() : std::string(vm::as_str(r).view());
}
// A for over one: its iterator, stepped by the runtime
Word iter_foreign(Word v)
{
    const Word it = defer(DOp::Iter, {}, {v});
    return raised() || !foreign(it) ? it : new_dyniter(it, DI_NEXT, 0);
}
bool next_foreign(Word it, Word* out)
{
    if ((descriptor_of(it.p)->flags & snakehead::DescFlags::dyn_iterator) != 0) {
        Any x;
        const bool more = static_cast<snakehead::dyn::DynIterator*>(it.p)->next(x);
        if (more && !raised())
            *out = back(x);
        return more && !raised();
    }
    *out = defer(DOp::Next, {}, {it});
    if (raised() && is_instance(ctx().raised, &snakehead::StopIteration::descriptor)) {
        (void)take_raised();
        return false;
    }
    return !raised();
}
// What the VM reads as a list of its own: a new one, of its items now
Word list_of_foreign(Word v)
{
    list<Word> out;
    const Word xs = defer(DOp::AsList, {}, {v});
    if (!raised() && xs.p->type == &ListObject<Any>::gc_type)
        for (const Any& x : list<Any>::of_object(static_cast<ListObject<Any>*>(xs.p)))
            out.append(back(x));
    return wp(out.object());
}
// A built-in function's result, a typed bool where the VM's code takes one
Word builtin_foreign(std::string_view spec, const Word* x, std::uint32_t n)
{
    const Word r = defer(DOp::Builtin, spec, x, n);
    return raised() || (spec != "typeis" && spec != "isinstance_builtin") ? r : wi(r.u == anyw::true_ ? 1 : 0);
}
