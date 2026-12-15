// SPDX-License-Identifier: MIT
// Dynamic code in the register VM (docs/design/microcontroller.md, 9.8): the DYN and DYNTO
// instructions. Included by vm.cpp, inside its anonymous namespace.
//
// A value of dynamic code is an Any word (vm.cpp, anyw). The operations on the values every
// engine shares (None, bool, int, float, str) are the shared runtime's (snakehead/dynamic.hpp),
// on a snakehead::Any converted from the word; the VM's own values (lists, dicts, objects of
// script classes, functions) are handled here, and the errors are the shared runtime's texts.
// A call of a method or a function value goes through call_function (a nested dispatch loop),
// with each argument converted to the parameter's declared type (DYNTO's rules) and the result
// boxed by the function's declared return type.

using DOp = snakehead::dyn::Op;

// raise E(text), leaving by a jump (to the dispatch loop's handler search), as a fault does
template <class E>
[[noreturn]] void throw_text(const std::string& text)
{
    raise_text<E>(text.c_str(), text.size());
    snakehead::raise_onward();
}

// raise KeyError(key): its args the key itself, as CPython's
// a key as the runtime's Any (a tuple as the runtime's tuple, which its repr knows)
snakehead::Any key_any(Word key)
{
    if (any_kind(key) != A_OBJ || key.p == nullptr || !is_tuple_object(key.p))
        return to_any(key);
    snakehead::tuple_of<snakehead::Any> t;
    for (std::int64_t i = 0; i < tuple_size(key.p); i++)
        t.append(key_any(fields_of(key.p)[i]));
    return snakehead::Any::of_object(&snakehead::tuple_type, t.object());
}

[[noreturn]] void throw_key(Word key)
{
    KeyError* e = make<KeyError>();
    snakehead::tuple_of<snakehead::Any> args;
    args.append(key_any(key));
    e->args_ = snakehead::shaded(static_cast<Object*>(args.object()));
    snakehead::raise(e);
    snakehead::raise_onward();
}

// a native called from here: an exception it leaves pending goes on by a jump
void call_native(Image::Native fn, Word* args, std::uint32_t n, Word* out)
{
    fn(args, n, out);
    if (raised())
        snakehead::raise_onward();
}

// a typed register of type t (of image im) as an Any word
Object* any_list_of(Object* o);
Word box_as(Word v, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return box_int(v.i);
    case T_FLOAT: return box_float(v.f);
    case T_BOOL: return box_bool(v.i != 0);
    case T_OPT: return v.p == nullptr ? v : box_as(v, im, d.a);
    case T_TUPLE: {   // a typed tuple: a tuple of Anys, field by field
        const std::uint32_t n = static_cast<std::uint32_t>(d.items.size());
        Object* o = new_tuple(n);
        for (std::uint32_t i = 0; i < n; i++)
            fields_of(o)[i] = box_as(fields_of(v.p)[i], im, d.items[i]);
        return wp(o);
    }
    case T_LIST:   // a typed list in a typed tuple: a list[Any] of its elements, a copy (boxlist)
        return v.p != nullptr && v.p->type != &ListObject<Word>::gc_type ? wp(any_list_of(v.p)) : v;
    default: return v;
    }
}

// What a for loop of dynamic code, iter(), enumerate() and zip() walk: a list by index (a
// str, a tuple or a dict snapshotted into one), a generator, or other iterators (enumerate and
// zip step theirs one value at a time).
enum DynIterKind : std::int32_t { DI_SEQ, DI_GEN, DI_ENUM, DI_ZIP, DI_RANGE };
struct DynIter : Object {
    Word src;              // the list, the generator, the inner iterator, or a tuple of them (zip)
    std::int64_t index;    // the next position (DI_SEQ, DI_RANGE), or enumerate's count
    std::int64_t stop, step;   // DI_RANGE's
    std::int32_t kind;
};
VClass dyniter_class;
// A range object of dynamic code (range(5) as a value): the same struct, its start in index;
// iter() makes a DI_RANGE iterator of it, so that it can be walked again.
VClass range_class;

void trace_dyniter(snakehead::gc::Object* g, Tracer&) noexcept
{
    snakehead::gc::mini::mark_maybe(static_cast<std::uintptr_t>(static_cast<DynIter*>(static_cast<Object*>(g))->src.u));
}

bool is_dyniter(Word w) { return any_kind(w) == A_OBJ && w.p->type == &dyniter_class.gctype; }
bool is_range(Word w) { return any_kind(w) == A_OBJ && w.p->type == &range_class.gctype; }

DynIter* new_dyniter_of(VClass& c, const char* name, Word src, DynIterKind kind, std::int64_t index)
{
    if (c.gctype.trace == nullptr) {
        c.name = name;
        c.module = "builtins";
        c.gctype.trace = trace_dyniter;
        c.gctype.extension = &c.desc;
        c.desc = Descriptor{name, nullptr, &c.gctype, "builtins", 0, Kind::Class, 0, 0, 0, nullptr};
    }
    void* p = snakehead::allocate(sizeof(DynIter));
    const snakehead::gc::Type* t = &c.gctype;
    std::memcpy(p, &t, sizeof t);
    auto* it = static_cast<DynIter*>(static_cast<Object*>(p));
    it->src = src;
    it->index = index;
    it->stop = it->step = 0;
    it->kind = kind;
    return it;
}

// a range's length, as CPython computes it
std::int64_t range_len(const DynIter* r)
{
    if (r->step > 0)
        return r->index < r->stop ? (r->stop - r->index - 1) / r->step + 1 : 0;
    return r->index > r->stop ? (r->index - r->stop - 1) / -r->step + 1 : 0;
}

bool range_text(Object* o, std::string* out)
{
    if (o->type != &range_class.gctype)
        return false;
    const auto* r = static_cast<const DynIter*>(o);
    *out = "range(" + std::to_string(r->index) + ", " + std::to_string(r->stop)
           + (r->step != 1 ? ", " + std::to_string(r->step) : std::string()) + ")";
    return true;
}

int range_truth(Object* o)
{
    return o->type != &range_class.gctype ? -1 : range_len(static_cast<const DynIter*>(o)) != 0;
}

// -- dicts of dynamic code: any hashable key (AnyKey) ----------------------------------------

bool is_dict_a(Word w) { return any_kind(w) == A_OBJ && w.p->type == &VDictA::gc_type; }
dict<AnyKey, Word> dict_a(Word w) { return dict<AnyKey, Word>::of_object(static_cast<VDictA*>(w.p)); }

std::uint64_t hash_key(const AnyKey& k)
{
    const Word w = k.w;
    switch (any_kind(w)) {
    case A_NONE: return 0x5bd1e995ULL;
    case A_BOOL: return snakehead::hash_key(Int(w.u == anyw::true_ ? 1 : 0));
    case A_INT: return snakehead::hash_key(Int(any_int(w)));
    case A_FLOAT: {
        const double f = any_float(w);
        // an integral float hashes as its int, so that 1.0 and 1 are one key
        if (f == std::floor(f) && f >= -9.2e18 && f <= 9.2e18)
            return snakehead::hash_key(Int(static_cast<std::int64_t>(f)));
        std::uint64_t bits;
        std::memcpy(&bits, &f, sizeof bits);
        return snakehead::hash_key(Int(static_cast<std::int64_t>(bits)));
    }
    case A_OBJ: break;
    }
    Object* o = w.p;
    if (o->type == &StrObject::gc_type)
        return snakehead::hash_key(as_str(w));
    if (is_tuple_object(o)) {
        std::uint64_t h = 0x345678ULL;
        for (std::int64_t i = 0; i < tuple_size(o); i++)
            h = (h ^ hash_key(AnyKey{fields_of(o)[i]})) * 1000003ULL;
        return h;
    }
    if (is_list_object(o) || is_dict_object(o))
        throw_text<TypeError>(std::string("cannot use '") + any_type_name(w) + "' as a dict key (unhashable type: '" +
                              any_type_name(w) + "')");
    return snakehead::hash_key(Int(static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(o))));   // by identity
}

bool key_equal(const AnyKey& a, const AnyKey& b) { return a.w.u == b.w.u || any_equal(a.w, b.w); }

std::string repr_text(const AnyKey& k) { return any_text(k.w, false); }

int dicts_equal(Object* a, Object* b)
{
    auto is_dyn_dict = [](Object* o) { return o->type == &VDictA::gc_type || o->type == &VDictS::gc_type; };
    if (!is_dyn_dict(a) || !is_dyn_dict(b))
        return -1;
    // both as AnyKey dicts' (key, value) pairs
    auto pairs = [](Object* o) {
        std::vector<std::pair<Word, Word>> out;
        if (o->type == &VDictA::gc_type)
            for (auto [k, v] : dict<AnyKey, Word>::of_object(static_cast<VDictA*>(o)).items())
                out.emplace_back(k.w, v);
        else
            for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(o)).items())
                out.emplace_back(of_str(k), v);
        return out;
    };
    const auto pa = pairs(a), pb = pairs(b);
    if (pa.size() != pb.size())
        return 0;
    for (const auto& [k, v] : pa) {
        bool found = false;
        for (const auto& [k2, v2] : pb)
            if (any_equal(k, k2)) {
                if (!any_equal(v, v2))
                    return 0;
                found = true;
                break;
            }
        if (!found)
            return 0;
    }
    return 1;
}

// a dict of dynamic code's keys, values or (key, value) tuples, as a list
Word dict_a_list(Word d, int what)
{
    list<Word> out;
    for (auto [k, v] : dict_a(d).items()) {
        if (what == 0)
            out.append(k.w);
        else if (what == 1)
            out.append(v);
        else {
            Object* t = new_tuple(2);
            fields_of(t)[0] = k.w;
            fields_of(t)[1] = v;
            out.append(wp(t));
        }
    }
    return wp(out.object());
}

// what type t is called in a TypeError
std::string type_text(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return "int";
    case T_FLOAT: return "float";
    case T_BOOL: return "bool";
    case T_NONE: return "None";
    case T_STR: return "str";
    case T_LIST: return "list[" + type_text(im, d.a) + "]";
    case T_DICT: return "dict[" + type_text(im, d.a) + ", " + type_text(im, d.b) + "]";
    case T_CLASS: return type_short_name(im->classrefs[d.a].desc);
    case T_OPT: return type_text(im, d.a) + " | None";
    case T_ANY: return "Any";
    default: return "this type";
    }
}

// the list kind of a list[T]'s storage, T of image im
const snakehead::gc::Type* list_storage(const Image* im, std::uint32_t elem)
{
    switch (im->types[elem].tag) {
    case T_INT: return &ListObject<Int>::gc_type;
    case T_FLOAT: return &ListObject<double>::gc_type;
    case T_BOOL: return &ListObject<bool>::gc_type;
    case T_ANY: return &ListObject<Word>::gc_type;
    case T_TUPLE: case T_GEN: case T_FUNC: return nullptr;
    default: return &ListObject<Object*>::gc_type;
    }
}

Word dyn_aslist(Word v);

// An Any word where a value of type t is expected (DYNTO, a parameter of a dynamic call): the
// typed word, a float taking an int, an Optional taking None. False when it holds another type.
bool dyn_to(Word w, const Image* im, std::uint32_t t, Word* out)
{
    const TypeDesc& d = im->types[t];
    const AnyKind k = any_kind(w);
    *out = w;
    switch (d.tag) {
    case T_ANY: return true;
    case T_INT:
        if (k == A_INT) { *out = wi(any_int(w)); return true; }
        if (k == A_BOOL) { *out = wi(w.u == anyw::true_ ? 1 : 0); return true; }
        return false;
    case T_FLOAT:
        if (k == A_FLOAT) { *out = wf(any_float(w)); return true; }
        if (k == A_INT) { *out = wf(static_cast<double>(any_int(w))); return true; }
        if (k == A_BOOL) { *out = wf(w.u == anyw::true_ ? 1.0 : 0.0); return true; }
        return false;
    case T_BOOL:
        if (k == A_BOOL) { *out = wi(w.u == anyw::true_ ? 1 : 0); return true; }
        return false;
    case T_NONE: return k == A_NONE;
    case T_OPT: return k == A_NONE || dyn_to(w, im, d.a, out);
    case T_STR: return k == A_OBJ && w.p->type == &StrObject::gc_type;
    case T_LIST: {
        if (k != A_OBJ || !is_list_object(w.p))
            return false;
        const snakehead::gc::Type* want = list_storage(im, d.a);
        if (w.p->type == want)
            return true;
        if (want == nullptr)
            return false;
        // a list of other storage (a list[Any] where a list[int] is expected): a copy, each
        // element converted
        const ListKind kind = im->types[d.a].tag == T_INT ? K_I : im->types[d.a].tag == T_FLOAT ? K_F
                             : im->types[d.a].tag == T_BOOL ? K_B : K_R;
        Object* src = any_list_of(w.p);
        Object* l = new_list(kind);
        const std::int64_t n = list_size(src);
        for (std::int64_t i = 0; i < n; i++) {
            Word x;
            if (!dyn_to(list_get(src, i), im, d.a, &x))
                return false;
            list_append(l, x);
        }
        *out = wp(l);
        return true;
    }
    case T_DICT: {
        if (im->types[d.a].tag != T_STR || im->types[d.b].tag != T_ANY)
            return false;
        if (k == A_OBJ && is_dict_s(w.p))
            return true;
        if (!is_dict_a(w))
            return false;
        // a dict of dynamic code where a dict[str, Any] is expected: a copy, its keys strs
        dict<str, Word> out_d;
        for (auto [key, x] : dict_a(w).items()) {
            if (any_kind(key.w) != A_OBJ || key.w.p->type != &StrObject::gc_type)
                return false;
            out_d.set(as_str(key.w), x);
        }
        *out = wp(out_d.object());
        return true;
    }
    case T_CLASS: return k == A_OBJ && is_instance(w.p, im->classrefs[d.a].desc);
    case T_EXC: return k == A_OBJ && is_instance(w.p, &BaseException::descriptor);
    case T_FUNC: return k == A_OBJ && w.p->type == &fn_class_gctype();
    case T_GEN: return k == A_OBJ && w.p->type == &gen_class_gctype();
    case T_TUPLE: {   // a tuple of Anys of the same length: each field converted, a copy
        if (k != A_OBJ || !is_tuple_object(w.p) || tuple_size(w.p) != static_cast<std::int64_t>(d.items.size()))
            return false;
        Object* o = new_tuple(static_cast<std::uint32_t>(d.items.size()));
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!dyn_to(fields_of(w.p)[i], im, d.items[i], &fields_of(o)[i]))
                return false;
        *out = wp(o);
        return true;
    }
    default: return false;
    }
}

Word dyn_convert(Word w, const Image* im, std::uint32_t t, const char* where)
{
    Word out;
    if (!dyn_to(w, im, t, &out)) {
        const std::string expected = type_text(im, t);
        snakehead::detail::narrowed_type_fault(snakehead::detail::NarrowForm::narrowed, where, expected.c_str(), nullptr, 0,
                                               any_type_name(w));
    }
    return out;
}

// an object of a script class (not an exception's built-in class, a function or a generator)
const VClass* script_class(Word w)
{
    if (any_kind(w) != A_OBJ || w.p->type->trace != trace_vobj || is_tuple_object(w.p))
        return nullptr;
    return class_of(w.p);
}

// the method `name` of class c or of a base
const Func* find_method(const VClass* c, std::string_view name)
{
    while (c != nullptr) {
        for (const auto& [n, f] : c->methods)
            if (n == name)
                return f;
        const Descriptor* b = c->desc.base;
        c = b != nullptr && b->type != nullptr && b->type->trace == trace_vobj ? reinterpret_cast<const VClass*>(b) : nullptr;
    }
    return nullptr;
}

int field_of(const VClass* c, std::string_view name)
{
    for (std::size_t i = 0; i < c->fields.size(); i++)
        if (c->fields[i] == name)
            return static_cast<int>(i);
    return -1;
}

// f(args...) from dynamic code: each argument (from the first, after `skip` passed as they are)
// converted to its parameter's type, the result boxed by f's return type
Word dyn_call(const Func* f, Word* args, std::uint32_t n, std::uint32_t skip)
{
    if (n != f->nparams)
        throw_text<TypeError>(f->shown + "() takes " + std::to_string(f->nparams - skip) + " positional argument"
                              + (f->nparams - skip == 1 ? "" : "s") + " but " + std::to_string(n - skip)
                              + (n - skip == 1 ? " was" : " were") + " given");
    for (std::uint32_t i = skip; i < n; i++) {
        const std::uint32_t t = i < f->ptypes.size() ? f->ptypes[i] : 0;
        if (t == 0)
            throw_text<TypeError>(f->shown + "() has a parameter dynamic code cannot pass");
        args[i] = dyn_convert(args[i], f->image, t - 1, nullptr);
    }
    const Word r = call_function(f, args, n);
    return f->rtype == 0 ? r : box_as(r, f->image, f->rtype - 1);
}

// a function value (a FnObj) called from dynamic code
Word dyn_call_value(Word fn, Word* args, std::uint32_t n)
{
    auto* o = static_cast<FnObj*>(fn.p);
    const Func* f = o->fn;
    if (o->ncap != 0 || o->self_ != nullptr) {
        // a closure or a bound method: its own arguments converted, then call_value
        const std::uint32_t skip = o->self_ != nullptr ? 1 : 0;
        if (n + skip != f->nparams)
            throw_text<TypeError>(f->shown + "() takes " + std::to_string(f->nparams - skip) + " positional arguments but "
                                  + std::to_string(n) + " were given");
        for (std::uint32_t i = 0; i < n; i++) {
            const std::uint32_t t = skip + i < f->ptypes.size() ? f->ptypes[skip + i] : 0;
            if (t == 0)
                throw_text<TypeError>(f->shown + "() has a parameter dynamic code cannot pass");
            args[i] = dyn_convert(args[i], f->image, t - 1, nullptr);
        }
        const Word r = call_value(fn, args, n);
        return f->rtype == 0 ? r : box_as(r, f->image, f->rtype - 1);
    }
    return dyn_call(f, args, n, 0);
}

// a dunder method of an object's class, called with the other operands, or false
bool dunder(Word self, const char* name, Word* rest, std::uint32_t n, Word* out)
{
    const VClass* c = script_class(self);
    if (c == nullptr)
        return false;
    const Func* f = find_method(c, name);
    if (f == nullptr)
        return false;
    Word args[4];
    args[0] = self;
    for (std::uint32_t i = 0; i < n; i++)
        args[1 + i] = rest[i];
    *out = dyn_call(f, args, n + 1, 1);
    return true;
}

const char* binary_dunder(DOp op, bool reflected)
{
    static const char* const names[] = {"add", "sub", "mul", "matmul", "truediv", "floordiv", "mod", "pow",
                                        "lshift", "rshift", "and", "or", "xor"};
    static char buf[24];
    std::snprintf(buf, sizeof buf, "__%s%s__", reflected ? "r" : "", names[static_cast<int>(op)]);
    return buf;
}

// a list[Any] of the values (a typed list's boxed)
Object* any_list_of(Object* o)
{
    if (o->type == &ListObject<Word>::gc_type)
        return o;
    list<Word> out;
    const std::int64_t n = list_size(o);
    for (std::int64_t i = 0; i < n; i++)
        out.append(any_of_element(o, i));
    return out.object();
}

std::int64_t index_of(Word key)
{
    const AnyKind k = any_kind(key);
    if (k == A_INT)
        return any_int(key);
    if (k == A_BOOL)
        return key.u == anyw::true_ ? 1 : 0;
    throw_text<TypeError>(std::string("list indices must be integers or slices, not ") + any_type_name(key));
}

bool is_tuple_w(Word w) { return any_kind(w) == A_OBJ && is_tuple_object(w.p); }

// a tuple of Anys of a list's elements, and back
Word tuple_of_list(Object* l)
{
    const std::int64_t n = list_size(l);
    Object* o = new_tuple(static_cast<std::uint32_t>(n));
    for (std::int64_t i = 0; i < n; i++)
        fields_of(o)[i] = any_of_element(l, i);
    return wp(o);
}

Object* list_of_tuple(Object* t)
{
    list<Word> l;
    const std::int64_t n = tuple_size(t);
    for (std::int64_t i = 0; i < n; i++)
        l.append(fields_of(t)[i]);
    return l.object();
}

bool dyn_compare(DOp op, Word a, Word b);

// < <= > >= of two lists or two tuples: by their first unequal elements, else their lengths
bool seq_compare(DOp op, Object* a, Object* b)
{
    auto size = [](Object* o) { return is_tuple_object(o) ? tuple_size(o) : list_size(o); };
    auto at = [](Object* o, std::int64_t i) { return is_tuple_object(o) ? fields_of(o)[i] : any_of_element(o, i); };
    const std::int64_t n = size(a), m = size(b);
    for (std::int64_t i = 0; i < n && i < m; i++) {
        const Word x = at(a, i), y = at(b, i);
        if (!any_equal(x, y))
            return dyn_compare(op, x, y);
    }
    switch (op) {
    case DOp::Lt: return n < m;
    case DOp::Le: return n <= m;
    case DOp::Gt: return n > m;
    default: return n >= m;
    }
}

Word dyn_binary(DOp op, Word a, Word b)
{
    if (op == DOp::Mod && any_kind(a) == A_OBJ && a.p->type == &StrObject::gc_type) {
        // fmt % args: a tuple's values, or the one value
        const bool tup = is_tuple_w(b);
        const std::size_t n = tup ? static_cast<std::size_t>(tuple_size(b.p)) : 1;
        auto item = [&](std::size_t i) { return tup ? fields_of(b.p)[i] : b; };
        return of_str(snakehead::dyn::percent(as_str(a).view(), n, [&](std::size_t i) { return to_any(item(i)); },
                                              [&](std::size_t i, bool r) { return any_text(item(i), !r); }));
    }
    snakehead::Any x = to_any(a), y = to_any(b), r;
    if (snakehead::dyn::binary(op, x, y, r))
        return from_any(r);
    Word out;
    if (dunder(a, binary_dunder(op, false), &b, 1, &out) || dunder(b, binary_dunder(op, true), &a, 1, &out))
        return out;
    const bool la = any_kind(a) == A_OBJ && is_list_object(a.p), lb = any_kind(b) == A_OBJ && is_list_object(b.p);
    if (op == DOp::Add && la && lb) {
        list<Word> l;
        list_each(any_list_of(a.p), [&](Word w) { l.append(w); });
        list_each(any_list_of(b.p), [&](Word w) { l.append(w); });
        return wp(l.object());
    }
    if (op == DOp::Add && la)
        throw_text<TypeError>(std::string("can only concatenate list (not \"") + any_type_name(b) + "\") to list");
    const bool ta = is_tuple_w(a), tb = is_tuple_w(b);
    if (op == DOp::Add && ta && tb) {
        const std::int64_t n = tuple_size(a.p), m = tuple_size(b.p);
        Object* o = new_tuple(static_cast<std::uint32_t>(n + m));
        for (std::int64_t i = 0; i < n; i++)
            fields_of(o)[i] = fields_of(a.p)[i];
        for (std::int64_t i = 0; i < m; i++)
            fields_of(o)[n + i] = fields_of(b.p)[i];
        return wp(o);
    }
    if (op == DOp::Add && ta)
        throw_text<TypeError>(std::string("can only concatenate tuple (not \"") + any_type_name(b) + "\") to tuple");
    if (op == DOp::Mul && (ta || tb)) {
        const Word t = ta ? a : b;
        const Word times = dyn_binary(DOp::Mul, wp(list_of_tuple(t.p)), ta ? b : a);
        return tuple_of_list(times.p);
    }
    if (op == DOp::Mul && (la || lb)) {
        const Word l = la ? a : b, k = la ? b : a;
        const AnyKind kk = any_kind(k);
        if (kk == A_INT || kk == A_BOOL) {
            list<Word> out_l;
            const std::int64_t times = index_of(k);
            Object* src = any_list_of(l.p);
            for (std::int64_t t = 0; t < times; t++)
                list_each(src, [&](Word w) { out_l.append(w); });
            return wp(out_l.object());
        }
        throw_text<TypeError>(std::string("can't multiply sequence by non-int of type '") + any_type_name(k) + "'");
    }
    snakehead::dyn::binary_error(op, x, y);
}

bool dyn_compare(DOp op, Word a, Word b)
{
    if (op == DOp::Is || op == DOp::IsNot)
        return (a.u == b.u) == (op == DOp::Is);
    snakehead::Any x = to_any(a), y = to_any(b);
    bool r = false;
    if (snakehead::dyn::compare(op, x, y, r))
        return r;
    static const char* const names[] = {"__eq__", "__ne__", "__lt__", "__le__", "__gt__", "__ge__"};
    static const char* const swapped[] = {"__eq__", "__ne__", "__gt__", "__ge__", "__lt__", "__le__"};
    const int i = static_cast<int>(op) - static_cast<int>(DOp::Eq);
    Word out;
    if (dunder(a, names[i], &b, 1, &out) || dunder(b, swapped[i], &a, 1, &out))
        return any_truth(out);
    if (op == DOp::Eq || op == DOp::Ne)
        return any_equal(a, b) == (op == DOp::Eq);
    if (any_kind(a) == A_OBJ && any_kind(b) == A_OBJ
        && ((is_list_object(a.p) && is_list_object(b.p)) || (is_tuple_object(a.p) && is_tuple_object(b.p))))
        return seq_compare(op, a.p, b.p);
    snakehead::dyn::compare_error(op, x, y);
}

bool dyn_contains(Word c, Word x)
{
    snakehead::Any cc = to_any(c), xx = to_any(x);
    bool r = false;
    if (snakehead::dyn::contains(cc, xx, r))
        return r;
    if (is_range(c)) {
        const auto* r = static_cast<const DynIter*>(c.p);
        if (any_kind(x) != A_INT && any_kind(x) != A_BOOL) {
            const Word l = dyn_aslist(c);
            return dyn_contains(l, x);
        }
        const std::int64_t v = index_of(x), d = v - r->index;
        const std::int64_t n = range_len(r);
        return n > 0 && d % r->step == 0 && d / r->step >= 0 && d / r->step < n;
    }
    if (is_tuple_w(c)) {
        for (std::int64_t i = 0; i < tuple_size(c.p); i++)
            if (dyn_compare(DOp::Eq, fields_of(c.p)[i], x))
                return true;
        return false;
    }
    if (any_kind(c) == A_OBJ && is_list_object(c.p)) {
        bool found = false;
        Object* l = any_list_of(c.p);
        list_each(l, [&](Word w) { if (!found && dyn_compare(DOp::Eq, w, x)) found = true; });
        return found;
    }
    if (is_dict_a(c))
        return dict_a(c).contains(AnyKey{x});
    if (any_kind(c) == A_OBJ && is_dict_s(c.p)) {
        if (any_kind(x) != A_OBJ || x.p->type != &StrObject::gc_type)
            return false;
        return dict<str, Word>::of_object(static_cast<VDictS*>(c.p)).contains(as_str(x));
    }
    Word out;
    if (dunder(c, "__contains__", &x, 1, &out))
        return any_truth(out);
    snakehead::dyn::not_container(cc);
}

Word dyn_getitem(Word v, Word key)
{
    snakehead::Any vv = to_any(v), kk = to_any(key), r;
    if (snakehead::dyn::getitem(vv, kk, r))
        return from_any(r);
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        std::int64_t i = index_of(key);
        const std::int64_t n = list_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            throw_text<IndexError>("list index out of range");
        return any_of_element(v.p, i);
    }
    if (is_range(v)) {
        const auto* r = static_cast<const DynIter*>(v.p);
        if (any_kind(key) != A_INT && any_kind(key) != A_BOOL)
            throw_text<TypeError>(std::string("range indices must be integers or slices, not ") + any_type_name(key));
        std::int64_t i = index_of(key);
        const std::int64_t n = range_len(r);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            throw_text<IndexError>("range object index out of range");
        return box_int(r->index + i * r->step);
    }
    if (is_tuple_w(v)) {
        if (any_kind(key) != A_INT && any_kind(key) != A_BOOL)
            throw_text<TypeError>(std::string("tuple indices must be integers or slices, not ") + any_type_name(key));
        std::int64_t i = index_of(key);
        const std::int64_t n = tuple_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            throw_text<IndexError>("tuple index out of range");
        return fields_of(v.p)[i];
    }
    if (is_dict_a(v))
        return dict_a(v)[AnyKey{key}];
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            throw_key(key);
        return dict<str, Word>::of_object(static_cast<VDictS*>(v.p))[as_str(key)];
    }
    Word out;
    if (dunder(v, "__getitem__", &key, 1, &out))
        return out;
    snakehead::dyn::not_subscriptable(vv);
}

void dyn_setitem(Word v, Word key, Word x)
{
    if (any_kind(v) == A_OBJ && v.p->type == &ListObject<Word>::gc_type) {
        std::int64_t i = index_of(key);
        auto l = list_at<Word>(v.p);
        const std::int64_t n = l.size().value();
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            throw_text<IndexError>("list assignment index out of range");
        l.store(Int(i)) = x;
        return;
    }
    if (is_dict_a(v)) {
        dict_a(v).set(AnyKey{key}, x);
        return;
    }
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            throw_text<TypeError>(std::string("a dict[str, Any] takes str keys, not ") + any_type_name(key));
        dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).set(as_str(key), x);
        return;
    }
    Word rest[2] = {key, x}, out;
    if (dunder(v, "__setitem__", rest, 2, &out))
        return;
    snakehead::dyn::no_item_assignment(to_any(v));
}

// v[lo:hi:st] and its assignment and deletion: lists and strs, the bounds None or ints
snakehead::Bound slice_bound(Word w)
{
    const AnyKind k = any_kind(w);
    if (k == A_NONE)
        return nullptr;
    if (k != A_INT && k != A_BOOL)
        throw_text<TypeError>("slice indices must be integers or None or have an __index__ method");
    return snakehead::Bound(index_of(w));
}

Int slice_step(Word w)
{
    const Int st(any_kind(w) == A_NONE ? 1 : slice_bound(w).value);
    if (st.value() == 0)
        throw_text<ValueError>("slice step cannot be zero");
    return st;
}

Word dyn_getslice(Word v, Word lo, Word hi, Word st)
{
    const Int step = slice_step(st);
    const snakehead::Bound a = slice_bound(lo), b = slice_bound(hi);
    if (any_kind(v) == A_OBJ && v.p->type == &StrObject::gc_type)
        return of_str(as_str(v).slice(a, b, step));
    if (any_kind(v) == A_OBJ && is_list_object(v.p))
        return visit_list(v.p, [&](auto l) { return wp(l.slice(a, b, step).object()); });
    if (is_tuple_w(v))
        return tuple_of_list(list_at<Word>(list_of_tuple(v.p)).slice(a, b, step).object());
    snakehead::dyn::not_subscriptable(to_any(v));
}

void dyn_setslice(Word v, Word lo, Word hi, Word st, Word x)
{
    if (any_kind(v) == A_OBJ && v.p->type == &ListObject<Word>::gc_type) {
        const Int step = slice_step(st);
        const snakehead::Bound a = slice_bound(lo), b = slice_bound(hi);
        Object* items = dyn_aslist(x).p;   // any iterable, as CPython takes it
        list_at<Word>(v.p).set_slice(a, b, step, list_at<Word>(items));
        return;
    }
    if (any_kind(v) == A_OBJ && v.p->type == &StrObject::gc_type)
        snakehead::dyn::no_item_assignment(to_any(v));
    throw_text<TypeError>(std::string("'") + any_type_name(v) + "' object does not support slice assignment");
}

void dyn_delitem(Word v, Word key)
{
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        std::int64_t i = index_of(key);
        const std::int64_t n = list_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            throw_text<IndexError>("list assignment index out of range");
        visit_list(v.p, [&](auto l) { l.erase(Int(i)); });
        return;
    }
    if (is_dict_a(v)) {
        dict_a(v).pop(AnyKey{key});
        return;
    }
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            throw_key(key);
        dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).pop(as_str(key));
        return;
    }
    Word out;
    if (dunder(v, "__delitem__", &key, 1, &out))
        return;
    throw_text<TypeError>(std::string("'") + any_type_name(v) + "' object doesn't support item deletion");
}

void dyn_delslice(Word v, Word lo, Word hi, Word st)
{
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        const Int step = slice_step(st);
        const snakehead::Bound a = slice_bound(lo), b = slice_bound(hi);
        visit_list(v.p, [&](auto l) { l.erase_slice(a, b, step); });
        return;
    }
    throw_text<TypeError>(std::string("'") + any_type_name(v) + "' object doesn't support item deletion");
}

std::int64_t dyn_len(Word v)
{
    snakehead::Any vv = to_any(v), r;
    if (snakehead::dyn::unary(DOp::Len, vv, r))
        return r.int_value();
    if (any_kind(v) == A_OBJ && is_list_object(v.p))
        return list_size(v.p);
    if (is_tuple_w(v))
        return tuple_size(v.p);
    if (is_range(v))
        return range_len(static_cast<const DynIter*>(v.p));
    if (any_kind(v) == A_OBJ && is_dict_s(v.p))
        return dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).size().value();
    if (is_dict_a(v))
        return dict_a(v).size().value();
    Word out;
    if (dunder(v, "__len__", nullptr, 0, &out))
        return index_of(out);
    throw_text<TypeError>(std::string("object of type '") + any_type_name(v) + "' has no len()");
}

std::string_view const_name(const Image* im, std::uint32_t name)
{
    return name == 0 ? std::string_view() : as_str(im->consts[name - 1]).view();
}

// a class attribute of dynamic code (class C: x = 1), of c or a base: the module global
// mod._dyncls_C__x the compiler made of it
Word* class_attr(const VClass* c, std::string_view name)
{
    while (c != nullptr) {
        const std::size_t dot = c->link.rfind('.');
        if (dot != std::string::npos) {
            const std::string g = c->link.substr(0, dot) + "._dyncls_" + c->link.substr(dot + 1) + "__" + std::string(name);
            if (Word* slot = find_named(linker.globals, g))
                return slot;
        }
        const Descriptor* b = c->desc.base;
        c = b != nullptr && b->type != nullptr && b->type->trace == trace_vobj ? reinterpret_cast<const VClass*>(b) : nullptr;
    }
    return nullptr;
}

// v.name where it exists (getattr with a default, hasattr): an object's field, method or class
// attribute, or a method of a str, list or dict
bool try_getattr(Word v, std::string_view name, Word* out)
{
    if (const VClass* c = script_class(v)) {
        const int i = field_of(c, name);
        if (i >= 0) {
            *out = box_as(fields_of(v.p)[i], c->image, c->field_types[static_cast<std::size_t>(i)]);
            return true;
        }
        if (const Func* f = find_method(c, name)) {
            *out = wp(new_fn(f, v.p, 0));
            return true;
        }
        if (Word* slot = class_attr(c, name)) {
            *out = *slot;
            return true;
        }
        return false;
    }
    return false;
}

Word dyn_getattr(Word v, std::string_view name)
{
    if (const VClass* c = script_class(v)) {
        const int i = field_of(c, name);
        if (i >= 0)
            return box_as(fields_of(v.p)[i], c->image, c->field_types[static_cast<std::size_t>(i)]);
        if (const Func* f = find_method(c, name))
            return wp(new_fn(f, v.p, 0));
        if (Word* slot = class_attr(c, name))
            return *slot;
    }
    snakehead::dyn::attribute_error(to_any(v), name);
}

void dyn_setattr(Word v, std::string_view name, Word x)
{
    if (const VClass* c = script_class(v)) {
        const int i = field_of(c, name);
        if (i >= 0) {
            const std::string where = "field '" + std::string(name) + "' of '" + c->name + "'";
            fields_of(v.p)[i] = dyn_convert(x, c->image, c->field_types[static_cast<std::size_t>(i)], where.c_str());
            return;
        }
    }
    snakehead::dyn::attribute_error(to_any(v), name);
}

// The result kinds of the natives callmethod reaches on a str: 'i' an int, 'b' a bool, 'l' a
// list (of strs), else a str
char str_native_result(std::string_view name)
{
    if (name == "find" || name == "count")
        return 'i';
    if (name == "startswith" || name == "endswith" || name == "isdigit" || name == "isalpha" || name == "isspace"
        || name == "isupper" || name == "islower")
        return 'b';
    if (name == "split")
        return 'l';
    return 's';
}

Image::Native find_native(std::string_view qualified)
{
    for (const NativeEntry& e : native_table)
        if (qualified == e.name)
            return e.fn;
    return nullptr;
}

// an Any word as a native's argument: an int, float or bool raw, a reference as it is
Word raw_arg(Word w)
{
    switch (any_kind(w)) {
    case A_INT: return wi(any_int(w));
    case A_FLOAT: return wf(any_float(w));
    case A_BOOL: return wi(w.u == anyw::true_ ? 1 : 0);
    default: return w;
    }
}

[[noreturn]] void no_method(Word v, std::string_view name)
{
    snakehead::dyn::attribute_error(to_any(v), name);
}

// v.name(args...) of dynamic code; args[0] is v
void dyn_sort(Object* xs, Word key, bool reverse);
Word dyn_unpack(Word v, std::string_view count);

// v.name(args...): spec is the method's name, then "/" and the keyword arguments' names when
// there are any (their values last in args)
Word dyn_callmethod(Word* args, std::uint32_t n, std::string_view spec)
{
    std::string_view name = spec, kwtext;
    if (const auto slash = spec.find('/'); slash != std::string_view::npos) {
        name = spec.substr(0, slash);
        kwtext = spec.substr(slash + 1);
    }
    std::vector<std::string_view> kws;
    while (!kwtext.empty()) {
        const auto comma = kwtext.find(',');
        kws.push_back(kwtext.substr(0, comma));
        kwtext = comma == std::string_view::npos ? std::string_view() : kwtext.substr(comma + 1);
    }
    const Word v = args[0];
    if (!kws.empty()) {
        // list.sort(key=, reverse=), the one method with keyword arguments here yet
        if (name == "sort" && any_kind(v) == A_OBJ && v.p->type == &ListObject<Word>::gc_type
            && n == 1 + kws.size()) {
            Word key = wp(nullptr), reverse = box_bool(false);
            for (std::size_t i = 0; i < kws.size(); i++) {
                if (kws[i] == "key")
                    key = args[1 + i];
                else if (kws[i] == "reverse")
                    reverse = args[1 + i];
                else
                    throw_text<TypeError>("sort() got an unexpected keyword argument '" + std::string(kws[i]) + "'");
            }
            dyn_sort(v.p, key, any_truth(reverse));
            return wp(nullptr);
        }
        throw_text<TypeError>(std::string(any_type_name(v)) + "." + std::string(name)
                              + "() with keyword arguments is not supported by Snakehead's dynamic code yet");
    }
    if (const VClass* c = script_class(v)) {
        if (const Func* f = find_method(c, name))
            return dyn_call(f, args, n, 1);
        const int i = field_of(c, name);
        if (i >= 0) {   // a field holding a function
            const Word fn = box_as(fields_of(v.p)[i], c->image, c->field_types[static_cast<std::size_t>(i)]);
            if (any_kind(fn) == A_OBJ && fn.p->type == &fn_class_gctype())
                return dyn_call_value(fn, args + 1, n - 1);
            snakehead::dyn::not_callable(to_any(fn));
        }
        no_method(v, name);
    }
    if (any_kind(v) != A_OBJ)
        no_method(v, name);
    if (is_tuple_object(v.p)) {   // count and index
        if (name != "count" && name != "index")
            no_method(v, name);
        if (n != 2)
            throw_text<TypeError>("tuple." + std::string(name) + "() takes exactly one argument");
        std::int64_t count = 0;
        for (std::int64_t i = 0; i < tuple_size(v.p); i++)
            if (dyn_compare(DOp::Eq, fields_of(v.p)[i], args[1])) {
                if (name == "index")
                    return box_int(i);
                count++;
            }
        if (name == "count")
            return box_int(count);
        throw_text<ValueError>("tuple.index(x): x not in tuple");
    }
    Word raw[8];
    if (n > 8)
        throw_text<TypeError>("too many arguments to a method of dynamic code");
    for (std::uint32_t i = 0; i < n; i++)
        raw[i] = raw_arg(args[i]);
    Word out;
    out.u = 0;
    if (v.p->type == &StrObject::gc_type) {
        const std::string q = "str." + std::string(name);
        const Image::Native fn = find_native(q);
        if (fn == nullptr || name == "chars")
            no_method(v, name);
        call_native(fn, raw, n, &out);
        switch (str_native_result(name)) {
        case 'i': return box_int(out.i);
        case 'b': return box_bool(out.i != 0);
        case 'l': return wp(any_list_of(out.p));
        default: return out;
        }
    }
    if (v.p->type == &ListObject<Word>::gc_type) {
        auto l = list_at<Word>(v.p);
        if (name == "append" && n == 2) {
            l.append(args[1]);
            return out;
        }
        if (name == "index" || name == "count" || name == "remove") {
            if (n != 2)
                throw_text<TypeError>("list." + std::string(name) + "() takes exactly one argument");
            const std::int64_t size = l.size().value();
            std::int64_t count = 0;
            for (std::int64_t i = 0; i < size; i++) {
                if (dyn_compare(DOp::Eq, l.unchecked(i), args[1])) {
                    if (name == "index")
                        return box_int(i);
                    if (name == "remove") {
                        (void)l.pop(Int(i));
                        return out;
                    }
                    count++;
                }
            }
            if (name == "count")
                return box_int(count);
            throw_text<ValueError>(name == "index" ? "list.index(x): x not in list" : "list.remove(x): x not in list");
        }
        if (name == "sort" && n == 1) {   // a stable merge sort by <, CPython's order
            dyn_sort(v.p, wp(nullptr), false);
            return out;
        }
        if (name == "insert" && n == 3) {
            raw[2] = args[2];
            call_native(find_native("list.insert"), raw, n, &out);
            return wp(nullptr);
        }
        if (name == "extend" && n == 2) {
            Object* src = dyn_aslist(args[1]).p;   // any iterable
            const std::int64_t m = list_size(src);
            for (std::int64_t i = 0; i < m; i++)
                l.append(list_get(src, i));
            return out;
        }
        if (name == "pop" || name == "reverse" || name == "clear" || name == "copy") {
            call_native(find_native("list." + std::string(name)), raw, n, &out);
            return name == "pop" ? out : name == "copy" ? out : wp(nullptr);
        }
        no_method(v, name);
    }
    if (is_dict_a(v)) {
        auto d = dict_a(v);
        if (name == "get" && (n == 2 || n == 3)) {
            Word* x = d.find(AnyKey{args[1]});
            return x != nullptr ? *x : (n == 3 ? args[2] : wp(nullptr));
        }
        if (name == "pop" && (n == 2 || n == 3))
            return n == 3 ? d.pop(AnyKey{args[1]}, args[2]) : d.pop(AnyKey{args[1]});
        if (name == "setdefault" && (n == 2 || n == 3))
            return d.setdefault(AnyKey{args[1]}, n == 3 ? args[2] : wp(nullptr));
        if (name == "keys" && n == 1)
            return dict_a_list(v, 0);
        if (name == "values" && n == 1)
            return dict_a_list(v, 1);
        if (name == "items" && n == 1)
            return dict_a_list(v, 2);
        if (name == "clear" && n == 1) {
            d.clear();
            return wp(nullptr);
        }
        if (name == "copy" && n == 1)
            return wp(d.copy().object());
        if (name == "update" && n == 2) {   // another dict, or (key, value) pairs
            const Word other = args[1];
            Object* pairs = is_dict_a(other) ? dict_a_list(other, 2).p
                          : any_kind(other) == A_OBJ && is_dict_s(other.p) ? nullptr : dyn_aslist(other).p;
            if (pairs == nullptr) {
                for (auto [k, x] : dict<str, Word>::of_object(static_cast<VDictS*>(other.p)).items())
                    d.set(AnyKey{of_str(k)}, x);
            } else {
                for (std::int64_t i = 0; i < list_size(pairs); i++) {
                    const Word kv = dyn_unpack(any_of_element(pairs, i), "2");
                    d.set(AnyKey{fields_of(kv.p)[0]}, fields_of(kv.p)[1]);
                }
            }
            return wp(nullptr);
        }
        if (name == "popitem" && n == 1) {
            if (d.size().value() == 0)
                throw_text<KeyError>("'popitem(): dictionary is empty'");
            const Word items = dict_a_list(v, 2);
            const Word last = any_of_element(items.p, list_size(items.p) - 1);
            d.pop(AnyKey{fields_of(last.p)[0]});
            return last;
        }
        no_method(v, name);
    }
    if (is_dict_s(v.p)) {
        auto d = dict<str, Word>::of_object(static_cast<VDictS*>(v.p));
        auto key_of = [&](Word k) {
            if (any_kind(k) != A_OBJ || k.p->type != &StrObject::gc_type)
                throw_text<TypeError>(std::string("a dict of dynamic code takes str keys (Snakehead), not ") + any_type_name(k));
            return as_str(k);
        };
        if (name == "get" && (n == 2 || n == 3)) {
            if (any_kind(args[1]) != A_OBJ || args[1].p->type != &StrObject::gc_type)
                return n == 3 ? args[2] : wp(nullptr);
            Word* x = d.find(as_str(args[1]));
            return x != nullptr ? *x : (n == 3 ? args[2] : wp(nullptr));
        }
        if (name == "pop" && (n == 2 || n == 3))
            return n == 3 ? d.pop(key_of(args[1]), args[2]) : d.pop(key_of(args[1]));
        if (name == "setdefault" && (n == 2 || n == 3))
            return d.setdefault(key_of(args[1]), n == 3 ? args[2] : wp(nullptr));
        if ((name == "keys" || name == "values") && n == 1) {
            list<Word> out_l;
            if (name == "keys")
                for (const str& k : d.keys())
                    out_l.append(of_str(k));
            else
                for (const Word& x : d.values())
                    out_l.append(x);
            return wp(out_l.object());
        }
        if (name == "items" && n == 1) {   // a list of (key, value) tuples
            list<Word> out_l;
            for (auto [k, x] : d.items()) {
                Object* t = new_tuple(2);
                fields_of(t)[0] = of_str(k);
                fields_of(t)[1] = x;
                out_l.append(wp(t));
            }
            return wp(out_l.object());
        }
        if (name == "clear" && n == 1) {
            d.clear();
            return out;
        }
        if (name == "copy" && n == 1)
            return wp(d.copy().object());
        no_method(v, name);
    }
    if (v.p->type == &fn_class_gctype())
        no_method(v, name);
    no_method(v, name);
}

// The next value of generator g, boxed by what it yields: false when it finished. It runs in a
// nested dispatch loop, as call_function runs a function.
Word execute(int stop);
bool gen_next(GenObj* g, Word* out)
{
    if (g->state == G_FINISHED)
        return false;
    if (g->state == G_RUNNING) {
        snakehead::detail::already_executing();
        snakehead::raise_onward();
    }
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    if (nframes >= SNAKEHEAD_VM_FRAMES || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS) {
        raise_recursion();
        snakehead::raise_onward();
    }
    std::memcpy(static_cast<void*>(base), g->regs(), g->nregs * sizeof(Word));
    if (g->state == G_SUSPENDED && g->send_reg != 0xffff)
        base[g->send_reg].u = 0;   // x = yield v: None, as next() sends
    if (base + g->nregs > regs_used)
        regs_used = base + g->nregs;
    g->state = G_RUNNING;
    const int stop = nframes;
    frames[nframes++] = Frame{g->fn, g->fn->code + g->pc, base, 0, M_NEXT, g};
    const Word v = execute(stop);
    if (raised())
        snakehead::raise_onward();
    if (g->state == G_FINISHED)
        return false;
    *out = g->fn->ytype == 0 ? v : box_as(v, g->fn->image, g->fn->ytype - 1);
    return true;
}

bool is_gen(Word w) { return any_kind(w) == A_OBJ && w.p->type == &gen_class_gctype(); }

// for x in v of dynamic code: a DynIter, which RESUME steps (vm.cpp): a list walked by index
// as it is now (as CPython walks it), a snapshot of a str's characters or a dict's keys, or a
// generator, resumed one value at a time
Word dyn_aslist(Word v);
Word new_dyniter(Word src, DynIterKind kind, std::int64_t index)
{
    return wp(new_dyniter_of(dyniter_class, "iterator", src, kind, index));
}

// iter(v): an iterator is itself
Word dyn_iter(Word v)
{
    if (is_dyniter(v))
        return v;
    if (is_range(v)) {
        const auto* r = static_cast<const DynIter*>(v.p);
        DynIter* it = new_dyniter_of(dyniter_class, "iterator", wp(nullptr), DI_RANGE, r->index);
        it->stop = r->stop;
        it->step = r->step;
        return wp(it);
    }
    if (is_gen(v))
        return new_dyniter(v, DI_GEN, 0);
    return new_dyniter(any_kind(v) == A_OBJ && is_list_object(v.p) ? v : dyn_aslist(v), DI_SEQ, 0);
}

// the next value of an iterator: false at its end
bool dyn_step(DynIter* it, Word* out)
{
    switch (it->kind) {
    case DI_SEQ:
        if (it->index >= list_size(it->src.p))
            return false;
        *out = any_of_element(it->src.p, it->index++);
        return true;
    case DI_GEN: return gen_next(static_cast<GenObj*>(static_cast<Object*>(it->src.p)), out);
    case DI_RANGE:
        if (it->step > 0 ? it->index >= it->stop : it->index <= it->stop)
            return false;
        *out = box_int(it->index);
        it->index += it->step;
        return true;
    case DI_ENUM: {
        Word x;
        if (!dyn_step(static_cast<DynIter*>(it->src.p), &x))
            return false;
        Object* t = new_tuple(2);
        fields_of(t)[0] = box_int(it->index++);
        fields_of(t)[1] = x;
        *out = wp(t);
        return true;
    }
    case DI_ZIP: {
        if (it->index < 0)   // one of them ended
            return false;
        const std::int64_t n = tuple_size(it->src.p);
        Object* t = new_tuple(static_cast<std::uint32_t>(n));
        for (std::int64_t i = 0; i < n; i++)
            if (!dyn_step(static_cast<DynIter*>(fields_of(it->src.p)[i].p), &fields_of(t)[i])) {
                it->index = -1;
                return false;
            }
        *out = wp(t);
        return true;
    }
    }
    return false;
}

// the list a for loop of dynamic code walked before DynIter, and list(x)
Word dyn_aslist(Word v)
{
    const AnyKind k = any_kind(v);
    if (k == A_OBJ && is_list_object(v.p))
        return wp(any_list_of(v.p));
    if (is_tuple_w(v))
        return wp(list_of_tuple(v.p));
    if (k == A_OBJ && v.p->type == &StrObject::gc_type) {
        list<Word> out;
        const str s = as_str(v);
        const std::int64_t n = s.size().value();
        for (std::int64_t i = 0; i < n; i++)
            out.append(of_str(s[Int(i)]));
        return wp(out.object());
    }
    if (is_dict_a(v))
        return dict_a_list(v, 0);
    if (k == A_OBJ && is_dict_s(v.p)) {
        list<Word> out;
        for (const str& key : dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).keys())
            out.append(of_str(key));
        return wp(out.object());
    }
    if (is_gen(v) || is_dyniter(v) || is_range(v)) {   // drained
        auto* it = static_cast<DynIter*>(dyn_iter(v).p);
        list<Word> out;
        Word x;
        while (dyn_step(it, &x))
            out.append(x);
        return wp(out.object());
    }
    snakehead::dyn::not_iterable(to_any(v));
}

// a, b = v: v's values as a tuple of Anys, as many as the targets (CPython's ValueErrors)
Word dyn_unpack(Word v, std::string_view count)
{
    const std::int64_t n = std::stoll(std::string(count));
    if (is_tuple_w(v) && tuple_size(v.p) == n)
        return v;
    const AnyKind k = any_kind(v);
    const bool iterable = k == A_OBJ && (is_list_object(v.p) || is_tuple_object(v.p) || is_gen(v) || is_dyniter(v) || is_range(v)
                                         || v.p->type == &StrObject::gc_type || is_dict_s(v.p) || is_dict_a(v));
    if (!iterable)
        throw_text<TypeError>(std::string("cannot unpack non-iterable ") + any_type_name(v) + " object");
    Object* o = new_tuple(static_cast<std::uint32_t>(n));
    if (is_gen(v) || is_dyniter(v) || is_range(v)) {   // n values, and one more is too many (not drained)
        auto* g = static_cast<DynIter*>(dyn_iter(v).p);
        Word x;
        for (std::int64_t i = 0; i < n; i++) {
            if (!dyn_step(g, &x))
                throw_text<ValueError>("not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(i) + ")");
            fields_of(o)[i] = x;
        }
        if (dyn_step(g, &x))
            throw_text<ValueError>("too many values to unpack (expected " + std::to_string(n) + ")");
        return wp(o);
    }
    Object* l = dyn_aslist(v).p;
    const std::int64_t m = list_size(l);
    if (m < n)
        throw_text<ValueError>("not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(m) + ")");
    if (m > n)
        throw_text<ValueError>("too many values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(m) + ")");
    for (std::int64_t i = 0; i < n; i++)
        fields_of(o)[i] = any_of_element(l, i);
    return wp(o);
}

// -- built-ins called with Anys (sorted, sum, min, max, enumerate, zip, list, tuple, ...) ----
// spec is the built-in's name, then "/" and the keyword arguments' names when there are any:
// their values come after the positional ones, in x.

Word copy_list_of(Word v)
{
    const Word l = dyn_aslist(v);
    if (any_kind(v) == A_OBJ && l.p == v.p) {   // the list itself: a copy
        list<Word> out;
        list_each(l.p, [&](Word w) { out.append(w); });
        return wp(out.object());
    }
    return l;
}

Word call_key(Word key, Word x)
{
    if (any_kind(key) == A_NONE)
        return x;
    if (any_kind(key) != A_OBJ || key.p->type != &fn_class_gctype())
        snakehead::dyn::not_callable(to_any(key));
    Word arg = x;
    return dyn_call_value(key, &arg, 1);
}

// a stable merge sort of xs by keys (both GC lists, so that the collector sees them)
void sort_by_keys(Object* xs, Object* keys, bool reverse)
{
    const std::int64_t n = list_size(xs);
    list<Word> idx, tmp;
    for (std::int64_t i = 0; i < n; i++) {
        idx.append(wi(i));
        tmp.append(wi(0));
    }
    auto less = [&](std::int64_t a, std::int64_t b) {
        const Word ka = any_of_element(keys, a), kb = any_of_element(keys, b);
        return reverse ? dyn_compare(DOp::Lt, kb, ka) : dyn_compare(DOp::Lt, ka, kb);
    };
    for (std::int64_t width = 1; width < n; width *= 2) {
        for (std::int64_t lo = 0; lo < n; lo += 2 * width) {
            const std::int64_t mid = std::min(lo + width, n), hi = std::min(lo + 2 * width, n);
            std::int64_t i = lo, j = mid, k = lo;
            while (i < mid && j < hi) {
                const std::int64_t a = idx.unchecked(i).i, b = idx.unchecked(j).i;
                if (less(b, a)) { tmp.store(Int(k++)) = wi(b); j++; }
                else { tmp.store(Int(k++)) = wi(a); i++; }
            }
            while (i < mid) tmp.store(Int(k++)) = idx.unchecked(i++);
            while (j < hi) tmp.store(Int(k++)) = idx.unchecked(j++);
        }
        for (std::int64_t i = 0; i < n; i++)
            idx.store(Int(i)) = tmp.unchecked(i);
    }
    list<Word> sorted_l;
    for (std::int64_t i = 0; i < n; i++)
        sorted_l.append(any_of_element(xs, idx.unchecked(i).i));
    auto out = list_at<Word>(xs);
    for (std::int64_t i = 0; i < n; i++)
        out.store(Int(i)) = sorted_l.unchecked(i);
}

// xs sorted in place by key (None: the values) and reverse: list.sort and sorted()
void dyn_sort(Object* xs, Word key, bool reverse)
{
    Object* keys = xs;
    if (any_kind(key) != A_NONE) {
        list<Word> k;
        list_each(xs, [&](Word w) { k.append(call_key(key, w)); });
        keys = k.object();
    }
    sort_by_keys(xs, keys, reverse);
}

Word dyn_builtin(std::string_view spec, Word* x, std::uint32_t n)
{
    std::string_view name = spec, kwtext;
    if (const auto slash = spec.find('/'); slash != std::string_view::npos) {
        name = spec.substr(0, slash);
        kwtext = spec.substr(slash + 1);
    }
    std::vector<std::string_view> kws;
    while (!kwtext.empty()) {
        const auto comma = kwtext.find(',');
        kws.push_back(kwtext.substr(0, comma));
        kwtext = comma == std::string_view::npos ? std::string_view() : kwtext.substr(comma + 1);
    }
    const std::uint32_t npos = n - static_cast<std::uint32_t>(kws.size());
    auto kw = [&](std::string_view k, Word dflt, bool* given = nullptr) {
        for (std::size_t i = 0; i < kws.size(); i++)
            if (kws[i] == k) {
                if (given != nullptr)
                    *given = true;
                return x[npos + i];
            }
        return dflt;
    };
    auto only = [&](std::initializer_list<std::string_view> allowed) {
        for (std::string_view k : kws)
            if (std::find(allowed.begin(), allowed.end(), k) == allowed.end())
                throw_text<TypeError>("'" + std::string(k) + "' is an invalid keyword argument for " + std::string(name) + "()");
    };
    auto arity = [&](std::uint32_t lo, std::uint32_t hi) {
        if (npos < lo || npos > hi)
            throw_text<TypeError>(std::string(name) + "() takes " + (lo == hi ? std::to_string(lo) : "from " + std::to_string(lo) + " to " + std::to_string(hi))
                                  + " positional argument" + (hi == 1 ? "" : "s") + " but " + std::to_string(npos) + (npos == 1 ? " was" : " were") + " given");
    };
    if (name == "list" || name == "tuple") {
        only({});
        arity(0, 1);
        if (npos == 0) {
            if (name == "tuple")
                return wp(new_tuple(0));
            list<Word> l;
            return wp(l.object());
        }
        if (name == "tuple")
            return is_tuple_w(x[0]) ? x[0] : tuple_of_list(dyn_aslist(x[0]).p);
        return copy_list_of(x[0]);
    }
    if (name == "sorted") {
        only({"key", "reverse"});
        arity(1, 1);
        const Word l = copy_list_of(x[0]);
        dyn_sort(l.p, kw("key", wp(nullptr)), any_truth(kw("reverse", box_bool(false))));
        return l;
    }
    if (name == "sum") {
        only({"start"});
        arity(1, 2);
        Word acc = npos == 2 ? x[1] : kw("start", box_int(0));
        if (any_kind(acc) == A_OBJ && acc.p->type == &StrObject::gc_type)
            throw_text<TypeError>("sum() can't sum strings [use ''.join(seq) instead]");
        Object* l = dyn_aslist(x[0]).p;
        const std::int64_t m = list_size(l);
        for (std::int64_t i = 0; i < m; i++)
            acc = dyn_binary(DOp::Add, acc, any_of_element(l, i));
        return acc;
    }
    if (name == "min" || name == "max") {
        only({"key", "default"});
        if (npos == 0)
            throw_text<TypeError>(std::string(name) + " expected at least 1 argument, got 0");
        bool has_default = false;
        const Word dflt = kw("default", wp(nullptr), &has_default);
        if (npos > 1 && has_default)
            throw_text<TypeError>("Cannot specify a default for " + std::string(name) + "() with multiple positional arguments");
        list<Word> args;
        for (std::uint32_t i = 0; i < npos; i++)
            args.append(x[i]);
        Object* l = npos == 1 ? dyn_aslist(x[0]).p : args.object();
        const std::int64_t m = list_size(l);
        if (m == 0) {
            if (has_default)
                return dflt;
            throw_text<ValueError>(std::string(name) + "() iterable argument is empty");
        }
        const Word key = kw("key", wp(nullptr));
        Word best = any_of_element(l, 0), best_key = call_key(key, best);
        for (std::int64_t i = 1; i < m; i++) {
            const Word v = any_of_element(l, i), k = call_key(key, v);
            if (dyn_compare(name == "min" ? DOp::Lt : DOp::Gt, k, best_key)) {
                best = v;
                best_key = k;
            }
        }
        return best;
    }
    if (name == "enumerate") {
        only({"start"});
        arity(1, 2);
        const Word start = npos == 2 ? x[1] : kw("start", box_int(0));
        if (any_kind(start) != A_INT && any_kind(start) != A_BOOL)
            throw_text<TypeError>(std::string("'") + any_type_name(start) + "' object cannot be interpreted as an integer");
        return new_dyniter(dyn_iter(x[0]), DI_ENUM, index_of(start));
    }
    if (name == "zip") {
        only({});
        Object* t = new_tuple(npos);
        for (std::uint32_t i = 0; i < npos; i++)
            fields_of(t)[i] = dyn_iter(x[i]);
        return new_dyniter(wp(t), DI_ZIP, 0);
    }
    if (name == "range") {
        only({});
        if (npos == 0)
            throw_text<TypeError>("range expected at least 1 argument, got 0");
        if (npos > 3)
            throw_text<TypeError>("range expected at most 3 arguments, got " + std::to_string(npos));
        std::int64_t v[3] = {0, 0, 1};
        for (std::uint32_t i = 0; i < npos; i++) {
            if (any_kind(x[i]) != A_INT && any_kind(x[i]) != A_BOOL)
                throw_text<TypeError>(std::string("'") + any_type_name(x[i]) + "' object cannot be interpreted as an integer");
            v[npos == 1 ? 1 : i] = index_of(x[i]);
        }
        if (v[2] == 0)
            throw_text<ValueError>("range() arg 3 must not be zero");
        DynIter* r = new_dyniter_of(range_class, "range", wp(nullptr), DI_RANGE, v[0]);
        r->stop = v[1];
        r->step = v[2];
        return wp(r);
    }
    if (name == "iter") {
        only({});
        arity(1, 1);
        return dyn_iter(x[0]);
    }
    if (name == "any" || name == "all") {
        only({});
        arity(1, 1);
        auto* it = static_cast<DynIter*>(dyn_iter(x[0]).p);
        Word v;
        while (dyn_step(it, &v))
            if (any_truth(v) == (name == "any"))
                return box_bool(name == "any");
        return box_bool(name == "all");
    }
    if (name == "reversed") {
        only({});
        arity(1, 1);
        const AnyKind k = any_kind(x[0]);
        if (k != A_OBJ || !(is_list_object(x[0].p) || is_tuple_object(x[0].p) || x[0].p->type == &StrObject::gc_type))
            throw_text<TypeError>(std::string("'") + any_type_name(x[0]) + "' object is not reversible");
        Object* l = dyn_aslist(x[0]).p;
        list<Word> r;
        for (std::int64_t i = list_size(l) - 1; i >= 0; i--)
            r.append(any_of_element(l, i));
        return new_dyniter(wp(r.object()), DI_SEQ, 0);
    }
    auto need_int = [&](Word w) {
        if (any_kind(w) != A_INT && any_kind(w) != A_BOOL)
            throw_text<TypeError>(std::string("'") + any_type_name(w) + "' object cannot be interpreted as an integer");
        return index_of(w);
    };
    if (name == "round") {
        only({"ndigits"});
        arity(1, 2);
        bool given = npos == 2;
        const Word nd = npos == 2 ? x[1] : kw("ndigits", wp(nullptr), &given);
        const bool digits = given && any_kind(nd) != A_NONE;
        const AnyKind k = any_kind(x[0]);
        if (k == A_INT || k == A_BOOL) {
            const std::int64_t v = index_of(x[0]);
            return box_int(digits ? snakehead::round_int_digits(Int(v), Int(need_int(nd))).value() : v);
        }
        if (k == A_FLOAT) {
            const double f = any_float(x[0]);
            if (!digits)
                return box_int(snakehead::round_float(f).value());
            return box_float(snakehead::round_float_digits(f, Int(need_int(nd))));
        }
        throw_text<TypeError>(std::string("type ") + any_type_name(x[0]) + " doesn't define __round__ method");
    }
    if (name == "divmod") {
        only({});
        arity(2, 2);
        Object* t = new_tuple(2);
        fields_of(t)[0] = dyn_binary(DOp::FloorDiv, x[0], x[1]);
        fields_of(t)[1] = dyn_binary(DOp::Mod, x[0], x[1]);
        return wp(t);
    }
    if (name == "pow") {
        only({});
        arity(2, 3);
        if (npos == 2 || any_kind(x[2]) == A_NONE)
            return dyn_binary(DOp::Pow, x[0], x[1]);
        std::int64_t b = need_int(x[0]), e = need_int(x[1]), m = need_int(x[2]);
        if (m == 0)
            throw_text<ValueError>("pow() 3rd argument cannot be 0");
        if (e < 0)
            throw_text<ValueError>("pow() 2nd argument cannot be negative when 3rd argument specified");
        // a * b mod mm without a 128-bit type (32-bit targets): by doubling
        const std::uint64_t mm = m < 0 ? 0 - static_cast<std::uint64_t>(m) : static_cast<std::uint64_t>(m);
        auto mulmod = [mm](std::uint64_t a, std::uint64_t c) {
            std::uint64_t r = 0;
            for (a %= mm; c > 0; c >>= 1) {
                if (c & 1)
                    r = r >= mm - a ? r - (mm - a) : r + a;
                a = a >= mm - a ? a - (mm - a) : a + a;
            }
            return r;
        };
        const std::int64_t bm = b % static_cast<std::int64_t>(mm == 0 ? 1 : mm);
        std::uint64_t r = 1 % mm, base = static_cast<std::uint64_t>(bm < 0 ? bm + static_cast<std::int64_t>(mm) : bm);
        for (; e > 0; e >>= 1) {
            if (e & 1)
                r = mulmod(r, base);
            base = mulmod(base, base);
        }
        std::int64_t out = static_cast<std::int64_t>(r);
        if (m < 0 && out != 0)
            out += m;   // the sign of the modulus, as CPython's
        return box_int(out);
    }
    if (name == "hex" || name == "oct" || name == "bin") {
        only({});
        arity(1, 1);
        const std::int64_t v = need_int(x[0]);
        return of_str(snakehead::format_int(Int(v), name == "hex" ? "#x" : name == "oct" ? "#o" : "#b"));
    }
    if (name == "chr") {
        only({});
        arity(1, 1);
        return of_str(snakehead::chr(Int(need_int(x[0]))));
    }
    if (name == "ord") {
        only({});
        arity(1, 1);
        if (any_kind(x[0]) != A_OBJ || x[0].p->type != &StrObject::gc_type)
            throw_text<TypeError>(std::string("ord() expected string of length 1, but ") + any_type_name(x[0]) + " found");
        return box_int(snakehead::ord(as_str(x[0])).value());
    }
    if (name == "getattr" || name == "hasattr" || name == "setattr") {
        only({});
        arity(name == "getattr" ? 2 : name == "hasattr" ? 2 : 3, name == "getattr" ? 3 : name == "hasattr" ? 2 : 3);
        if (any_kind(x[1]) != A_OBJ || x[1].p->type != &StrObject::gc_type)
            throw_text<TypeError>(std::string("attribute name must be string, not '") + any_type_name(x[1]) + "'");
        const std::string attr(as_str(x[1]).view());
        if (name == "setattr") {
            dyn_setattr(x[0], attr, x[2]);
            return wp(nullptr);
        }
        Word out;
        if (try_getattr(x[0], attr, &out))
            return name == "hasattr" ? box_bool(true) : out;
        if (name == "hasattr")
            return box_bool(false);
        if (npos == 3)
            return x[2];
        snakehead::dyn::attribute_error(to_any(x[0]), attr);
    }
    if (name == "dict_of") {   // {k: v, ...}: the keys and values in turn
        dict<AnyKey, Word> d;
        for (std::uint32_t i = 0; i + 1 < n; i += 2)
            d.set(AnyKey{x[i]}, x[i + 1]);
        return wp(d.object());
    }
    if (name == "dict") {   // dict(), dict(mapping or pairs), dict(k=v, ...)
        if (npos > 1)
            throw_text<TypeError>("dict expected at most 1 argument, got " + std::to_string(npos));
        dict<AnyKey, Word> d;
        if (npos == 1) {
            Word self = wp(d.object());
            Word arg[2] = {self, x[0]};
            (void)dyn_callmethod(arg, 2, "update");
        }
        for (std::size_t i = 0; i < kws.size(); i++)
            d.set(AnyKey{of_str(str(kws[i]))}, x[npos + i]);
        return wp(d.object());
    }
    if (name == "typename")   // type(x).__name__
        return of_str(str(std::string_view(any_type_name(x[0]))));
    if (name == "typeis")   // type(x) is T: by the type's name
        return wi(std::string_view(any_type_name(x[0])) == as_str(x[1]).view() ? 1 : 0);   // (a typed bool)
    if (name == "isinstance_builtin") {   // isinstance(x, tuple / object / range / type): a typed bool
        const std::string_view t = as_str(x[1]).view();
        return wi(t == "object" || (t == "tuple" && is_tuple_w(x[0])) || (t == "range" && is_range(x[0])) ? 1 : 0);
    }
    throw_text<TypeError>("the built-in " + std::string(name) + "() of dynamic code is not supported by Snakehead yet");
}

Word dyn_unary(DOp op, Word v)
{
    snakehead::Any x = to_any(v), r;
    if (snakehead::dyn::unary(op, x, r))
        return from_any(r);
    Word out;
    switch (op) {
    case DOp::Neg: if (dunder(v, "__neg__", nullptr, 0, &out)) return out; break;
    case DOp::Pos: if (dunder(v, "__pos__", nullptr, 0, &out)) return out; break;
    case DOp::Invert: if (dunder(v, "__invert__", nullptr, 0, &out)) return out; break;
    case DOp::Abs: if (dunder(v, "__abs__", nullptr, 0, &out)) return out; break;
    default: break;
    }
    snakehead::dyn::unary_error(op, x);
}

// DYN: R[A] = op(R[B], ..., R[B+C-1]), the operation and its name (K[name - 1]) in W
Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n)
{
    switch (op) {
    case DOp::Add: case DOp::Sub: case DOp::Mul: case DOp::MatMul: case DOp::TrueDiv: case DOp::FloorDiv:
    case DOp::Mod: case DOp::Pow: case DOp::LShift: case DOp::RShift: case DOp::And: case DOp::Or: case DOp::Xor:
        return dyn_binary(op, x[0], x[1]);
    case DOp::Eq: case DOp::Ne: case DOp::Lt: case DOp::Le: case DOp::Gt: case DOp::Ge: case DOp::Is: case DOp::IsNot:
        return wi(dyn_compare(op, x[0], x[1]) ? 1 : 0);
    case DOp::Contains: return wi(dyn_contains(x[1], x[0]) ? 1 : 0);
    case DOp::NotContains: return wi(dyn_contains(x[1], x[0]) ? 0 : 1);
    case DOp::Neg: case DOp::Pos: case DOp::Invert: case DOp::Abs: return dyn_unary(op, x[0]);
    case DOp::Truth: return wi(any_truth(x[0]) ? 1 : 0);
    case DOp::Len: return wi(dyn_len(x[0]));
    case DOp::Str: return of_str(str(any_text(x[0], true)));
    case DOp::Repr: return of_str(str(any_text(x[0], false)));
    case DOp::Int: {
        snakehead::Any r;
        if (snakehead::dyn::unary(DOp::Int, to_any(x[0]), r))
            return wi(r.int_value());
        throw_text<TypeError>(std::string("int() argument must be a string, a bytes-like object or a real number, not '")
                              + any_type_name(x[0]) + "'");
    }
    case DOp::Float: {
        snakehead::Any r;
        if (snakehead::dyn::unary(DOp::Float, to_any(x[0]), r))
            return wf(r.float_value());
        throw_text<TypeError>(std::string("float() argument must be a string or a real number, not '") + any_type_name(x[0]) + "'");
    }
    case DOp::Format: {
        snakehead::Any r;
        if (snakehead::dyn::format(to_any(x[0]), name, r))
            return from_any(r);
        if (name.empty())
            return of_str(str(any_text(x[0], true)));
        throw_text<TypeError>(std::string("unsupported format string passed to ") + any_type_name(x[0]) + ".__format__");
    }
    case DOp::GetAttr: return dyn_getattr(x[0], name);
    case DOp::SetAttr: dyn_setattr(x[0], name, x[1]); return wp(nullptr);
    case DOp::GetItem: return dyn_getitem(x[0], x[1]);
    case DOp::SetItem: dyn_setitem(x[0], x[1], x[2]); return wp(nullptr);
    case DOp::AsList: return dyn_aslist(x[0]);
    case DOp::Next: {
        if (!is_gen(x[0]) && !is_dyniter(x[0]))
            throw_text<TypeError>(std::string("'") + any_type_name(x[0]) + "' object is not an iterator");
        Word out;
        if (is_gen(x[0]) ? gen_next(static_cast<GenObj*>(static_cast<Object*>(x[0].p)), &out)
                         : dyn_step(static_cast<DynIter*>(x[0].p), &out))
            return out;
        if (n > 1)
            return x[1];
        snakehead::raise(make<StopIteration>());
        snakehead::raise_onward();
    }
    case DOp::Iter: return dyn_iter(x[0]);
    case DOp::GetSlice: return dyn_getslice(x[0], x[1], x[2], x[3]);
    case DOp::SetSlice: dyn_setslice(x[0], x[1], x[2], x[3], x[4]); return wp(nullptr);
    case DOp::DelItem: dyn_delitem(x[0], x[1]); return wp(nullptr);
    case DOp::Unpack: return dyn_unpack(x[0], name);
    case DOp::Builtin: return dyn_builtin(name, x, n);
    case DOp::IAdd:   // x += v: a list extended in place (by any iterable), else x + v
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &ListObject<Word>::gc_type) {
            Object* items = dyn_aslist(x[1]).p;
            auto l = list_at<Word>(x[0].p);
            const std::int64_t m = list_size(items);
            for (std::int64_t i = 0; i < m; i++)
                l.append(any_of_element(items, i));
            return x[0];
        }
        return dyn_binary(DOp::Add, x[0], x[1]);
    case DOp::DelSlice: dyn_delslice(x[0], x[1], x[2], x[3]); return wp(nullptr);
    case DOp::BoxList: return wp(any_list_of(x[0].p));   // a typed list (not an Any): its copy of Anys
    case DOp::CallMethod: return dyn_callmethod(x, n, name);
    case DOp::Call:
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &fn_class_gctype())
            return dyn_call_value(x[0], x + 1, n - 1);
        snakehead::dyn::not_callable(to_any(x[0]));
    default: vm_fatal("the register VM met an unknown dynamic operation");
    }
}
