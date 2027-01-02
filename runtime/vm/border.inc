// SPDX-License-Identifier: MIT
// The border between the VM and the program compiled to C++ that holds it (docs/design/vm-in-programs.md, 3):
// a value of the VM's as the runtime's Any (over), and back. Included by vm.cpp, after dynamic.inc, in a VM
// built with SNAKEHEAD_VM_BORDER; no other has any of it.
//
// A list of Anys that goes over becomes the runtime's own list, where it is: its elements are converted once, and
// the VM hands every operation on such an object, as on any other of the program's, to the runtime (defer).
// So one object is one object on both sides. What a container of the runtime's holds has always the runtime's form.

using snakehead::Any;

// Whether o is one of the VM's own kinds, or one of the runtime's that it has operations for: all that is not is the program's
bool own_kind(const Object* o)
{
    const auto* const t = o->type;
    if (is_instance(o, &BaseException::descriptor)) {   // (a class of the program's has fields of its own)
        const Descriptor* const d = descriptor_of(o);
        return t->trace == trace_vobj || d->module == nullptr || std::string_view(d->module) == "builtins";
    }
    return t == &StrObject::gc_type || t == &BytesObject::gc_type || t == &snakehead::ByteArrayObject::gc_type || t->trace == trace_vobj || t->trace == trace_words
           || t->trace == trace_dyniter || t->trace == trace_nothing || t == &gen_class_gctype() || t == &fn_class_gctype() || t == &intbox_class.gctype || is_typebox(o)
           || is_own_object(o) || is_list_object(o) || is_array(o);
}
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
    if (dview_kind(w.p) >= 0)   // (made before its dict went over: the runtime has the operations of one, over() makes it)
        return foreign(fields_of(w.p)[0]);
    const bool is = !own_kind(w.p);
    (is ? last_foreign : last_own) = t;
    return is;
}

// -- the VM's functions and objects, as the program sees them ---------------------------------

// A function value of the VM's, or another callable (xs.append): one FuncObj a crossing, told by the object it holds (`is`: closure)
struct VmFunction final : snakehead::dyn::FuncObj {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* fn = nullptr;
    snakehead::dyn::FuncInfo own{"", nullptr, 0};
    enum How : std::uint8_t { General, ByPosition, Direct } how = General;   // (how_called)
    void trace_fields(Tracer& t) const { t.edge(fn); }
};
const GcType VmFunction::gc_type = snakehead::heap_type<VmFunction>();
const Descriptor VmFunction::descriptor{"function", nullptr, &VmFunction::gc_type, "builtins", 0, Kind::Function,
                                        snakehead::DescFlags::dyn_function, snakehead::object_offset_of<VmFunction>};

// A generator or an iterator of the VM's. It has one of these, so that it is one object there too
struct VmIterator final : snakehead::dyn::DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor, generator;
    Object* of = nullptr;
    Object* returned = nullptr;   // (what it returned, a tuple: its StopIteration's args, once)
    bool next(Any& out) override;
    bool send(const Any& v, Any& out) override;
    Object* stop_args() override { return std::exchange(returned, nullptr); }
    void trace_fields(Tracer& t) const
    {
        t.edge(of);
        t.edge(returned);
    }
};
const GcType VmIterator::gc_type = snakehead::heap_type<VmIterator>();
const Descriptor VmIterator::descriptor{"iterator", nullptr, &VmIterator::gc_type, "builtins", 0, Kind::Class,
                                        snakehead::DescFlags::dyn_iterator, snakehead::object_offset_of<VmIterator>};
const Descriptor VmIterator::generator{"generator", nullptr, &VmIterator::gc_type, "builtins", 0, Kind::Class,
                                       snakehead::DescFlags::dyn_iterator, snakehead::object_offset_of<VmIterator>};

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
const Object* list_behind_typed(const Object* of);
// ... of any callable: what the VM's own call binds
const std::vector<snakehead::dyn::Param> any_params{{"args", 3, false}, {"kwargs", 4, false}};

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
                else
                    for (auto [k, v] : snakehead::dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(rest.p)).items()) {
                        all.append(back(v));
                        names.push_back(k.view());   // (the dict, in the call's arguments, keeps it)
                    }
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

// The program's code enters the VM: what C++ holds from here on is found by the collector (the C stack is scanned up to
// here), and the registers are dead once it leaves
// (counted: called by C++ of the runtime's that may hold values in no root, list(it) say, which leaves the count to the
// one it calls, as compiled code's own generators and methods count themselves. No collection runs under it then. A call of a
// function or a method is counted by its caller, where it has to be)
// Where the recursion is counted it is counted once for both sides: the VM has as many frames more as the context has
// levels left, and what it has pushed is taken from the context when it calls the program (Left). Where the stack guards
// the program's own code, the limit is of the VM's frames alone.
int frames_entered = 0;   // the frames there were when the program last called the VM
#if SNAKEHEAD_VM_LOADING
bool program_on_vm();   // loading.inc
#else
bool program_on_vm() { return false; }
#endif
// (a program on the VM has a frame below its first module's, which no limit counts)
int entry_frame() { return frames_entered == 0 && program_on_vm() ? 1 : 0; }
void limit_frames(int n)
{
    frame_limit = std::clamp(n, 1, static_cast<int>(SNAKEHEAD_VM_MOST_FRAMES));
    frame_last = &frames[frame_limit - 1];
}
#if !defined(SNAKEHEAD_COUNT_DEPTH)
int frames_allowed()
{
    return entry_frame() + static_cast<int>((std::min)(snakehead::depth_limit.load(std::memory_order_relaxed), std::uint32_t{SNAKEHEAD_VM_MOST_FRAMES}));
}
#endif
// sys.setrecursionlimit() of a loaded module: of both sides
void set_recursion_limit(Int n)
{
#if !defined(SNAKEHEAD_COUNT_DEPTH)
    if (n >= Int(1) && n <= Int(nframes - entry_frame()))   // (its own frames, which the stack does not tell: the error)
        return snakehead::sys::set_limit_at(n, static_cast<std::uint32_t>(nframes - entry_frame()));
    snakehead::sys::setrecursionlimit(n);
    if (!raised())
        limit_frames(frames_allowed());
#else
    snakehead::sys::set_limit_at(n, static_cast<std::uint32_t>(static_cast<std::int32_t>(ctx().limit) - ctx().depth_left + nframes - frames_entered - entry_frame()));
    if (!raised())
        limit_frames(frames_entered + entry_frame() + std::max(ctx().depth_left, std::int32_t{0}));
#endif
}
struct Entered {
    const snakehead::Unrooted unrooted;
    const VmLoop loop;
    const int entered = frames_entered, limit = frame_limit;
    explicit Entered(bool counted = true) : unrooted(counted)
    {
        own_register_file();
        loop.entered();
        frames_entered = nframes;
#if defined(SNAKEHEAD_COUNT_DEPTH)
        limit_frames(nframes + std::max(ctx().depth_left, std::int32_t{0}));
#else
        limit_frames(frames_allowed());
#endif
    }
    ~Entered()
    {
        leave_registers();
        frames_entered = entered;
        limit_frames(limit);
    }
};
// The VM enters the program's code: its frames are rooted, and a step it takes traces the VM's registers and C stack
struct Left {
    const std::uint32_t before = ctx().rooted_depth;
#if defined(SNAKEHEAD_COUNT_DEPTH)
    const int pushed = nframes - frames_entered - entry_frame();
#endif
    Left()
    {
        if (may_collect())
            ctx().rooted_depth = snakehead::gc::unrooted_frames();
#if defined(SNAKEHEAD_COUNT_DEPTH)
        ctx().depth_left -= pushed;
#endif
        ++ctx().level;
    }
    ~Left()
    {
        ctx().rooted_depth = before;
#if defined(SNAKEHEAD_COUNT_DEPTH)
        ctx().depth_left += pushed;
#endif
        --ctx().level;
    }
};

Any call_over(Word fn, const std::vector<snakehead::dyn::Param>& params, const Any* args, bool counted = false)
{
    const Entered entered(counted);
    Passed p(fn, params, args);
    const Word r = raised() ? Word() : dyn_call_any(p.begin(), p.size(), p.names);
    const Any out = raised() ? Any() : over(r);
    return out;
}

// ... of one that takes its few arguments by position, each of them given (direct: how_called says that its frame is all it needs)
constexpr std::uint32_t few_arguments = 8;
VmFunction::How how_called(const FnObj* o, const snakehead::dyn::FuncInfo& info)
{
    if (o == nullptr || !info.plain || info.nparams >= few_arguments)
        return VmFunction::General;
    const std::uint32_t skip = o->self_ != nullptr ? 1 : 0;
    // (a function that gives and takes Anys: its frame at once, as dyn_call would make it)
    return !o->loose && !may_decline(o->fn) && o->fn->nparams == info.nparams + skip && direct_flags(o->fn, o->fn->nparams, skip) == D_DIRECT ? VmFunction::Direct
                                                                                                                                              : VmFunction::ByPosition;
}
Any call_plain(FnObj* o, const Any* args, std::uint32_t n, bool direct)
{
    const Entered entered(false);
    Word x[few_arguments];   // (found by the scan of the C stack)
    x[0] = wp(o);
    for (std::uint32_t i = 0; i < n; i++) {
        x[i + 1] = back(args[i]);
        if (raised())
            return Any();
    }
    if (direct) {
        const std::uint32_t skip = o->self_ != nullptr ? 1 : 0;
        if (skip != 0)
            x[0] = wp(o->self_);
        const Word r = call_function(o->fn, x + 1 - skip, n + skip, o);
        return raised() ? Any() : over(r);
    }
    const Word r = dyn_call_any(x, n + 1, no_names);
    return raised() ? Any() : over(r);
}

Any function_over(Word w)
{
    auto* const o = w.p->type == &fn_class_gctype() ? static_cast<FnObj*>(w.p) : nullptr;
    const auto& params = o != nullptr ? params_of(o->fn, o->self_ != nullptr && !o->loose ? 1 : 0) : any_params;
    VmFunction* const f = make<VmFunction>();
    f->own = snakehead::dyn::FuncInfo(o != nullptr ? o->fn->qualname.data() : any_type_name(w), params.data(), static_cast<std::uint16_t>(params.size()));
    f->info = &f->own;
    f->how = how_called(o, f->own);
    f->fn = snakehead::stored(f, w.p);
    f->closure = [](const snakehead::dyn::FuncObj* self) -> const Object* { return static_cast<const VmFunction*>(self)->fn; };
    f->invoke = [](snakehead::dyn::FuncObj* self, const Any* a) -> Any {
        Object* const own = static_cast<VmFunction*>(self)->fn;
        const auto* const o = own->type == &fn_class_gctype() ? static_cast<FnObj*>(own) : nullptr;
        if (const auto how = static_cast<VmFunction*>(self)->how; how != VmFunction::General) {
            bool all = true;
            for (std::uint32_t i = 0; i < self->info->nparams; i++)
                all = all && !snakehead::dyn::missing(a[i]);
            if (all) [[likely]]
                return call_plain(static_cast<FnObj*>(own), a, self->info->nparams, how == VmFunction::Direct);
        }
        return call_over(wp(own), o != nullptr ? params_of(o->fn, o->self_ != nullptr && !o->loose ? 1 : 0) : any_params, a);
    };
    return Any::of_object(&VmFunction::descriptor, f);
}

bool VmIterator::next(Any& out)
{
    const Entered entered;
    Word w;
    w.u = 0;
    const bool more = is_gen(wp(of)) ? gen_next(static_cast<GenObj*>(of), &w) : dyn_step(static_cast<DynIter*>(of), &w);
    if (raised())
        return false;
    if (more)
        out = over(w);
    else if (is_gen(wp(of)) && any_kind(w) != A_NONE) {
        tuple_of<Any> args;
        args.append(over(w));
        returned = snakehead::stored(this, static_cast<Object*>(args.object()));
    }
    return more && !raised();
}
bool VmIterator::send(const Any& v, Any& out)
{
    if (!is_gen(wp(of)))
        return false;
    const Entered entered;
    const Word w = gen_send(static_cast<GenObj*>(of), back(v));
    out = raised() ? Any() : over(w);
    return true;
}
Any iterator_over(Word w)
{
    const bool gen = is_gen(w);
    Object*& theirs = gen ? static_cast<GenObj*>(w.p)->theirs : static_cast<DynIter*>(w.p)->theirs;
    if (theirs == nullptr) {
        VmIterator* const it = make<VmIterator>();
        it->of = snakehead::stored(it, w.p);
        theirs = snakehead::stored(w.p, static_cast<Object*>(it));
    }
    return Any::of_object(gen ? &VmIterator::generator : &VmIterator::descriptor, theirs);
}

// The classes of the VM's objects, by name: a ClassTable each, with all that its bases have, so that a member's place
// in the table is its place for the object's own class. The table's functions take the object alone: there is one
// for each place.
constexpr std::size_t max_members = 128;
struct ClassOver {
    const VClass* c = nullptr;
    std::vector<snakehead::dyn::Field> fields, attrs;
    std::vector<snakehead::dyn::Method> methods;
    std::vector<const Func*> code;   // the methods'; null: a special one's, by its name, as the VM's own operation does it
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
// (an object of a loaded module's class that derives from the program's is C++'s: derived.inc)
#if SNAKEHEAD_VM_LOADING
const VClass* derived_class(const Descriptor* d);
const Func* derived_function(Object* self, const char* name);
#else
const VClass* derived_class(const Descriptor*) { return nullptr; }
const Func* derived_function(Object*, const char*) { return nullptr; }
#endif
ClassOver* class_over(const Object* self)
{
    const VClass* const derived = derived_class(descriptor_of(self));
    return class_over(derived != nullptr ? derived : class_of(self));
}

Any get_over(Object* self, const char* name)
{
    const Entered entered;
    Word x = wp(self);
    const Word r = foreign(x) ? dyn_call(derived_function(self, name), &x, 1, 1) : dyn_getattr(x, name);
    const Any out = raised() ? Any() : over(r);
    return out;
}
void set_over(Object* self, const char* name, const Any& v)
{
    const Entered entered;
    if (Word x[2] = {wp(self), back(v)}; !foreign(x[0]))
        dyn_setattr(x[0], name, x[1]);
    else if (const Func* const f = derived_function(self, ("$set_" + std::string(name)).c_str()); f != nullptr)
        (void)dyn_call(f, x, 2, 1);
    else
        snakehead::dyn::no_setter(over(x[0]), name);
}
// A method that a class has without writing it (a dataclass's __eq__, a NamedTuple's __iter__)
struct Special {
    const char* name;
    DOp op;
    std::uint16_t params;
};
constexpr Special specials[] = {{"__repr__", DOp::Repr, 0}, {"__eq__", DOp::Eq, 1}, {"__lt__", DOp::Lt, 1}, {"__le__", DOp::Le, 1}, {"__gt__", DOp::Gt, 1},
                                {"__ge__", DOp::Ge, 1}, {"__hash__", DOp::Builtin, 0}, {"__iter__", DOp::Iter, 0}, {"__len__", DOp::Len, 0},
                                {"__getitem__", DOp::GetItem, 1}, {"__contains__", DOp::Contains, 1}};
const snakehead::dyn::Param other_param{"other", 1, false};
Any special_over(Object* self, std::string_view name, const Any* args)
{
    const Entered entered;
    for (const Special& s : specials)
        if (name == s.name) {
            Word x[2] = {wp(self), s.params != 0 ? back(args[0]) : wp(nullptr)};
            if (s.op == DOp::Contains)
                std::swap(x[0], x[1]);
            const Word r = dyn_exec(s.op, s.op == DOp::Builtin ? "hash" : "", x, 1 + s.params);
            if (raised())
                return Any();
            const bool truth = s.op == DOp::Contains || (s.op >= DOp::Eq && s.op <= DOp::Ge);
            return truth ? Any::of_bool(r.i != 0) : s.op == DOp::Len ? Any::of_int(iv(r)) : over(r);
        }
    return Any();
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
        if (k->code[I] == nullptr)
            return special_over(self, k->methods[I].name, args);
        const Entered entered(false);
        Passed p(wp(self), params_of(k->code[I], 1), args);
        const Word r = raised() ? Word() : dyn_call(k->code[I], p.begin(), p.size(), 1, p.names);
        const Any out = raised() ? Any() : over(r);
        return out;
    }
    static Any made(const Any* args)
    {
        return call_over(box_type(classes_over[I]->c->descp), any_params, args, true);
    }
};
struct Places {
    snakehead::dyn::Field field, attr;
    Any (*call)(Object*, const Any*);
    Any (*made)(const Any*);
};
template <std::size_t... I>
constexpr auto places_of(std::index_sequence<I...>)
{
    return std::array<Places, sizeof...(I)>{Places{{"", &Member<I>::field, &Member<I>::set_field, false, nullptr, &Member<I>::has},
                                                   {"", &Member<I>::attr, &snakehead::dyn::property_set, false, nullptr, nullptr, &Member<I>::set_attr}, &Member<I>::call, &Member<I>::made}...};
}
constexpr auto places = places_of(std::make_index_sequence<max_members>());

// A module that was loaded (loading.inc)
#if SNAKEHEAD_VM_LOADING
bool is_module_object(Word w) { return is_module(w); }
const Any* module_callee_over(const Object* m, const char* name, std::size_t size);
const Descriptor* module_type();
bool module_attribute(Word w, std::string_view name, Any& out)
{
    // (what every object has: the runtime's)
    const auto own_member = [](std::string_view n) { return n == "__repr__" || n == "__class__" || n == "__dict__" || n == "__doc__"; };
    const Entered entered;
    Word x;
    x.u = 0;
    if (!module_getattr(w, name, &x)) {
        if (own_member(name))
            return false;
        no_module_attribute(w, name);
        return true;
    }
    out = raised() ? Any() : over(x);
    return true;
}
#else
bool is_module_object(Word) { return false; }
const Any* module_callee_over(const Object*, const char*, std::size_t) { return nullptr; }   // (no module has the type below)
const Descriptor* module_type() { return nullptr; }
bool module_attribute(Word, std::string_view, Any&) { return false; }
#endif

// What an object of the VM's has beside its class's fields and methods: attributes given later, and the class's own
bool own_attribute(const Any& v, std::string_view name, Any& out)
{
    if (v.object() == nullptr)
        return false;
    if (is_module_object(wp(v.object())))
        return module_attribute(wp(v.object()), name, out);
    const VClass* const c = script_class(wp(v.object()));
    if (c == nullptr) {
        const VClass* const k = foreign(wp(v.object())) ? derived_class(descriptor_of(v.object())) : nullptr;
        const Word* const x = k == nullptr || seen_method(k, name) != nullptr ? nullptr : class_attr(k, name);
        if (x == nullptr || snakehead::dyn::border::has_extra(v, name))
            return false;
        out = over(of_class(wp(v.object()), *x));
        return true;
    }
    const Word* x = extra_attr(c, v.object(), name);
    if (x == nullptr) {
        x = seen_method(c, name) == nullptr ? class_attr(c, name) : nullptr;
        if (x == nullptr)
            return false;
        out = over(of_class(wp(v.object()), *x));
        return true;
    }
    out = over(*x);
    return true;
}
bool set_own_attribute(const Any& v, std::string_view name, const Any& x)
{
    if (v.object() == nullptr || (script_class(wp(v.object())) == nullptr && !is_module_object(wp(v.object()))))
        return false;
    const Entered entered;
    dyn_setattr(wp(v.object()), name, back(x));
    return true;
}

bool class_attribute(const Descriptor* d, std::string_view name, Any& out)
{
    if (d->type == nullptr || d->type->trace != trace_vobj)
        return false;
    const Entered entered;
    Word x;
    if (!type_getattr(box_type(d), name, &x))
        return false;
    out = raised() ? Any() : over(x);
    return true;
}
bool set_class_attribute(const Descriptor* d, std::string_view name, const Any& x)
{
    if (d->type == nullptr || d->type->trace != trace_vobj)
        return false;
    const Entered entered;
    if (const Word made = back(x); !raised())
        dyn_setattr(box_type(d), name, made);
    return true;
}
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
    const auto special = [&](const char* name) {
        if (k->methods.size() == max_members || std::any_of(k->methods.begin(), k->methods.end(), [&](const auto& m) { return std::string_view(m.name) == name; }))
            return;
        for (const Special& s : specials)
            if (std::string_view(name) == s.name) {
                k->methods.push_back({s.name, &other_param, s.params, places[k->methods.size()].call});
                k->code.push_back(nullptr);
            }
    };
    bool shown = c->dataclass_repr || c->namedtuple;
#if SNAKEHEAD_VM_LOADING
    shown = shown || is_module_class(c);
#endif
    if (shown)
        special("__repr__");
    if (c->dataclass_eq || c->namedtuple)
        special("__eq__");
    if (c->dataclass_hash || c->namedtuple)
        special("__hash__");
    if (c->dataclass_order || c->namedtuple)
        for (const char* name : {"__lt__", "__le__", "__gt__", "__ge__"})
            special(name);
    if (c->namedtuple)
        for (const char* name : {"__iter__", "__len__", "__getitem__", "__contains__"})
            special(name);
    k->table.type = c->descp;
    if (classes_over.size() < max_members) {   // (past that, a class is a type that cannot be called there)
        k->table.init_params = any_params.data();
        k->table.ninit = static_cast<std::uint16_t>(any_params.size());
        k->table.make = places[classes_over.size()].made;
        k->table.init_name = c->qualname.c_str();
    }
    k->table.fields = k->fields.data();
    k->table.nfields = static_cast<std::uint16_t>(k->fields.size());
    k->table.methods = k->methods.data();
    k->table.nmethods = static_cast<std::uint16_t>(k->methods.size());
    k->table.attrs = k->attrs.data();
    k->table.nattrs = static_cast<std::uint16_t>(k->attrs.size());
    k->table.extras = nullptr;
    k->table.asks = true;   // (own_attribute knows them)
    classes_over.push_back(k);
    (void)snakehead::dyn::register_class(&k->table);
    snakehead::dyn::border::hooks = {&own_attribute, &set_own_attribute, &list_behind_typed, &class_attribute, &set_class_attribute, &module_callee_over, module_type()};
}

// -- values ----------------------------------------------------------------------------------

// One crossing. A container has its new form at once, and what it holds follows (`rest`), so that no depth of nesting takes the
// C stack. (No collection runs meanwhile.) copies: the tuples and frozensets that went over already: one that is there twice is
// one object there too.
struct Crossing {
    std::unordered_map<const Object*, Object*> copies;
    struct Rest {
        void (*fill)(Object* to, Object* from, Crossing& c);
        Object *to, *from;
    };
    std::vector<Rest> rest;
};
Any over(Word w, Crossing& c);
bool is_vm_generator(const Object* o) { return o->type == &VmIterator::gc_type && static_cast<const VmIterator*>(o)->of->type == &gen_class_gctype(); }

// Whether w may go over with all that it holds, asked before anything of it changes its form: a list half converted would lose
// what cannot. Not while the VM works on a container of them (Holding), and not one that typed code of the module holds.
bool typed_codes_dict(const Object* o);
bool can_go(Word w)
{
    std::unordered_set<const Object*> seen;
    std::vector<Word> todo{w};
    const auto on = [&](Word x) {
        if (any_kind(x) == A_OBJ && x.p != nullptr)
            todo.push_back(x);
    };
    while (!todo.empty()) {
        const Word x = todo.back();
        todo.pop_back();
        Object* const o = x.p;
        if (any_kind(x) != A_OBJ || o == nullptr || foreign(x) || is_typebox(x) || typed_codes_dict(o))
            continue;
        if (is_field_list(x) && ref_part(o).loose) {   // (no typed code of the module's holds it: a list of Anys, which typed code of the program's may take)
            const Holding* h = Holding::innermost;
            while (h != nullptr && h->o != o && h->o != nullptr)
                h = h->outer;
            if (h == nullptr)
                loosen(o);
        }
        const bool l = o->type == &ListObject<Word>::gc_type, d = is_a_dict(o), s = is_dict_type_refs(o->type), set = is_set_object(o);
        if (dview_kind(o) >= 0) {
            on(fields_of(o)[0]);
            continue;
        }
        if (!l && !d && !s && !set && !is_tuple_object(o)) {
            if (is_own_object(o) && !is_field_list(x) && script_class(x) == nullptr && !is_module_object(x))
                return throw_refused<TypeError>(std::string("a ") + any_type_name(x) + " of a loaded module does not go to the program yet"), false;
            continue;
        }
        if (!seen.insert(o).second)
            continue;
        for (const Holding* h = is_tuple_object(o) ? nullptr : Holding::innermost; h != nullptr; h = h->outer)
            if (h->o == o || h->o == nullptr)
                return throw_refused<TypeError>(std::string("a ") + any_type_name(x) + " cannot go from a loaded module to the program while "
                                                + (h->o == o ? "an operation on it is under way" : "a key of a dict or a set is hashed or compared")), false;
        if (l)
            for (const Word& e : static_cast<ListObject<Word>*>(o)->items)
                on(e);
        else if (d)
            for (const auto& e : static_cast<VDictA*>(o)->table.entries) {
                if (e.live) {
                    on(e.key.w);
                    on(e.value);
                }
            }
        else if (s)
            for (const auto& e : static_cast<VDictS*>(o)->table.entries) {
                if (e.live)
                    on(e.value);
            }
        else if (set)
            for (std::uint64_t i = 0; i <= sf(o)[SF_MASK].u; i++) {
                if (const Word k = st(o)[2 * i]; k.u != SLOT_EMPTY && k.u != SLOT_DUMMY)
                    on(k);
            }
        else
            for (std::int64_t i = 0; i < tuple_size(o); i++)
                on(fields_of(o)[i]);
    }
    return true;
}

// A list that typed code of the VM's holds (FieldListW, a list by reference) is one of the runtime's for the program, the same list: what is
// done with that one goes through this table, whose `of` is the VM's object
bool typed_fits(const Any&) { return true; }   // (any item goes on, and the VM looks at it: item_for)
// (one that is a list of Anys by now, loosen: as any other that the program is given)
bool loosened(const Object* of) { return !is_typed_ref(of); }
const snakehead::ListKind typed_kind{
    &FieldListW::descriptor,   // (no list of the program's typed code)
    [](Object* of) {
        const Entered entered;
        return static_cast<std::size_t>(loosened(of) ? snakehead::dyn::len(over(wp(of))).value() : list_size(of));
    },
    [](Object* of, std::size_t i, Any& out) {
        const Entered entered;
        if (loosened(of)) {
            const Any xs = over(wp(of));
            if (i >= static_cast<std::size_t>(snakehead::dyn::len(xs).value()))
                return false;
            out = snakehead::dyn::getitem(xs, snakehead::box(Int(static_cast<std::int64_t>(i))));
            return true;
        }
        if (i >= static_cast<std::size_t>(list_size(of)))
            return false;
        const Word x = typed_ref_item(of, static_cast<std::int64_t>(i));
        out = raised() ? Any() : over(x);
        return true;
    },
    [](Object* of, snakehead::Bound lo, snakehead::Bound hi, Int step) {
        const Entered entered;
        if (loosened(of))
            return snakehead::box(snakehead::unbox_list(over(wp(of))).slice(lo, hi, step));
        Object* const part = typed_part(of, lo, hi, step);
        return raised() ? Any() : over(wp(part));
    },
    [](Object* of, snakehead::Bound lo, snakehead::Bound hi, Int step) {
        const Entered entered;
        if (loosened(of))
            return snakehead::unbox_list(over(wp(of))).erase_slice(lo, hi, step);
        erase_typed(wp(of), lo, hi, step);
    },
    &typed_fits,
    [](Object* of, std::size_t i, const Any& x) {
        const Entered entered;
        if (loosened(of))
            return snakehead::unbox_list(over(wp(of))).set(Int(static_cast<std::int64_t>(i)), x);
        put_item(wp(of), static_cast<std::int64_t>(i), back(x));
    },
    [](Object* of, const Any& x) {
        const Entered entered;
        if (loosened(of))
            return snakehead::unbox_list(over(wp(of))).append(x);
        put_item(wp(of), -1, back(x));
    },
    [](Object* of, snakehead::Bound lo, snakehead::Bound hi, Int step, const list<Any>& xs) {
        const Entered entered;
        if (loosened(of))
            return snakehead::unbox_list(over(wp(of))).set_slice(lo, hi, step, xs);
        list<Word> items;
        for (const Any& x : xs)
            items.append(back(x));
        if (!raised())
            splice_typed(wp(of), lo, hi, step, items);
    },
};
Any typed_over(Word w)
{
    static std::unordered_set<std::string> texts;   // (a FieldList has the text alone; there are as many as types)
    const RefPart* const typed = &ref_part(w.p);
    auto* const f = snakehead::make<snakehead::FieldList>();
    f->of = snakehead::stored_new(f, w.p);
    f->kind = &typed_kind;
    f->text = texts.insert(type_text(typed->im, typed->t)).first->c_str();
    return Any::of_object(&snakehead::FieldList::descriptor, f);
}
// A list of the program's whose items are a typed list's of the VM's by now: that one; else w
Word own_behind(Word w)
{
    while (foreign_list(w)) {
        const snakehead::FieldList* const f = snakehead::typed_now(to_any(w));
        if (f == nullptr || f->kind != &typed_kind)
            break;
        w = wp(f->of);
    }
    return w;
}
// ... and one of the program's typed code, for typed code of the VM's that takes a list[Any]: the same list
Word list_of_any_foreign(Word w) { return wp(snakehead::dyn::shared_list(to_any(w)).object()); }
void loosen_foreign(Word w) { (void)snakehead::dyn::loosen(to_any(w)); }
// lend_word, of a list of the program's: its items go to a list of the VM's, which typed code takes as any other, and the program's refers to that one
// from then on, for all that have it. (`out` was converted from its items. Should another thread of the program change it just now, that is an error)
Word lend_foreign(Word w, const Image* im, std::uint32_t t, Word out, Given how)
{
    const Any a = to_any(w);
    if (const Word own = own_behind(w); own.p != w.p) {
        const Word made = lend_word(own, im, t, out, how);
        if (!raised() && how != Given::Read)
            (void)snakehead::dyn::held(a, how);
        return made;
    }
    if (how == Given::Hold)   // (a copy)
        return out;
    if (snakehead::typed_now(a) != nullptr)
        return throw_text<TypeError>("a list of the program's typed code given where typed code keeps or changes a " + type_text(im, t)), out;
    const list<Any> was = snakehead::dyn::own_items(a).copy();
    const Word own = list_of_foreign(w);
    if (raised())
        return out;
    const Word made = lend_word(own, im, t, out, how);
    if (!raised() && is_typed_ref(own.p) && !snakehead::dyn::become(a, was, typed_over(own), how) && !raised())
        throw_text<TypeError>("another thread changed a list while typed code of a loaded module took it as a " + type_text(im, t));
    if (!raised() && is_taken(made.p))   // (what dynamic code is given back where typed code gives it this: the program's)
        ref_part(made.p).home = snakehead::stored(const_cast<Object*>(ref_object(made.p)), w.p);
    return made;
}
// The end of the call that such a list was given to: a list of Anys again, if no typed code holds it
void give_back_foreign(Word w, const Object* of)
{
    const Word own = own_behind(w);
    if (own.p == w.p)
        return;
    give_back_word(own, of);
    const Any a = to_any(w);
    const snakehead::FieldList* const f = snakehead::typed_now(a);
    snakehead::dyn::release(a, f->of);
    if (f->loose())
        (void)snakehead::dyn::loosen(a);
}

#if SNAKEHEAD_VM_LOADING
// ... and a dict that typed code of a program on the VM holds (HeldDict, NotedDictType, a dict[str, Any]): a table that stays the VM's, which
// the runtime reads and changes through these (TableKind, docs/design/typed-tables.md). Dynamic code's operations look at each entry
template <class F>
decltype(auto) held_table(Object* of, F f)
{
    if (is_a_dict(of))
        return f(static_cast<VDictA*>(of)->table);
    return f(static_cast<VDictS*>(of)->table);
}
Word key_word(const AnyKey& k) { return k.w; }
Word key_word(const str& k) { return wp(k.object()); }
const snakehead::dyn::TableKind held_kind{
    &FieldListW::descriptor,   // (no dict of the program's compiled code)
    0,
    [](Object* of) { return held_table(of, [](const auto& t) { return static_cast<std::int64_t>(t.used); }); },
    [](Object* of) { return held_table(of, [](const auto& t) { return static_cast<std::int64_t>(t.entries.size()); }); },
    [](Object* of, std::int64_t at, Any* key, Any* value) {
        const Entered entered;
        Word k, v;
        if (!held_table(of, [&](const auto& t) {
                if (at < 0 || at >= static_cast<std::int64_t>(t.entries.size()) || !t.entries[static_cast<std::size_t>(at)].live)
                    return false;
                const auto& e = t.entries[static_cast<std::size_t>(at)];
                k = key_word(e.key);
                v = e.value;
                return true;
            }))
            return false;
        if (key != nullptr)
            *key = over(k);
        if (value != nullptr)
            *value = over(value_of_dict(of, v));
        return true;
    },
    [](Object* of, const Any& key, Any* value) {
        const Entered entered;
        const Word k = back(key);
        if (raised() || !dyn_contains(wp(of), k) || raised())
            return 0;
        if (value != nullptr)
            if (const Word v = dyn_getitem(wp(of), k); !raised())
                *value = over(v);
        return raised() ? 0 : 1;
    },
    nullptr,
    [](const Any&, const Any&) { return true; },   // (any entry goes on, and the VM looks at it: set_dict_a)
    [](Object* of, const Any& key, const Any& value) {
        const Entered entered;
        const Word k = back(key), v = back(value);
        if (raised())
            return;
        // (a list that nobody else has, as the module's code says, is so at the VM's level of calls too: dyn::hand)
        if (const int levels = snakehead::handed_now != 0 ? snakehead::dyn::is_handed(value) : 0; levels != 0)
            snakehead::dyn::hand_list(value.object(), levels, nframes);
        dyn_setitem(wp(of), k, v);
    },
    [](Object* of, const Any& key, Any* value) {
        const Entered entered;
        const Word k = back(key);
        if (raised() || !dyn_contains(wp(of), k) || raised())
            return false;
        const Word v = dyn_getitem(wp(of), k);
        if (raised())
            return false;
        *value = over(v);
        if (!raised())
            dyn_delitem(wp(of), k);
        return !raised();
    },
    [](Object* of) {
        const Entered entered;
        Word self = wp(of);
        (void)dyn_callmethod(&self, 1, "clear");
    },
    nullptr, nullptr, nullptr,
};
Any dict_by_reference(Object* o)
{
    static std::unordered_set<std::string> texts;
    const HeldDict* const h = is_a_dict(o) ? held_dict(o) : nullptr;
    const NotedDictType* const n = h != nullptr ? nullptr : noted_dict(o);
    return snakehead::dyn::typed_table(snakehead::dyn::TableOf::Dict, o, &held_kind,
                                       texts.insert(h != nullptr ? type_text(h->im, h->t) : n != nullptr ? type_text(n->im, n->t) : "dict[str, Any]").first->c_str());
}
// The dict of the VM's that the runtime's dict a stands for, or null
Object* dict_behind(const Any& a) { return snakehead::dyn::table_of_type(a, &FieldListW::descriptor, 0); }
// Whether o is a dict that typed code may hold: one of a program on the VM. (A module's own, in a program compiled to C++, becomes the runtime's.)
bool typed_codes_dict(const Object* o)
{
    return o->type != &VDictA::gc_type && is_dict_object(o) && program_on_vm();
}
bool foreign_dict(Word w)
{
    return foreign(w) && dview_kind(w.p) < 0 && (descriptor_of(w.p)->kind == Kind::Dict || to_any(w).kind() == Kind::Dict);
}
// A dict of the program's (a module compiled to C++ made it) where typed code of the VM takes one: its entries move into one of the VM's, which the
// old one names as its successor, so that both are one from then on. Typed code that only reads it (how: Given) has a copy.
// take: what the VM does with a dict of its own there
bool dict_from(Word w, Given how, Word* out, bool (*take)(Word, const Image*, std::uint32_t, Word*, Given), const Image* im, std::uint32_t t)
{
    SNAKEHEAD_VM_HOLD(nullptr);
    const Any a = to_any(w);
    for (;;) {
        if (Object* const same = dict_behind(a); same != nullptr)
            return take(wp(same), im, t, out, how);
        list<Any> items;
        if (!snakehead::dyn::dict_given(a, items))
            return false;
        const dict<AnyKey, Word> made;
        for (std::int64_t i = 0; i < items.size().value() && !raised(); i += 2) {
            const Word k = back(items[Int(i)]), v = back(items[Int(i + 1)]);
            made.set(AnyKey{k}, v);
        }
        if (raised() || !take(wp(made.object()), im, t, out, how))
            return false;
        if (how == Given::Read || snakehead::dyn::become(a, dict_by_reference(made.object()), items, true))
            return true;
        if (raised())
            return false;
    }
}
#else
Any dict_by_reference(Object* o) { return to_any(wp(o)); }
Object* dict_behind(const Any&) { return nullptr; }
bool typed_codes_dict(const Object*) { return false; }
#endif
const Object* list_behind_typed(const Object* of) { return is_typed_ref(of) ? identity_of_list(of) : of; }

static_assert(sizeof(ListObject<Word>) == sizeof(ListObject<Any>));
// A list of the VM's becomes the runtime's list[Any]. What it held is in a list of the VM's meanwhile.
Any list_over(Object* o, Crossing& c)
{
    const list<Word> held;
    auto& words = static_cast<ListObject<Word>*>(o)->items;
    held.object()->items.swap(words);
    const snakehead::dyn::Kinds* const left = words.left();
    words.set_left(nullptr);   // (that word is another of the runtime's list)
    o->type = &ListObject<Any>::gc_type;
    static_cast<ListObject<Any>*>(o)->items.set_left(left);
    c.rest.push_back({[](Object* to, Object* from, Crossing& k) {
                          const auto l = list<Any>::of_object(static_cast<ListObject<Any>*>(to));
                          for (const Word& w : static_cast<ListObject<Word>*>(from)->items)
                              l.append(over(w, k));
                      },
                      o, held.object()});
    return snakehead::box(list<Any>::of_object(static_cast<ListObject<Any>*>(o)));
}

// (a table holds the addresses of its blocks and counts: it moves as its bytes)
template <class T>
void swap_tables(T& a, T& b)
{
    alignas(T) unsigned char t[sizeof(T)];
    std::memcpy(t, static_cast<const void*>(&a), sizeof(T));
    std::memcpy(static_cast<void*>(&a), static_cast<const void*>(&b), sizeof(T));
    std::memcpy(static_cast<void*>(&b), t, sizeof(T));
}
// A dict of any keys becomes the runtime's, entry for entry: its hashes are kept, and an iteration of it goes on
Any dict_over(Object* o, Crossing& c)
{
    using namespace snakehead::dyn::border;
    if (sizeof(VDictA) < dict_size())
        vm_fatal("a dict of the VM's is smaller than the runtime's");
    const dict<AnyKey, Word> held;
    auto& from = held.object()->table;
    swap_tables(from, static_cast<VDictA*>(o)->table);
    dict_begin(o);
    c.rest.push_back({[](Object* to, Object* of, Crossing& k) {
                          auto& t = static_cast<VDictA*>(of)->table;
                          for (std::size_t i = 0; i < t.entries.size(); i++) {
                              const auto e = t.entries[i];
                              dict_entry(to, e.live ? over(e.key.w, k) : Any(), e.live ? over(e.value, k) : Any(), e.live, e.hash);
                          }
                          dict_end(to, {&t.index, t.used, t.spent, t.front, t.changes});
                      },
                      o, held.object()});
    return Any::of_object(descriptor_of(o), o);
}
// A dict of strs (a function's **kwargs), whose values are Anys
Any str_dict_over(Object* o, Crossing& c)
{
    const dict<str, Word> held;
    auto& from = held.object()->table;
    swap_tables(from, static_cast<VDictS*>(o)->table);
    auto* const d = static_cast<DictObject<str, Any>*>(o);
    d->type = &DictObject<str, Any>::gc_type;
    c.rest.push_back({[](Object* made, Object* of, Crossing& k) {
                          auto& to = static_cast<DictObject<str, Any>*>(made)->table;
                          auto& t = static_cast<VDictS*>(of)->table;
                          for (std::size_t i = 0; i < t.entries.size(); i++) {
                              const auto e = t.entries[i];
                              to.entries.push_back({snakehead::stored(made, e.key), snakehead::stored(made, e.live ? over(e.value, k) : Any()), e.live, e.hash});
                          }
                          to.index.swap(t.index);
                          Tracer barrier;
                          to.index.trace_buffer(barrier);
                          to.used = t.used;
                          to.size = t.size;
                          to.filled = t.filled;
                          to.front = t.front;
                      },
                      o, held.object()});
    return snakehead::box(snakehead::dict<str, Any>::of_object(d));
}
static_assert(sizeof(VDictS) == sizeof(DictObject<str, Any>));

// A set, slot for slot, so that it keeps its order; a frozenset is copied
Any set_over(Object* o, Crossing& c)
{
    using namespace snakehead::dyn::border;
    const bool frozen = is_frozenset_object(o);
    Object* const to = frozen ? new_set() : o;
    Object* const held = new_set();   // (the table's, and its counts)
    shade_word(sf(held)[SF_TABLE] = sf(o)[SF_TABLE]);
    for (const int f : {SF_MASK, SF_FILL, SF_USED, SF_FINGER})
        sf(held)[f] = sf(o)[f];
    if (frozen)
        c.copies.emplace(o, to);
    set_begin(to, sf(held)[SF_MASK].u + 1);
    c.rest.push_back({[](Object* made, Object* of, Crossing& k) {
                          const Word* const t = st(of);
                          for (std::uint64_t i = 0; i <= sf(of)[SF_MASK].u; i++)
                              if (const Word w = t[2 * i]; w.u != SLOT_EMPTY)
                                  set_slot(made, i, w.u == SLOT_DUMMY ? Any() : over(w, k), t[2 * i + 1].i, w.u == SLOT_DUMMY);
                          set_end(made, sf(of)[SF_FILL].i, set_used(of), sf(of)[SF_FINGER].u);
                      },
                      to, held});
    return set_value(to, frozen);
}
bool step_foreign_dict(DynIter* it, Word* out)
{
    using namespace snakehead::dyn::border;
    const Object* const o = it->src.p;
    if (o->type == &DictObject<str, Any>::gc_type)
        return dict_step(it, static_cast<DictObject<str, Any>*>(it->src.p), [](const str& k) { return of_str(k); }, out);
    const Shape s = dict_shape(o);
    if (it->stop != s.used) {
        it->stop = -1;
        return throw_text<RuntimeError>("dictionary changed size during iteration"), false;
    }
    Any key, value;
    std::int64_t i = it->back ? std::min(it->index, static_cast<std::int64_t>(s.size) - 1) : std::max(it->index, static_cast<std::int64_t>(s.front));
    const auto inside = [&] { return i >= 0 && i < static_cast<std::int64_t>(s.size); };
    while (inside() && !dict_at(o, static_cast<std::size_t>(i), &key, &value))
        i += it->back ? -1 : 1;
    if (!inside() || (it->step == 0 && !it->back)) {
        const bool more = inside();
        it->src = wp(nullptr);
        if (more)
            throw_text<RuntimeError>("dictionary keys changed during iteration");
        return false;
    }
    it->index = i + (it->back ? -1 : 1);
    it->step--;
    if (it->mode != 2)
        return *out = back(it->mode == 0 ? key : value), true;
    Object* const p = new_tuple(2, TREF_ANY);
    shade_word(fields_of(p)[0] = back(key));
    shade_word(fields_of(p)[1] = back(value));
    *out = wp(p);
    return true;
}
bool step_foreign_set(DynIter* it, Word* out)
{
    using namespace snakehead::dyn::border;
    const Shape s = set_shape(it->src.p);
    if (it->stop != s.used) {
        it->stop = -1;
        return throw_text<RuntimeError>("Set changed size during iteration"), false;
    }
    Any key;
    auto i = static_cast<std::size_t>(it->index);
    while (i < s.size && !set_at(it->src.p, i, &key))
        i++;
    it->index = static_cast<std::int64_t>(i) + 1;
    if (i >= s.size)
        return it->src = wp(nullptr), false;
    *out = back(key);
    return true;
}

Any over(Word w, Crossing& c)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr)
        return to_any(w);
    Object* const o = w.p;
    if (foreign(w) && dview_kind(o) < 0)
        return is_vm_generator(o) ? Any::of_object(&VmIterator::generator, o) : to_any(w);
    if (is_typebox(w)) {
        for (const auto& [name, k] : linker.classes)
            if (k->descp == reinterpret_cast<const Descriptor*>(fields_of(o)[0].p) && k->gctype.trace == trace_vobj)
                file_class(k);
        return to_any(w);
    }
    if (typed_codes_dict(o))
        return dict_by_reference(o);
    if (const bool l = o->type == &ListObject<Word>::gc_type, d = o->type == &VDictA::gc_type, s = is_dict_type_refs(o->type) || is_dict_a_strs(o); l || d || s) {
        return l ? list_over(o, c) : d || is_dict_a_strs(o) ? dict_over(o, c) : str_dict_over(o, c);
    }
    if (o->type == &fn_class_gctype() || is_native_bound(w))
        return function_over(w);
    if (is_gen(w) || is_dyniter(w))
        return iterator_over(w);
    if (o->type == &BytesObject::gc_type && bview(w).size == 0)
        return snakehead::box(snakehead::bytes());   // (there is one, which has no object there)
    if (is_range(w)) {
        const auto* const r = static_cast<const DynIter*>(o);
        return snakehead::dyn::eval(DOp::Builtin, "range", {Any::of_int(Int(r->index)), Any::of_int(Int(r->stop)), Any::of_int(Int(r->step))});
    }
    if (const int k = dview_kind(o); k >= 0)
        return snakehead::dyn::eval(DOp::CallMethod, k == 0 ? "keys" : k == 1 ? "values" : "items", {over(fields_of(o)[0], c)});
    if (is_set_object(o)) {
        if (const auto it = c.copies.find(o); it != c.copies.end())
            return snakehead::dyn::border::set_value(it->second, true);
        return set_over(o, c);
    }
    if (is_tuple_object(o)) {
        if (const auto it = c.copies.find(o); it != c.copies.end())
            return Any::of_object(&snakehead::tuple_type, it->second);
        const list<Any> t;
        c.copies.emplace(o, t.object());
        c.rest.push_back({[](Object* to, Object* from, Crossing& k) {
                              const auto made = list<Any>::of_object(static_cast<ListObject<Any>*>(to));
                              for (std::int64_t i = 0; i < tuple_size(from); i++)
                                  made.append(over(fields_of(from)[i], k));
                          },
                          t.object(), o});
        return Any::of_object(&snakehead::tuple_type, t.object());
    }
    if (const VClass* const k = is_module_object(w) ? class_of(o) : script_class(w)) {
        file_class(k);
        return to_any(w);
    }
    if (is_field_list(w))
        return typed_over(w);
    if (is_own_object(o) || is_gen(w) || is_dyniter(w))
        return throw_refused<TypeError>(std::string("a ") + any_type_name(w) + " of a loaded module does not go to the program yet"), Any();
    return to_any(w);   // (a str, bytes, an exception, whose args have the runtime's form always: argument_over)
}
Any over(Word w)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr || w.p->type == &StrObject::gc_type)   // (most of what goes over)
        return to_any(w);
    if (!foreign(w) && is_own_object(w.p) && script_class(w) == nullptr && !can_go(w))
        return Any();
    Crossing c;
    const Any made = over(w, c);
    while (!c.rest.empty() && !raised()) {
        const Crossing::Rest x = c.rest.back();
        c.rest.pop_back();
        x.fill(x.to, x.from, c);
    }
    return made;
}

Word back(const Any& a)
{
    if (a.type() == &VmFunction::descriptor)
        return wp(static_cast<VmFunction*>(a.object())->fn);
    if (a.type() == &VmIterator::descriptor || a.type() == &VmIterator::generator)
        return wp(static_cast<VmIterator*>(static_cast<snakehead::dyn::DynIterator*>(a.object()))->of);
    if (a.kind() == Kind::None || a.object() == nullptr)
        return from_any(a);
    if (a.type() == &snakehead::FieldList::descriptor && static_cast<const snakehead::FieldList*>(a.object())->kind == &typed_kind)
        return wp(static_cast<const snakehead::FieldList*>(a.object())->of);
    if (a.kind() == Kind::Dict)
        if (Object* const own = dict_behind(a); own != nullptr)
            return wp(own);
    if (a.type() == &BytesObject::descriptor)
        return wp(a.object());   // (the empty one too, where it has an object)
    if (a.type() == &snakehead::tuple_type) {
        if (nested_check())
            return Word();
        const auto items = list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
        const std::int64_t n = items.size().value();
        Object* const t = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::int64_t i = 0; i < n; i++)
            shade_word(fields_of(t)[i] = back(items[Int(i)]));
        return wp(t);
    }
    if (snakehead::dyn::border::is_frozenset(a)) {   // (one of the VM's own: the object would not say that it is frozen)
        Object* const made = new_set();
        if (a.type() == &snakehead::dyn::TypedTable::frozenset_type) {   // (typed code's)
            const auto* const t = static_cast<const snakehead::dyn::TypedTable*>(a.object());
            std::int64_t hash = 0;
            for (std::int64_t i = 0; i < t->kind->places(t->of) && !raised(); i++)
                if (Any key; t->kind->slot(t->of, i, &hash) == 1 && t->kind->entry(t->of, i, &key, nullptr))
                    set_add(made, back(key));
            return wp(freeze(made));
        }
        const snakehead::dyn::border::Shape s = snakehead::dyn::border::set_shape(a.object());
        for (std::size_t i = 0; i < s.size && !raised(); i++)
            if (Any key; snakehead::dyn::border::set_at(a.object(), i, &key))
                set_add(made, back(key));
        return wp(freeze(made));
    }
    return a.kind() == Kind::Type ? from_any(a) : wp(a.object());
}
// An argument of an exception that the VM makes: in the runtime's form from the start, as both sides read an exception's args
// wherever it goes. What cannot go over now is copied; what never can is its text.
Any argument_over(Word w)
{
    const Any there = over(w);
    if (!raised())
        return there;
    (void)take_raised();
    const bool l = is_list_object(w.p);
    if ((!l && !is_tuple_w(w)) || c_stack_low()) {
        ctx().raised = nullptr;
        return snakehead::box(str(any_text(w, false)));
    }
    list<Any> made;
    for (std::int64_t i = 0; i < (l ? list_size(w.p) : tuple_size(w.p)); i++)
        made.append(argument_over(l ? any_of_element(w.p, i) : fields_of(w.p)[i]));
    return l ? snakehead::box(made) : Any::of_object(&snakehead::tuple_type, made.object());
}
// A mapping of the program's as a dict of the VM's: a copy, for an operation that reads one. Any other value itself
Word own_mapping(Word m)
{
    if (!foreign(m) || raised())
        return m;
    const Word keys = defer(DOp::CallMethod, "keys", {m});
    if (raised()) {
        if (snakehead::raised_is<snakehead::AttributeError>())
            (void)take_raised();
        return m;
    }
    const Word names = dyn_aslist(keys);
    const dict<AnyKey, Word> made;
    for (std::int64_t i = 0; !raised() && i < list_size(names.p); i++) {
        const Word k = any_of_element(names.p, i), v = dyn_getitem(m, k);
        if (!raised())
            made.set(AnyKey{k}, v);
    }
    return wp(made.object());
}
// A container that went to the program while an operation asked the program's code about it: a copy with the VM's form, for the rest
// of the operation. Any other value itself
Word own_container(Word w)
{
    if (!foreign(w))
        return w;
    if (w.p->type == &ListObject<Any>::gc_type)
        return list_of_foreign(w);
    if (snakehead::dyn::instance_of(over(w), snakehead::dyn::builtin_type("dict")))
        return own_mapping(w);
    if (snakehead::dyn::instance_of(over(w), snakehead::dyn::builtin_type("set")))
        return wp(set_of(list_of_foreign(w)));
    return w;
}
bool foreign_list(Word w) { return foreign(w) && dview_kind(w.p) < 0 && (is_shared_list(w.p) || snakehead::dyn::instance_of(to_any(w), snakehead::dyn::builtin_type("list"))); }

// An operation on an object of the program's: the runtime's
constexpr std::size_t max_operands = 16;
template <std::size_t... I>
Any eval_of(DOp op, std::string_view name, const Any* a, std::index_sequence<I...>) { return snakehead::dyn::eval(op, name, {a[I]...}); }
// (straight to the function: a level of a recursion takes less of the C stack)
template <std::size_t F, std::size_t... I>
Any call_of(const Any* a, std::index_sequence<F, I...>) { return snakehead::dyn::call(a[F], {a[I]...}); }
template <std::size_t N = 1>
Any eval_of(DOp op, std::string_view name, const Any* a, std::uint32_t n)
{
    if constexpr (N < max_operands)
        if (n != N)
            return eval_of<N + 1>(op, name, a, n);
    if (op == DOp::Call && name == "call:")
        return call_of(a, std::make_index_sequence<N>());
    return eval_of(op, name, a, std::make_index_sequence<N>());
}
Word defer(DOp op, std::string_view name, const Word* x, std::uint32_t n)
{
    if (n > max_operands) [[unlikely]] {
        list<Any> all;
        for (std::uint32_t i = 0; i < n; i++)
            all.append(over(x[i]));
        if (raised())
            return Word();
        const Any* const a = static_cast<ListObject<Any>*>(all.object())->items.begin();
        if (snakehead::dyn::watching_lists)
            snakehead::dyn::check_kept_in(a, n);
        const Left left;
        const Any r = snakehead::dyn::eval_many(op, name == "call:" ? std::string_view() : name.starts_with("call:") ? name.substr(5) : name, a, n);
        return raised() ? Word() : back(r);
    }
    Any a[max_operands];
    int levels[max_operands];   // (of a list that nobody else has, as the VM's code says: dyn::hand)
    const bool handing = snakehead::handed_now != 0;
    if (handing) [[unlikely]]
        for (std::uint32_t i = 0; i < n; i++)
            levels[i] = any_kind(x[i]) == A_OBJ && x[i].p != nullptr ? snakehead::dyn::is_handed(x[i].p, nframes) : 0;
    for (std::uint32_t i = 0; i < n; i++)
        a[i] = over(x[i]);
    if (raised())
        return Word();
    if (snakehead::dyn::watching_lists && op != DOp::Is && op != DOp::SetAttr) [[unlikely]]
        snakehead::dyn::check_kept_in(a, n);
    const Left left;
    if (handing) [[unlikely]]
        for (std::uint32_t i = 0; i < n; i++)
            if (levels[i] > 0)
                snakehead::dyn::hand_list(a[i].object(), levels[i], ctx().level);
    const Any r = eval_of(op, name, a, n);
    if (raised())
        return Word();
    if (handing) [[unlikely]]   // (and here again: the operation may be a part of one of the VM's, which reads the list's items before it is lent)
        for (std::uint32_t i = 0; i < n; i++)
            if (levels[i] > 0)
                snakehead::dyn::hand_list(x[i].p, levels[i], nframes);
    return back(r);
}
// x[0](x[1]...) of a compiled function that takes its arguments by position, each of them given: false where defer() has to look
bool call_compiled(const Word* x, std::uint32_t n, Word* out)
{
    constexpr std::uint32_t most = 8;
    if (n > most + 1 || !anyw::is_ref(x[0]) || x[0].p == nullptr || (descriptor_of(x[0].p)->flags & snakehead::DescFlags::dyn_function) == 0 || snakehead::handed_now != 0
        || snakehead::dyn::watching_lists)
        return false;
    auto* const f = static_cast<snakehead::dyn::FuncObj*>(x[0].p);
    if (!f->info->plain || f->info->nparams != n - 1)
        return false;
    Any a[most];
    out->u = 0;
    for (std::uint32_t i = 1; i < n; i++) {
        a[i - 1] = over(x[i]);
        if (raised())
            return true;
    }
    const Left left;
    const Any r = f->invoke(f, a);
    if (!raised())
        *out = back(r);
    return true;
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
        const Left left;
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
    out.object()->items.set_left(snakehead::dyn::left_of(to_any(v)));
    return wp(out.object());
}
// A built-in function's result, a typed bool where the VM's code takes one
Word builtin_foreign(std::string_view spec, const Word* x, std::uint32_t n)
{
    const Word r = defer(DOp::Builtin, spec, x, n);
    return raised() || (spec != "isinstance" && spec != "typeis" && spec != "isinstance_builtin") ? r : wi(r.u == anyw::true_ ? 1 : 0);
}
