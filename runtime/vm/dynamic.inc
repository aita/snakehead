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

// raise E(text): left pending, for the caller to test; one pending already stays (a repr in the text raised)
template <class E>
void throw_text(std::string_view text)
{
    if (!raised())
        raise_text<E>(text.data(), text.size());
}
// ... for what CPython does and Snakehead does not: a program that asks hears of it, also where the exception is caught
template <class E>
void throw_refused(std::string_view text)
{
#if SNAKEHEAD_VM_LOADING
    if (!raised())
        snakehead::loading::note_refused(text);
#endif
    throw_text<E>(text);
}

// raise KeyError(key): its args the key itself, as CPython's
// a key as the runtime's Any (a tuple as the runtime's tuple, which its repr knows)
#if SNAKEHEAD_VM_BORDER
snakehead::Any key_any(Word key) { return argument_over(key); }
#else
snakehead::Any key_any(Word key)
{
    if (any_kind(key) != A_OBJ || key.p == nullptr || !is_tuple_object(key.p))
        return to_any(key);
    snakehead::tuple_of<snakehead::Any> t;
    for (std::int64_t i = 0; i < tuple_size(key.p); i++)
        t.append(key_any(fields_of(key.p)[i]));
    return snakehead::Any::of_object(&snakehead::tuple_type, t.object());
}
#endif

void throw_key(Word key)
{
    std::string message;   // (made here: an enum's member or an object of the VM's own is not the runtime's to print)
    snakehead::report_text([](const void* k, std::string& out) { out = any_text(*static_cast<const Word*>(k), false); }, &key, message);
    snakehead::raise_key_with_text(message.data(), message.size(), snakehead::key_args(key_any(key)));
}

// Whether a value of type t in a typed container is not the Any it would be there (a word without
// a tag, a tuple of such words): a list's elements (a dict's values: in_dict) of it are not
// dynamic code's as they stand.
bool typed_inside(const Image* im, std::uint32_t t, bool in_dict)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: case T_FLOAT: case T_BOOL: return in_dict;   // (a list of them knows its kind)
    case T_ENUM: case T_TUPOF: case T_TYPE: return true;
    case T_TUPLE:
        for (const std::uint32_t x : d.items)
            if (typed_inside(im, x, true))
                return true;
        return false;
    case T_LIST: return typed_inside(im, d.a, false);
    case T_OPT: {
        const TypeTag x = im->types[d.a].tag;
        return x != T_INT && x != T_FLOAT && x != T_BOOL && typed_inside(im, d.a, in_dict);   // (an int | None is tagged)
    }
    case T_DICT: {
        const TypeTag k = im->types[d.a].tag;
        if (k == T_INT || k == T_BOOL || k == T_ENUM)
            return true;
        if (k == T_STR)
            return typed_inside(im, d.b, true);
        // (a dict of another key boxes its values, a list in one as it is)
        const TypeTag v = im->types[d.b].tag;
        return (v == T_LIST || v == T_DICT || v == T_OPT || v == T_ANY) && typed_inside(im, d.b, true);
    }
    case T_ANY:   // (its members with something typed inside)
        for (const std::uint32_t x : d.items)
            if (typed_inside(im, x, false))
                return true;
        return false;
    default: return false;
    }
}
// Whether a list of such items holds type objects as their descriptors, or lists of them: no Any, and the list does not say so, for
// it is of the type that a list of Anys has
bool bare_types(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    return d.tag == T_TYPE || ((d.tag == T_OPT || d.tag == T_LIST) && bare_types(im, d.a));
}

// Whether dynamic code would read a typed dict of ints, floats, bools... in a value of type t:
// the first such dict type, or -1
std::int64_t typed_dict_in(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_DICT: return typed_inside(im, t, false) ? static_cast<std::int64_t>(t) : -1;
    case T_LIST: case T_OPT: case T_TUPOF: return typed_dict_in(im, d.a);
    case T_TUPLE: case T_ANY:
        for (const std::uint32_t x : d.items)
            if (const std::int64_t f = typed_dict_in(im, x); f >= 0)
                return f;
        return -1;
    default: return -1;
    }
}

// -- typed dicts that dynamic code has: `d["k"] = None` of a dict[str, Animal], whose reader in typed code would call a method of it --

std::string type_text(const Image* im, std::uint32_t t);
bool value_fits(Word x, const Image* im, std::uint32_t t, Word* out);
Word lend_word(Word w, const Image* im, std::uint32_t t, Word out, Given how);
Object* take_list(Object* o, Object* made, const Image* im, std::uint32_t t, Given how);
constinit std::atomic<const NotedDictType*> noted_dicts{nullptr};
// The dict o of keys that are strs and values that are references or Anys, of type t: known to be one from now on
void note_dict(Object* o, const Image* im, std::uint32_t t)
{
    const bool strs = o->type == &VDictS::gc_type || o->type == dict_variant<str, v_refs>();
    if (!strs && o->type != &VDictA::gc_type)   // (noted already)
        return;
    const snakehead::gc::Type* const like = strs ? dict_variant<str, v_refs>() : dict_a_strs();
    const NotedDictType* const first = noted_dicts.load(std::memory_order_acquire);
    for (const NotedDictType* p = first; p != nullptr; p = p->next)
        if (p->im == im && p->t == t && p->x.trace == like->trace) {
            o->type = &p->x;
            return;
        }
    auto* const made = new NotedDictType{*like, im, t, first};
    while (!noted_dicts.compare_exchange_weak(made->next, made, std::memory_order_acq_rel)) {}
    o->type = &made->x;
}
// ... those in v, of type t, as well
bool dict_inside(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_DICT: return im->types[d.a].tag == T_STR;
    case T_LIST: case T_OPT: case T_TUPOF: return dict_inside(im, d.a);
    case T_TUPLE: case T_ANY: return std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t x) { return dict_inside(im, x); });
    default: return false;
    }
}
void note_dicts(Word v, const Image* im, std::uint32_t t)
{
    if (any_kind(v) != A_OBJ || v.p == nullptr || !dict_inside(im, t))
        return;
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_DICT: return note_dict(v.p, im, t);
    case T_OPT: return note_dicts(v, im, d.a);
    case T_LIST: case T_TUPOF:
        if (plain_type(v.p) == &ListObject<Object*>::gc_type || plain_type(v.p) == &ListObject<Word>::gc_type)
            for (std::int64_t i = 0; i < list_size(v.p); i++)
                note_dicts(list_get(v.p, i), im, d.a);
        return;
    case T_TUPLE:
        if (is_tuple_object(v.p) && tuple_size(v.p) == static_cast<std::int64_t>(d.items.size()))
            for (std::size_t i = 0; i < d.items.size(); i++)
                note_dicts(fields_of(v.p)[i], im, d.items[i]);
        return;
    case T_ANY:
        if (const std::int64_t m = any_member(v, im, d); m >= 0)
            note_dicts(v, im, static_cast<std::uint32_t>(m));
        return;
    default: return;
    }
}
// A value that dynamic code reads from the dict o
Word value_of_dict(const Object* o, Word v)
{
    if (const NotedDictType* const n = noted_dict(o); n != nullptr)
        note_dicts(v, n->im, n->im->types[n->t].b);
    return v;
}
bool dict_takes_all(const NotedDictType* n)
{
    const TypeDesc& v = n->im->types[n->im->types[n->t].b];
    return v.tag == T_ANY && v.a == 0 && v.items.empty();
}
// x, which dynamic code puts into the dict o, as a value of it; or the TypeError
Word value_for_dict(const Object* o, Word x)
{
    const NotedDictType* const n = noted_dict(o);
    if (n == nullptr || dict_takes_all(n))
        return x;
    const std::uint32_t t = n->im->types[n->t].b;
    Word out;
    // (a member of an IntEnum: typed code would have the int)
    const bool member = any_kind(x) == A_OBJ;
    const bool takes = value_fits(x, n->im, t, &out);
    if (raised())
        return Word();
    if (!takes || (member && any_kind(out) != A_OBJ)) {
        const std::string type = type_text(n->im, n->t);
        return throw_text<TypeError>("a " + type + " takes no " + any_type_name(x) + " (typed code holds the dict, whose hint gives its values' type)"), Word();
    }
    return lend_word(x, n->im, t, out, Given::Keep);
}

// a typed register of type t (of image im) as an Any word
#if SNAKEHEAD_VM_LOADING
const snakehead::gc::Type* held_type(const Image* im, std::uint32_t t);
#endif
Word box_as(Word v, const Image* im, std::uint32_t t, bool member)
{
    const TypeDesc& d = im->types[t];
#if SNAKEHEAD_VM_LOADING
    if ((d.tag == T_TUPLE || d.tag == T_TUPOF) && v.p == nullptr)   // (a loaded module's field that is not set)
        return v;
#endif
    switch (d.tag) {
    case T_INT: return box_int(iv(v));
    case T_FLOAT: return box_float(v.f);
    case T_BOOL: return box_bool(v.i != 0);
    case T_ENUM: return (d.b & 32) != 0 ? box_int(iv(v))   // (a Flag's value, as the C++ path's int)
        : enum_twins(im, t) != nullptr ? list_get(enum_twins(im, t), iv(v).value()) : box_enum(im, t, iv(v).value());
    case T_OPT: return v.p == nullptr ? v : box_as(v, im, d.a, member);
    case T_TUPLE: {   // a typed tuple: a tuple of Anys, field by field
        const std::uint32_t n = static_cast<std::uint32_t>(d.items.size());
        Object* o = new_tuple(n, TREF_ANY);
        for (std::uint32_t i = 0; i < n; i++)
            shade_word(fields_of(o)[i] = box_as(fields_of(v.p)[i], im, d.items[i], member));
        return wp(o);
    }
    case T_TUPOF: {   // a tuple[T, ...]: a tuple of Anys, item by item
        const std::int64_t n = list_size(v.p);
        Object* o = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::int64_t i = 0; i < n; i++) {
            const Word x = box_as(list_get(v.p, i), im, d.a, member);
            shade_word(fields_of(o)[i] = x);
        }
        return wp(o);
    }
    case T_TYPE: return box_type(tdesc_of(v));
    case T_FUNC: return wp(const_cast<Object*>(behind_typed(v.p)));
    case T_LIST:   // a typed list in a typed tuple: a list[Any] of its elements, a copy (boxlist)
        if (v.p != nullptr && is_taken(v.p))
            return given_back(v.p);
        if (member || v.p == nullptr || is_typed_ref(v.p) || (is_any_list(v.p) && !bare_types(im, d.a)))
            return v;
        if (typed_inside(im, d.a, false)) {   // (tuples, enums' members: each by its type)
            list<Word> out;
            for (std::int64_t i = 0; i < list_size(v.p); i++)
                out.append(box_as(list_get(v.p, i), im, d.a, member));
            return wp(out.object());
        }
        return wp(any_list_of(v.p));
    case T_DICT:
        if (v.p != nullptr && im->types[d.a].tag == T_STR)
            note_dict(v.p, im, t);
        return v;
    case T_ANY: {   // a union's list of tuples or enums' members
        const std::int64_t m = member ? -1 : any_member(v, im, d);
        return m >= 0 && im->types[static_cast<std::size_t>(m)].tag == T_LIST ? box_as(v, im, static_cast<std::uint32_t>(m), member) : v;
    }
    default: return v;
    }
}

// A union's member that is a tuple, of type t, for dynamic code: it is one of Anys already, but for its
// lists, which typed code keeps as they are: those by reference
Word box_member_tuple(Word v, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    const auto one = [&](Word x, std::uint32_t it) -> Word {
        const TypeDesc& e = im->types[it];
        const bool named = e.tag == T_LIST || e.tag == T_OPT || (e.tag == T_ANY && !e.items.empty());
        return !named || any_kind(x) != A_OBJ || is_any_list(x.p) ? x : box_field(x, im, it);
    };
    const auto n = static_cast<std::uint32_t>(tuple_size(v.p));
    if (d.tag == T_TUPLE && n != d.items.size())
        return v;
    Object* o = nullptr;   // (none made for a tuple without such a list)
    for (std::uint32_t i = 0; i < n && !raised(); i++) {
        const Word x = fields_of(v.p)[i];
        const Word y = one(x, d.tag == T_TUPLE ? d.items[i] : d.a);
        if (o == nullptr && y.u == x.u)
            continue;
        if (o == nullptr) {
            o = new_tuple(n, TREF_ANY);
            for (std::uint32_t k = 0; k < i; k++)
                shade_word(fields_of(o)[k] = fields_of(v.p)[k]);
        }
        shade_word(fields_of(o)[i] = y);
    }
    return o == nullptr ? v : wp(o);
}

// A typed value read by dynamic code (a field, a result, what a generator yields) as an Any. A
// typed dict of ints, floats or bools holds them without their tags, which nothing in the dict
// says: a TypeError, as storing one as an Any is an error where the checker sees it.
Word box_dynamic(Word v, const Image* im, std::uint32_t t)
{
    const TypeDesc& type = im->types[t];
    const TypeTag tag = type.tag;
#if SNAKEHEAD_VM_LOADING
    if (type.shared_dict()) {   // (typed code's own from now on)
        if (any_kind(v) == A_OBJ && v.p != nullptr && v.p->type == &VDictA::gc_type)
            v.p->type = held_type(im, t);
        return v;
    }
#endif
    if (tag == T_ANY && !type.items.empty()) {   // (a union's member of its own type)
        const std::int64_t m = any_member(v, im, type);
        const TypeTag mt = m < 0 ? T_ANY : im->types[static_cast<std::size_t>(m)].tag;
        return m < 0 ? v : mt == T_TUPLE || mt == T_TUPOF ? box_member_tuple(v, im, static_cast<std::uint32_t>(m)) : box_dynamic(v, im, static_cast<std::uint32_t>(m));
    }
    if ((tag == T_DICT || tag == T_LIST || tag == T_OPT || tag == T_TUPLE || tag == T_TUPOF) && v.p != nullptr)
        if (const std::int64_t d = typed_dict_in(im, t); d >= 0)
            return throw_refused<TypeError>("a " + type_text(im, static_cast<std::uint32_t>(d)) + " read by dynamic code is not supported yet: make it a dict[str, Any]"), Word();
    if (tag == T_TUPLE && v.p != nullptr) {   // (a tuple of its fields, its lists by reference)
        const std::uint32_t n = static_cast<std::uint32_t>(type.items.size());
        Object* const o = new_tuple(n, TREF_ANY);
        for (std::uint32_t i = 0; i < n && !raised(); i++)
            shade_word(fields_of(o)[i] = box_dynamic(fields_of(v.p)[i], im, type.items[i]));
        return wp(o);
    }
    if (tag == T_TUPOF && v.p != nullptr) {
        const std::int64_t n = list_size(v.p);
        Object* const o = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::int64_t i = 0; i < n && !raised(); i++)
            shade_word(fields_of(o)[i] = box_dynamic(list_get(v.p, i), im, type.a));
        return wp(o);
    }
    return tag == T_LIST ? box_field(v, im, t) : box_as(v, im, t);
}

bool is_field_list(Word w) { return any_kind(w) == A_OBJ && w.p != nullptr && is_typed_ref(w.p); }

using snakehead::dyn::Kinds;
const snakehead::gc::Type* list_storage(const Image* im, std::uint32_t elem);
#if defined(SNAKEHEAD_THREADS)   // (a list's items are read and changed under its lock: the general way)
constexpr bool items_locked = true;
#else
constexpr bool items_locked = false;
#endif
// What an Any has for the typed list `of`, of type t
Object* reference_to(Object* of, const Image* im, std::uint32_t t)
{
    FieldListW* out = snakehead::make<FieldListW>();
    RefPart& r = ref_part(out);
    r.of = of;
    r.im = im;
    r.t = t;
    const TypeDesc& d = im->types[t];
    const TypeTag e = im->types[d.a].tag;
    const Plain p = e == T_INT ? Ints : e == T_FLOAT ? Floats : e == T_BOOL ? Bools : e == T_STR ? Strs : e == T_CLASS && !typed_inside(im, d.a, false) ? Objects : Other;
    r.own = p == Ints ? &ListObject<Int>::gc_type : p == Floats ? &ListObject<double>::gc_type : p == Bools ? &ListObject<bool>::gc_type : &ListObject<Object*>::gc_type;
    r.plain = p;
    return out;
}

// v of type t boxed: a typed list by reference, an Any that reads and changes the list itself
Word box_field(Word v, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    if (d.tag == T_OPT)
        return v.p == nullptr ? v : box_field(v, im, d.a);
    if (d.tag == T_ANY && !d.items.empty())   // (a union's list)
        if (const std::int64_t m = any_member(v, im, d); m >= 0 && im->types[static_cast<std::size_t>(m)].tag == T_LIST)
            return box_field(v, im, static_cast<std::uint32_t>(m));
    if (d.tag != T_LIST || v.p == nullptr)
        return box_dynamic(v, im, t);
    if (is_taken(v.p))   // (a list that dynamic code made: itself)
        return given_back(v.p);
    // (a list of bytes too, whose items are words of an Any as they are)
    if ((im->types[d.a].any_value() && im->types[d.a].items.empty()) || is_typed_ref(v.p))
        return v;
    if (is_any_list(v.p) && ((typed_inside(im, d.a, false) && !bare_types(im, d.a)) || list_storage(im, d.a) != &ListObject<Word>::gc_type))   // (a union's, whose tuples dynamic code boxed)
        return v;
    if (const std::int64_t e = typed_dict_in(im, t); e >= 0)
        if ((void)box_dynamic(v, im, im->types[t].a); raised())
            return Word();
    return wp(reference_to(v.p, im, t));
}
bool is_typed_ref(const Object* o) { return o->type == &FieldListW::gc_type || is_gone(o); }
// Typed code holds the list of the reference o from now on (Keep), or until release_ref (Hold, Back)
void hold_ref(Object* o, Given how)
{
    RefPart& r = ref_part(o);
    if (how == Given::Read || how == Given::Inside)
        return;
    if (how == Given::Hold || how == Given::Back)
        r.holds += r.soft ? 1 : 0;
    else
        r.soft = false;
    r.loose = false;
    r.touched = 0;
}
void loosen(Object* o);
bool lists_within(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    return d.tag == T_LIST || ((d.tag == T_OPT || d.tag == T_TUPOF) && lists_within(im, d.a))
        || (d.tag == T_TUPLE && std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t i) { return lists_within(im, i); }));
}
void release_ref(Object* o)
{
    RefPart& r = ref_part(o);
    if (r.holds == 0 || --r.holds != 0)
        return;
    r.loose = r.soft;
    Object* const inside = std::exchange(r.inside, nullptr);
    if (r.soft && lists_within(r.im, r.im->types[r.t].a))   // (one of them may be one of Anys by the next operation)
        loosen(o);
    if (inside != nullptr)
        for (const Word l : list_at<Word>(inside))
            release_ref(l.p);
}
// f of each list of dynamic code's that is in v, a value of type t as typed code has it, or in a tuple there
template <class F>
void each_list_in(Word v, const Image* im, std::uint32_t t, F&& f)
{
    const TypeDesc& d = im->types[t];
    if (v.p == nullptr || (d.tag != T_LIST && d.tag != T_OPT && d.tag != T_TUPLE && d.tag != T_TUPOF))
        return;
    if (d.tag == T_LIST) {
        if (is_taken(v.p) && ref_part(v.p).soft)
            f(v.p);
    } else if (d.tag == T_OPT) {
        each_list_in(v, im, d.a, f);
    } else {
        const std::int64_t n = d.tag == T_TUPLE ? static_cast<std::int64_t>(d.items.size()) : own_list_size(v.p);
        for (std::int64_t i = 0; i < n; i++)
            d.tag == T_TUPLE ? each_list_in(fields_of(v.p)[i], im, d.items[static_cast<std::size_t>(i)], f) : each_list_in(own_list_get(v.p, i), im, d.a, f);
    }
}
const Kinds* kinds_of_type(const Kinds* k, const Image* im, std::uint32_t t);
// Typed code has the list o, and those in it, as `how` says (hold_ref)
void hold_list(Object* o, Given how)
{
    RefPart& r = ref_part(o);
    if (how == Given::Back && r.soft)
        r.left = kinds_of_type(r.left, r.im, r.im->types[r.t].a);
    hold_ref(o, how);
    const std::uint32_t e = r.im->types[r.t].a;
    if (!lists_within(r.im, e))
        return;
    if (how == Given::Read || how == Given::Inside || (!r.soft && how != Given::Keep))   // (the last: they are its for good)
        return;
    list<Word> inside;
    const std::int64_t n = own_list_size(r.of);
    for (std::int64_t i = 0; i < n; i++)
        each_list_in(own_list_get(r.of, i), r.im, e, [&](Object* l) {
            hold_list(l, how);
            inside.append(wp(l));
        });
    if (how == Given::Keep || inside.size().value() == 0)
        return;
    if (r.inside == nullptr)
        r.inside = snakehead::stored(const_cast<Object*>(ref_object(o)), static_cast<Object*>(inside.object()));
    else
        list_at<Word>(r.inside).extend(inside);
}
// f of the type that the items have
template <class F>
decltype(auto) by_plain(Plain p, F&& f)
{
    switch (p) {
    case Ints: return f(std::type_identity<Int>{});
    case Floats: return f(std::type_identity<double>{});
    case Bools: return f(std::type_identity<bool>{});
    default: return f(std::type_identity<Object*>{});
    }
}
// The typed list that o refers to
Object* typed_ref_of(Object* o) { return ref_part(o).of; }
std::int64_t ref_size(const Object* o) { return own_list_size(ref_part(o).of); }
// What `is` and id() tell a typed list by: the list of dynamic code's that it is, or the typed one
const Object* identity_of_list(const Object* o)
{
    const RefPart& r = ref_part(o);
    return is_taken(r.of) ? r.home != nullptr ? r.home : r.of : snakehead::dyn::list_behind(r.of);
}
// ... of any object of typed code's
const Object* object_of_list(const Object* o) { return o != nullptr && is_gone(o) ? identity_of_list(o) : o; }
// What dynamic code is given for a list of its own that typed code took
Word given_back(Object* o)
{
    Object* const home = ref_part(o).home;
    return wp(home != nullptr ? home : o);
}
// o, or the list of dynamic code's that o stood for while it was a typed one (as_words), which is one of Anys again
Object* current(Object* o) { return o->type == &went_words && ref_part(o).back ? ref_part(o).of : o; }
// Item i of a typed list held by an Any, as an Any
Word typed_ref_item(Object* o, std::int64_t i)
{
    const RefPart& f = ref_part(o);
    const std::uint32_t e = f.im->types[f.t].a;
    switch (f.im->types[e].tag) {
    case T_LIST: case T_TUPLE: case T_TUPOF: case T_DICT: return box_dynamic(list_get(f.of, i), f.im, e);   // (a list in it by reference)
    case T_ANY: return box_field(list_get(f.of, i), f.im, e);   // (a union's too)
    default: return typed_inside(f.im, e, false) ? box_as(list_get(f.of, i), f.im, e) : any_of_item(f.of, i);
    }
}
Word lend_word(Word w, const Image* im, std::uint32_t t, Word out, Given how);
Object* take_list(Object* o, Object* made, const Image* im, std::uint32_t t, Given how);
// dyn.hand: x, a list that nothing else holds, for the operation it is given to
Word hand_word(Word x, Int levels)
{
    if (any_kind(x) == A_OBJ && x.p != nullptr && is_list_object(x.p) && !is_typed_ref(x.p))
        snakehead::dyn::hand_list(x.p, static_cast<int>(levels.value()), nframes);
    return x;
}
// dyn.holds_list and dyn.typed_list_of (dynamic.hpp): of the items' kind with a number there
constexpr TypeTag listed_items[] = {T_INT, T_FLOAT, T_BOOL, T_STR};
bool holds_list_word(Word x, Int items)
{
    if (any_kind(x) != A_OBJ || x.p == nullptr || !is_typed_ref(x.p))
        return false;
    const RefPart& f = ref_part(x.p);
    return f.im->types[f.im->types[f.t].a].tag == listed_items[items.value() - 1];
}
Word typed_list_word(Word x, Int items)
{
    if (any_kind(x) != A_OBJ || x.p == nullptr || x.p->type != &ListObject<Word>::gc_type || nframes == 0)
        return x;
    const TypeTag e = listed_items[items.value() - 1];
    // (the image has the type where a loop is written for it)
    const Image* const im = frames[nframes - 1].fn->image;
    std::uint32_t t = 0;
    while (t < im->types.size() && !(im->types[t].tag == T_LIST && im->types[im->types[t].a].tag == e))
        t++;
    if (t == im->types.size())
        return x;
    const AnyKind k = e == T_INT ? A_INT : e == T_FLOAT ? A_FLOAT : e == T_BOOL ? A_BOOL : A_OBJ;
    const std::int64_t n = list_size(x.p);
    for (std::int64_t i = 0; i < n; i++)
        if (const Word v = list_get(x.p, i); any_kind(v) != k || (e == T_STR && (v.p == nullptr || v.p->type != &StrObject::gc_type)))
            return x;
    Object* const l = new_list(static_cast<std::uint32_t>(e == T_INT ? K_I : e == T_FLOAT ? K_F : e == T_BOOL ? K_B : K_R));
    for (std::int64_t i = 0; i < n; i++) {
        Word v = list_get(x.p, i);
        (void)dyn_to(v, im, im->types[t].a, &v);
        list_append(l, v);
    }
    (void)take_list(x.p, l, im, t, Given::Read);
    return x;
}
// Whether the Any w is just `v`, a value of type t: its type and its value, so that dynamic code and typed code may both hold it. (A list is
// the same one; or one with just such items, which typed code has not taken yet)
bool just_word(Word w, const Image* im, std::uint32_t t, Word v)
{
    const TypeDesc& d = im->types[t];
    const AnyKind k = any_kind(w);
    switch (d.tag) {
    case T_INT: return k == A_INT;
    case T_FLOAT: return k == A_FLOAT;
    case T_BOOL: return k == A_BOOL;
    case T_STR: return k == A_OBJ && w.p != nullptr && w.p->type == &StrObject::gc_type;
    case T_OPT: return k == A_NONE || just_word(w, im, d.a, v);
    case T_LIST: {
        if (k != A_OBJ || w.p == nullptr || v.p == nullptr || !is_list_object(w.p))
            return false;
        if (w.p == v.p || (is_typed_ref(w.p) && ref_part(w.p).of == v.p))
            return true;
        if (is_typed_ref(w.p) || list_size(w.p) != list_size(v.p))
            return false;
        for (std::int64_t i = 0; i < list_size(w.p); i++)
            if (!just_word(list_get(w.p, i), im, d.a, list_get(v.p, i)))
                return false;
        return true;
    }
    case T_TUPLE: case T_TUPOF: {
        if (k != A_OBJ || w.p == nullptr || !is_tuple_object(w.p))
            return false;
        const std::int64_t n = tuple_size(w.p);
        if (n != (d.tag == T_TUPLE ? static_cast<std::int64_t>(d.items.size()) : list_size(v.p)))
            return false;
        for (std::int64_t i = 0; i < n; i++)
            if (!just_word(fields_of(w.p)[i], im, d.tag == T_TUPLE ? d.items[static_cast<std::size_t>(i)] : d.a, d.tag == T_TUPLE ? fields_of(v.p)[i] : list_get(v.p, i)))
                return false;
        return true;
    }
    default: return true;   // (an object, which was asked for its type; a union holds the value itself)
    }
}
bool just_item(const Object* o, Word x)
{
    const RefPart& f = ref_part(o);
    const std::uint32_t e = f.im->types[f.t].a;
    switch (f.im->types[e].tag) {
    case T_INT: case T_FLOAT: case T_BOOL: case T_STR: return just_word(x, f.im, e, x);
    default: {
        Word v;
        return dyn_to(x, f.im, e, &v) && just_word(x, f.im, e, v);
    }
    }
}
// -- what a list of dynamic code held (kinds.hpp) --
std::uint32_t basic_kind(Word x)
{
    switch (any_kind(x)) {
    case A_NONE: return Kinds::None;
    case A_BOOL: return Kinds::Bool;
    case A_INT: return Kinds::Int;
    case A_FLOAT: return Kinds::Float;
    case A_OBJ: break;
    }
    return x.p->type == &StrObject::gc_type ? Kinds::Str : is_list_object(x.p) || foreign_list(x) ? Kinds::List : is_dict_object(x.p) || foreign_dict(x) ? Kinds::Dict
        : is_set_object(x.p) && !is_frozenset_object(x.p) ? Kinds::Set : 0;
}
// (an object's, which is neither of those nor a tuple)
const Descriptor* kind_type(Word x)
{
    const VClass* const c = script_class(x);
    return c != nullptr ? c->descp : snakehead::dyn::type_of_value(to_any(x));
}
const Kinds* kinds_with_word(const Kinds* k, Word x, std::uint32_t deep = 0)
{
    if (const std::uint32_t basic = basic_kind(x); basic != 0)
        return snakehead::dyn::kinds_with(k, basic);
    if (!is_tuple_object(x.p))
        return snakehead::dyn::kinds_with(k, 0, kind_type(x));
    const auto n = static_cast<std::uint32_t>(tuple_size(x.p));
    if (n > Kinds::most_items || deep == Kinds::most_deep)
        return snakehead::dyn::kinds_with_whole_tuples(k);
    const Kinds* places[Kinds::most_items];
    for (std::uint32_t i = 0; i < n; i++)
        places[i] = kinds_with_word(snakehead::dyn::kinds_at(k, n, i), fields_of(x.p)[i], deep + 1);
    return snakehead::dyn::kinds_with_tuple(k, n, places);
}
bool kinds_know(const Kinds* k, Word x, std::uint32_t deep = 0)
{
    if (const std::uint32_t basic = basic_kind(x); basic != 0)
        return (k->basics & basic) != 0;
    if (!is_tuple_object(x.p))
        return k->n != 0 && k->has_type(kind_type(x));
    const auto n = static_cast<std::uint32_t>(tuple_size(x.p));
    if (n > Kinds::most_items || deep == Kinds::most_deep)
        return (k->lengths & Kinds::whole_tuples) != 0;
    if ((k->lengths >> n & 1) == 0)
        return false;
    for (std::uint32_t i = 0; i < n; i++)
        if (!kinds_know(k->places_of(n)[i], fields_of(x.p)[i], deep + 1))
            return false;
    return true;
}
const Kinds* kinds_of_type(const Kinds* k, const Image* im, std::uint32_t t);
const Kinds* left_of(const Object* o)
{
    if (is_typed_ref(o)) {   // (one that typed code made: what it may have in it, if it has anything)
        const RefPart& r = ref_part(o);
        return r.soft ? r.left : ref_size(o) == 0 ? nullptr : kinds_of_type(nullptr, r.im, r.im->types[r.t].a);
    }
    return is_any_list(o) ? static_cast<const ListObject<Word>*>(o)->items.left() : nullptr;
}
// Whether each of them is a value of type t
bool type_fits(const Descriptor* of, const Image* im, std::uint32_t t);
bool tuples_fit(const Kinds* k, std::uint32_t n, const Image* im, std::uint32_t t);   // (n: more than most_items: those of which nothing is known)
std::uint32_t basics_of(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return Kinds::Int;
    case T_FLOAT: return Kinds::Float | (snakehead::dyn::int_goes_as_float ? Kinds::Int : 0);
    case T_BOOL: return Kinds::Bool;
    case T_STR: return Kinds::Str;
    case T_NONE: return Kinds::None;
    case T_LIST: return Kinds::List;
    case T_DICT: return Kinds::Dict;
    case T_TUPLE: case T_TUPOF: case T_CLASS: case T_ENUM: case T_TYPE: return 0;
    case T_OPT: return Kinds::None | basics_of(im, d.a);
    case T_ANY:
        if (d.any_value() && d.items.empty())
            return ~std::uint32_t{0};
        if (d.a != 0)
            return d.a == 5 ? Kinds::Dict : 0;
        [[fallthrough]];
    case T_UNION: {
        std::uint32_t all = d.tag == T_ANY ? ~std::uint32_t{0} : 0;
        for (const std::uint32_t m : d.items)
            all |= basics_of(im, m);
        return all;
    }
    default: return ~std::uint32_t{0};
    }
}
bool type_fits(const Descriptor* of, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_INT: return snakehead::dyn::subclass_of(of, &snakehead::int_type);   // (an IntEnum's member)
    case T_STR: return snakehead::dyn::subclass_of(of, &StrObject::descriptor);
    case T_FLOAT: case T_BOOL: case T_NONE: case T_LIST: case T_DICT: return false;
    case T_TUPLE: case T_TUPOF: return of->tuple_items != nullptr || snakehead::dyn::subclass_of(of, &snakehead::tuple_type);
    case T_CLASS: return snakehead::dyn::subclass_of(of, im->classrefs[d.a].desc);
    case T_OPT: return type_fits(of, im, d.a);
    case T_UNION: return std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t m) { return type_fits(of, im, m); });
    default: return true;
    }
}
bool kinds_fit(const Kinds* k, const Image* im, std::uint32_t t)
{
    if (k == nullptr)
        return true;
    if ((k->basics & ~basics_of(im, t)) != 0)
        return false;
    for (std::uint32_t i = 0; i < k->n; i++)
        if (!type_fits(k->types[i], im, t))
            return false;
    for (std::uint32_t n = 0; n <= Kinds::most_items; n++)
        if ((k->lengths >> n & 1) != 0 && !tuples_fit(k, n, im, t))
            return false;
    return (k->lengths & Kinds::whole_tuples) == 0 || tuples_fit(k, Kinds::most_items + 1, im, t);
}
bool tuples_fit(const Kinds* k, std::uint32_t n, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    const bool known = n <= Kinds::most_items;
    switch (d.tag) {
    case T_INT: case T_FLOAT: case T_BOOL: case T_STR: case T_NONE: case T_LIST: case T_DICT: case T_CLASS: return false;
    case T_TUPOF:
        for (std::uint32_t i = 0; known && i < n; i++)
            if (!kinds_fit(k->places_of(n)[i], im, d.a))
                return false;
        return true;
    case T_TUPLE:
        if (known && n != d.items.size())
            return false;
        for (std::uint32_t i = 0; known && i < n; i++)
            if (!kinds_fit(k->places_of(n)[i], im, d.items[i]))
                return false;
        return true;
    case T_OPT: return tuples_fit(k, n, im, d.a);
    case T_UNION: return std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t m) { return tuples_fit(k, n, im, m); });
    default: return true;
    }
}
// ... with every kind that a value of type t may be of: what typed code may have put into a list of them that it changes
const Kinds* kinds_of_type(const Kinds* k, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    switch (d.tag) {
    case T_CLASS: return snakehead::dyn::kinds_with(k, 0, im->classrefs[d.a].desc);
    case T_TUPOF: return snakehead::dyn::kinds_with_whole_tuples(k);
    case T_TUPLE: {
        const auto n = static_cast<std::uint32_t>(d.items.size());
        if (n > Kinds::most_items)
            return snakehead::dyn::kinds_with_whole_tuples(k);
        const Kinds* places[Kinds::most_items];
        for (std::uint32_t i = 0; i < n; i++)
            places[i] = kinds_of_type(snakehead::dyn::kinds_at(k, n, i), im, d.items[i]);
        return snakehead::dyn::kinds_with_tuple(k, n, places);
    }
    case T_OPT: return kinds_of_type(snakehead::dyn::kinds_with(k, Kinds::None), im, d.a);
    case T_UNION:
        for (const std::uint32_t m : d.items)
            k = kinds_of_type(k, im, m);
        return k;
    default: {
        const std::uint32_t basics = d.tag == T_FLOAT ? Kinds::Float : basics_of(im, t);
        return basics == ~std::uint32_t{0} || basics == 0 ? k : snakehead::dyn::kinds_with(k, basics);
    }
    }
}
// Items i to i + n of the typed list o, by what an Any has for it, go out of it by dynamic code: their kinds are known from then on. (Ints, floats, bools
// and strs: that of all at the first time that one goes)
void note_out(Object* o, std::int64_t i, std::int64_t n)
{
    RefPart& r = ref_part(o);
    if (!r.soft || n <= 0)
        return;
    const std::uint32_t basic = r.plain == Ints ? Kinds::Int : r.plain == Floats ? Kinds::Float : r.plain == Bools ? Kinds::Bool : r.plain == Strs ? Kinds::Str : 0;
    if (basic != 0) {
        r.left = snakehead::dyn::kinds_with(r.left, basic);
        return;
    }
    const std::int64_t all = ref_size(o);
    for (const std::int64_t end = std::min(i + n, all); i < end; i++)
        if (const Word x = typed_ref_item(o, i); r.left == nullptr || !kinds_know(r.left, x))
            r.left = kinds_with_word(r.left, x);
}
bool held_others = false;   // dyn_to refused a list for what it held

// Whether two reads of an item of a typed list gave the same one: a large int, a tuple and a list are in a box made for each
bool same_read(Word x, Word y)
{
    if (x.u == y.u)
        return true;
    if (any_kind(x) != any_kind(y) || any_kind(x) == A_BOOL || any_kind(x) == A_NONE)
        return false;
    if (any_kind(x) == A_INT)
        return any_Int(x) == any_Int(y);
    if (any_kind(x) == A_FLOAT || x.p->type != y.p->type)
        return false;
    if (is_typed_ref(x.p))
        return ref_part(x.p).of == ref_part(y.p).of;
    if (!is_tuple_object(x.p) || tuple_size(x.p) != tuple_size(y.p))
        return false;
    for (std::int64_t i = 0; i < tuple_size(x.p); i++)
        if (!same_read(fields_of(x.p)[i], fields_of(y.p)[i]))
            return false;
    return true;
}
// A typed list that no typed code holds (RefPart::loose) as a list of Anys from now on: the same object, for all that have it
void loosen(Object* o)
{
    const std::int64_t n = list_size(o);
    list<Word> items;
    for (std::int64_t i = 0; i < n; i++)
        items.append(typed_ref_item(o, i));
    RefPart& r = ref_part(o);
    r.back = true;
    list_at<Word>(r.of).come_back(items, r.left);
}
// x as an item of the typed list o, or the TypeError. (o may be a list of Anys after it, and x is its item: put_item)
Word item_for(Object* o, Word x)
{
    if (ref_part(o).loose && !just_item(o, x))
        return raised() ? Word() : (loosen(o), x);
    const RefPart* const f = &ref_part(o);
    const std::uint32_t e = f->im->types[f->t].a;
    if (!snakehead::dyn::changing_typed(f->of))
        return Word();
    Word out;
    // (a member of an IntEnum: typed code would have the int)
    const bool member = f->im->types[e].tag == T_INT && any_kind(x) == A_OBJ;
    if (member || !dyn_to(x, f->im, e, &out))
        return raised() ? void() : throw_text<TypeError>("a " + type_text(f->im, f->t) + " takes no " + any_type_name(x) + " (typed code holds the list, whose hint gives its items' type)"), Word();
    return lend_word(x, f->im, e, out, Given::Keep);
}
// f of the typed list o, as a list<T>, for an operation of dynamic code on it
template <class F>
decltype(auto) by_ref(Object* o, F&& f)
{
    return visit_own_list(ref_part(o).of, static_cast<F&&>(f));
}
// A slice of the typed list o, as a list of Anys
Object* typed_part(Object* o, snakehead::Bound lo, snakehead::Bound hi, Int step)
{
    Object* const part = by_ref(o, [&](auto l) -> Object* { return l.slice(lo, hi, step).object(); });
    return raised() ? nullptr : any_list_of(box_field(wp(part), ref_part(o).im, ref_part(o).t).p);
}
// v[i] = x of a typed list, i within it, or v.append(x) (i: -1)
void put_item(Word v, std::int64_t i, Word x)
{
    if (is_typed_ref(v.p)) {
        x = item_for(v.p, x);
        if (raised())
            return;
        v.p = current(v.p);
        if (is_typed_ref(v.p)) {
            if (i >= 0)
                note_out(v.p, i, 1);
            return by_ref(v.p, [&](auto l) {
                using T = std::remove_cvref_t<decltype(l.pop())>;
                i < 0 ? l.append(from_w<T>(x)) : l.set(Int(i), from_w<T>(x));
            });
        }
    }
    return i < 0 ? list_at<Word>(v.p).append(x) : list_at<Word>(v.p).set(Int(i), x);
}
void note_part(Object* o, snakehead::Bound lo, snakehead::Bound hi, Int step)
{
    if (!ref_part(o).soft || ref_part(o).of == nullptr || step.value() == 0)
        return;
    const auto r = snakehead::slice_range(lo, hi, step, ref_size(o));
    if (r.step == 1 || ref_part(o).plain != Other)
        return note_out(o, std::min(r.start, r.start + (r.count - 1) * r.step), ref_part(o).plain == Objects && r.step != 1 ? ref_size(o) : r.count);
    for (std::int64_t k = 0; k < r.count; k++)
        note_out(o, r.start + k * r.step, 1);
}
// xs (Anys) in place of a slice of the typed list v
void splice_typed(Word v, snakehead::Bound lo, snakehead::Bound hi, Int step, const list<Word>& xs)
{
    if (is_typed_ref(v.p) && ref_part(v.p).loose)
        for (const Word x : xs)
            if (!just_item(v.p, x)) {
                loosen(v.p);
                v.p = current(v.p);
                break;
            }
    if (!is_typed_ref(v.p))   // (a list of Anys by now)
        return list_at<Word>(v.p).set_slice(lo, hi, step, xs);
    if (!snakehead::dyn::changing_typed(ref_part(v.p).of))
        return;
    list<Word> back;   // (typed words, kept by the items they are of)
    hold_raw(back);
    for (const Word x : xs) {
        back.append(item_for(v.p, x));
        if (raised())
            return;
    }
    note_part(v.p, lo, hi, step);
    by_ref(v.p, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        list<T> now;
        for (const Word x : back)
            now.append(from_w<T>(x));
        l.set_slice(lo, hi, step, now);
    });
}
void erase_typed(Word v, snakehead::Bound lo, snakehead::Bound hi, Int step)
{
    if (!is_typed_ref(v.p))
        return list_at<Word>(v.p).erase_slice(lo, hi, step);
    if (!snakehead::dyn::changing_typed(ref_part(v.p).of))
        return;
    note_part(v.p, lo, hi, step);
    by_ref(v.p, [&](auto l) { l.erase_slice(lo, hi, step); });
}
// A change of a whole typed list, by f of a list of Anys with its items, which go back into it
template <class F>
Word change_typed(Word v, F&& f)
{
    if (!snakehead::dyn::changing_typed(ref_part(v.p).of))
        return Word();
    list<Word> items;
    const std::int64_t n = list_size(v.p);
    for (std::int64_t i = 0; i < n; i++)
        items.append(typed_ref_item(v.p, i));
    if (raised())
        return Word();
    const Word r = f(wp(items.object()));
    if (raised())
        return r;
    splice_typed(v, nullptr, nullptr, Int(1), items);
    return r;
}

// A list of Anys with no items of its own, whose operations are those of the one that `aside` says (FieldListW), from now on
void stands_for(Object* o, Object* aside)
{
    snakehead::gc::before_move(o);
    (void)snakehead::stored(o, aside);
    static_cast<ListObject<Word>*>(o)->items.go(aside);
    snakehead::gc::replace_type(o->type, &went_words);
}
// The items of `made`, a typed list that nobody else has, in place of those of the list o of dynamic code, which are just the same as Anys: o is that
// typed list from now on, for all that have it. Gives the list that typed code has: o. (Or `made`, and o stands for it, where its items are kept
// in another way: of a fixed width, or words)
Object* take_list(Object* o, Object* made, const Image* im, std::uint32_t t, Given how)
{
    return visit_own_list(made, [&](auto l) -> Object* {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        constexpr bool same = std::is_same_v<T, Word> || std::is_same_v<T, Int> || std::is_same_v<T, double> || std::is_same_v<T, bool> || std::is_same_v<T, Object*>;
        Object* const f = reference_to(same ? o : made, im, t);
        RefPart& r = ref_part(f);
        r.soft = r.loose = true;
        r.left = left_of(o);
        if constexpr (same) {
            const list<Word> to = list_at<Word>(o);
            (void)to.go(to, f, l);
            if (r.plain == Other)
                snakehead::gc::replace_type(o->type, &TakenAs<Inside>::type);
            hold_list(o, how);
            return o;
        } else {
            stands_for(o, f);
            hold_list(o, how);
            return made;
        }
    });
}
// The list o of typed code as a list[Any] of typed code, whose operations ask whether its items are its own (Went): the same one, or an
// object that stands for it
Object* shared_words(Object* o)
{
    if (is_gone(o))
        return o;
    const list<Word> out;
    stands_for(out.object(), o);
    return out.object();
}
// ... and as a native takes it, which goes by the type of the object (visit_list): one that is not taken
Object* as_words(Object* o)
{
    if (o == nullptr || !is_taken(o))
        return o;
    const list<Word> out;
    stands_for(out.object(), const_cast<Object*>(ref_object(o)));
    return out.object();
}
}  // namespace
const GcType went_words = [] {
    GcType t = ListObject<Word>::gc_type;
    t.id = snakehead::detail::went_type_id;
    t.trace = [](snakehead::gc::Object* g, Tracer& tr) noexcept { static_cast<const ListObject<Word>*>(static_cast<Object*>(g))->items.trace_gone_to(tr); };
    t.trace_range = nullptr;
    return t;
}();
}  // namespace snakehead::vm
// What typed code of a list[Any] does with one whose items are a typed list's (list.hpp, Went)
namespace snakehead::dyn {
using WordsGone = Went<snakehead::vm::Word>;
// (of one that stood for a list that is one of Anys again: that list's)
bool WordsGone::known(const Kinds* k, const Word& x) noexcept { return k != nullptr && snakehead::vm::kinds_know(k, x); }
bool WordsGone::same_kind(const Word& a, const Word& b) noexcept
{
    using snakehead::vm::any_kind;
    const auto k = any_kind(a);
    return k == any_kind(b) && (k != snakehead::vm::A_OBJ || (a.p->type == b.p->type && !snakehead::vm::is_tuple_object(a.p)));
}
const Kinds* WordsGone::with(const Kinds* k, const Word& x) { return snakehead::vm::kinds_with_word(k, x); }
void WordsGone::take_left(const Object*, const Kinds*) {}   // (take_list did)
#define SNAKEHEAD_VM_CURRENT(l, ...) \
    if (Object* const now_ = snakehead::vm::current(const_cast<Object*>(l)); now_ != l) { \
        const list<Word> again = snakehead::vm::list_at<Word>(now_); \
        __VA_ARGS__; \
    }
std::int64_t WordsGone::size(const Object* l) { return snakehead::vm::ref_size(l); }
bool WordsGone::item(const Object* l, std::int64_t at, Word& out)
{
    SNAKEHEAD_VM_CURRENT(l, return again.find_shared(at, out))
    const std::int64_t n = snakehead::vm::ref_size(l), i = at < 0 ? at + n : at;
    if (i < 0 || i >= n)
        return false;
    out = snakehead::vm::typed_ref_item(const_cast<Object*>(l), i);
    return true;
}
void WordsGone::copy(const Object* l, const list<Word>& out)
{
    SNAKEHEAD_VM_CURRENT(l, return out.extend(again))
    for (std::int64_t i = 0; i < snakehead::vm::ref_size(l); i++)
        out.append(snakehead::vm::typed_ref_item(const_cast<Object*>(l), i));
}
void WordsGone::append(const Object* l, const Word& x)
{
    SNAKEHEAD_VM_CURRENT(l, return again.append(x))
    snakehead::vm::put_item(snakehead::vm::wp(l), -1, x);
}
bool WordsGone::put(const Object* l, std::int64_t at, const Word& x)
{
    SNAKEHEAD_VM_CURRENT(l, return again.store_element(at, x))
    const std::int64_t n = snakehead::vm::ref_size(l), i = at < 0 ? at + n : at;
    if (i < 0 || i >= n)
        return false;
    snakehead::vm::put_item(snakehead::vm::wp(l), i, x);
    return true;
}
bool WordsGone::take(const Object* l, std::int64_t at, Word* out)
{
    Word x;
    if (!item(l, at, x))
        return false;
    const std::int64_t i = at < 0 ? at + snakehead::vm::ref_size(l) : at;
    erase(l, Bound(Int(i)), Bound(Int(i + 1)), Int(1));
    if (out != nullptr)
        *out = x;
    return true;
}
bool WordsGone::splice(const Object* l, const Bound& lo, const Bound& hi, Int step, const list<Word>& xs, std::int64_t*, std::int64_t*)
{
    SNAKEHEAD_VM_CURRENT(l, return again.set_slice(lo, hi, step, xs), true)
    return snakehead::vm::splice_typed(snakehead::vm::wp(l), lo, hi, step, xs), true;
}
void WordsGone::erase(const Object* l, const Bound& lo, const Bound& hi, Int step)
{
    SNAKEHEAD_VM_CURRENT(l, return again.erase_slice(lo, hi, step))
    snakehead::vm::erase_typed(snakehead::vm::wp(l), lo, hi, step);
}
bool WordsGone::exchange(const Object* l, const list<Word>& was, const list<Word>& now)
{
    SNAKEHEAD_VM_CURRENT(l, return again.put_sorted(was, now))
    const std::int64_t n = snakehead::vm::ref_size(l);
    if (n != was.size().value())
        return false;
    for (std::int64_t i = 0; i < n; i++)
        if (!snakehead::vm::same_read(snakehead::vm::typed_ref_item(const_cast<Object*>(l), i), was[Int(i)]))
            return false;
    return snakehead::vm::splice_typed(snakehead::vm::wp(l), nullptr, nullptr, Int(1), now), true;
}
}  // namespace snakehead::dyn
namespace snakehead::vm {
namespace {
// What a for loop of dynamic code, iter(), enumerate() and zip() walk: a list by index (a
// str or a tuple snapshotted into one), a generator, other iterators (enumerate and
// zip step theirs one value at a time), or a dict or a set by position in its table, as CPython's
// iterators do, which raise RuntimeError where its size changed.
// An object's __getitem__(0), (1)... (its index -1 once it ended), an object with a __next__, and
// iter(f, sentinel) (src the tuple of the two).
enum DynIterKind : std::int32_t { DI_SEQ, DI_GEN, DI_ENUM, DI_ZIP, DI_RANGE, DI_MAP, DI_FILTER, DI_GETITEM, DI_NEXT, DI_CALL, DI_DICT, DI_SET };
constexpr std::int32_t strict_mode = 3;
struct DynIter : Object {
    Word src;              // the list, the generator, the inner iterator, or a tuple of them (zip)
    Word count;            // enumerate's next count, an int of any size (an Any); of a map or a filter whose
                           // function raised StopIteration in the last step, that one's args; of a dict's items the
                           // tuple that step_apart gives, or None
    std::int64_t index;    // the next position (DI_SEQ, DI_RANGE)
    std::int64_t stop, step;   // DI_RANGE's; of a dict or a set: its size at the start, and the entries left
    std::int32_t kind;
    std::int32_t mode;         // DI_DICT: 0 the keys, 1 the values, 2 the items; DI_ZIP, DI_MAP: strict_mode with strict=True
    bool back;                 // reversed(): DI_SEQ, DI_DICT and DI_GETITEM from index down to 0
    bool apart;                // while a loop that takes each value apart at once steps it (step_apart)
#if SNAKEHEAD_VM_BORDER
    Object* theirs;            // what the program that holds the VM has for it (border.inc)
#endif
};
// (one class for each name type(x) gives: the kinds of the runtime's own iterators, runtime/src/dynamic.cpp)
VClass dyniter_classes[7];
struct DynIterName {
    std::size_t at;
    const char* name;
};
constexpr DynIterName dyniter_name(DynIterKind kind)
{
    switch (kind) {
    case DI_ENUM: return {1, "enumerate"};
    case DI_ZIP: return {2, "zip"};
    case DI_MAP: return {3, "map"};
    case DI_FILTER: return {4, "filter"};
    case DI_CALL: return {5, "callable_iterator"};
    case DI_RANGE: return {6, "range_iterator"};
    default: return {0, "iterator"};
    }
}
bool is_dyniter_type(const snakehead::gc::Type* t)
{
    return reinterpret_cast<std::uintptr_t>(t) - reinterpret_cast<std::uintptr_t>(&dyniter_classes[0]) < sizeof dyniter_classes;
}
// A range object of dynamic code (range(5) as a value): the same struct, its start in index;
// iter() makes a DI_RANGE iterator of it, so that it can be walked again.
VClass range_class;

void trace_dyniter(snakehead::gc::Object* g, Tracer& t) noexcept
{
    auto* it = static_cast<DynIter*>(static_cast<Object*>(g));
    it->src.trace_fields(t);   // (Anys)
    it->count.trace_fields(t);
#if SNAKEHEAD_VM_BORDER
    t.edge(it->theirs);
#endif
}

bool is_dynamic_iterator(const Object* o) { return o->type->trace == trace_dyniter; }
// A method of a built-in type's value (add = xs.append): the same struct, its src the tuple of the
// value and the method's name
VClass native_bound_class;
bool is_native_bound(Word w) { return any_kind(w) == A_OBJ && w.p->type == &native_bound_class.gctype; }

bool is_dyniter(Word w) { return any_kind(w) == A_OBJ && is_dyniter_type(w.p->type); }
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
    adopt_new(p);
    auto* it = static_cast<DynIter*>(static_cast<Object*>(p));
    it->src = src;
    it->count = wp(nullptr);
    it->index = index;
    it->stop = it->step = 0;
    it->kind = kind;
    it->mode = 0;
    it->back = false;
    it->apart = false;
    return it;
}

// a range's length, as CPython computes it
std::uint64_t range_len(const DynIter* r) { return snakehead::dyn::range_count(r->index, r->stop, r->step); }
// Whether a list can hold what it still gives, as far as that is known: false, with the error pending
bool left_fits(const DynIter* it) { return it->kind != DI_RANGE || snakehead::dyn::range_fits(range_len(it)); }

Word new_native_bound(Word self, std::string_view name)
{
    Object* t = new_tuple(2, TREF_ANY);
    shade_word(fields_of(t)[0] = self);
    shade_word(fields_of(t)[1] = of_str(str(name)));
    return wp(new_dyniter_of(native_bound_class, "builtin_function_or_method", wp(t), DI_SEQ, 0));
}

// the same values
bool ranges_equal(Object* a, Object* b)
{
    const auto *x = static_cast<const DynIter*>(a), *y = static_cast<const DynIter*>(b);
    const std::uint64_t n = range_len(x);
    return n == range_len(y) && (n == 0 || (x->index == y->index && (n == 1 || x->step == y->step)));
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

bool is_dict_a(Word w) { return any_kind(w) == A_OBJ && is_a_dict(w.p); }
dict<AnyKey, Word> dict_a(Word w) { return dict<AnyKey, Word>::of_object(static_cast<VDictA*>(w.p)); }

// A new key of one that typed code takes as its dict[str, Any] is a str
// (else the TypeError is pending, and the answer false)
#if SNAKEHEAD_VM_LOADING
bool held_takes(const HeldDict* h, Object* d, Word key, Word* x);
bool held_item(Word* x, const Image* im, std::uint32_t t, Given how);
#endif
// Whether d, a dict that typed code holds, takes the entry; *x then as it holds it. Nothing is raised for one that it does not take
bool held_as_is([[maybe_unused]] const Object* d, [[maybe_unused]] Word key, [[maybe_unused]] Word* x)
{
#if SNAKEHEAD_VM_LOADING
    const HeldDict* const h = held_dict(d);
    return h != nullptr && held_item(&key, h->im, h->im->types[h->t].b, Given::Keep) && held_item(x, h->im, h->im->types[h->t].str_fn, Given::Keep);
#else
    return false;
#endif
}
// ... each entry of `other` as it is there
bool held_all([[maybe_unused]] Word d, [[maybe_unused]] Word other)
{
#if SNAKEHEAD_VM_LOADING
    if (held_dict(d.p) != nullptr) {
        for (auto [k, v] : dict<AnyKey, Word>::of_object(static_cast<VDictA*>(other.p)).items())
            if (Word x = v; !held_as_is(d.p, k.w, &x) || x.u != v.u)
                return false;
        return true;
    }
#endif
    return false;
}
bool check_dict_a_key(const Object* d, Word key, [[maybe_unused]] Word* x = nullptr)
{
#if SNAKEHEAD_VM_LOADING
    if (const HeldDict* const h = held_dict(d); h != nullptr) [[unlikely]]
        return held_takes(h, const_cast<Object*>(d), key, x);
#endif
    if (!is_dict_a_strs(d) || (any_kind(key) == A_OBJ && key.p != nullptr && key.p->type == &StrObject::gc_type))
        return true;
    // (an object that equals a key there is, as a StrEnum's member: that one stays the key)
    if (dict<AnyKey, Word>::of_object(static_cast<VDictA*>(const_cast<Object*>(d))).contains(AnyKey{key}))
        return true;
    if (raised())
        return false;
    throw_text<TypeError>(std::string("this dict takes str keys only, not ") + any_type_name(key) + ": typed code holds it as a dict[str, Any] (give typed code dict(...) of it)");
    return false;
}
void set_dict_a(Object* d, Word key, Word x)
{
    if (check_dict_a_key(d, key, &x))
        if (x = value_for_dict(d, x); !raised())
            dict<AnyKey, Word>::of_object(static_cast<VDictA*>(d)).set(AnyKey{key}, x);
}

std::int64_t py_hash(Word w, const char* as);

// CPython's hash (the set code below)
#if SNAKEHEAD_VM_BORDER
std::uint64_t hash_key(const AnyKey& k)
{
    SNAKEHEAD_VM_WALK();
    return static_cast<std::uint64_t>(py_hash(k.w, "dict key"));
}
// of an element for a set's table
std::int64_t hash_element(Word key)
{
    SNAKEHEAD_VM_WALK();
    return py_hash(key, "set element");
}
#else
std::uint64_t hash_key(const AnyKey& k) { return static_cast<std::uint64_t>(py_hash(k.w, "dict key")); }
#define hash_element(key) py_hash(key, "set element")
#endif

bool dyn_compare(DOp op, Word a, Word b);
bool same_nan(Word a, Word b);
// keys equal as CPython's dict compares them: the same object, or == (a class's __eq__)
#if SNAKEHEAD_VM_BORDER
bool key_equal(const AnyKey& a, const AnyKey& b)
{
    SNAKEHEAD_VM_WALK();
    return a.w.u == b.w.u || dyn_compare(DOp::Eq, a.w, b.w) || same_nan(a.w, b.w);
}
#else
bool key_equal(const AnyKey& a, const AnyKey& b) { return a.w.u == b.w.u || dyn_compare(DOp::Eq, a.w, b.w) || same_nan(a.w, b.w); }
#endif

bool same_object(const AnyKey& a, const AnyKey& b) { return a.w.u == b.w.u; }

std::string repr_text(const AnyKey& k) { return any_text(k.w, false); }

int dicts_equal(Object* a, Object* b)
{
    SNAKEHEAD_VM_HOLD(a);
#if SNAKEHEAD_VM_BORDER
    const Holding holding_b(b);
#endif
    auto is_dyn_dict = [](Object* o) { return is_a_dict(o) || is_dict_s(o); };
    if (!is_dyn_dict(a) || !is_dyn_dict(b))
        return -1;
    const CompareDepth depth;
    if (raised())
        return 0;
    // each entry of a looked up in b, by the hash a keeps, as CPython's dict_equal
    const auto in = [](Object* d, Word key, const std::int64_t* hash) -> const Word* {
        if (is_a_dict(d)) {
            const auto& table = static_cast<VDictA*>(d)->table;
            const std::int64_t at = hash != nullptr ? table.find(AnyKey{key}, *hash) : table.find(AnyKey{key});
            return at < 0 ? nullptr : &table.entries[static_cast<std::size_t>(at)].value;
        }
        if (any_kind(key) != A_OBJ || key.p == nullptr || key.p->type != &StrObject::gc_type)
            return nullptr;
        return dict<str, Word>::of_object(static_cast<VDictS*>(d)).find(as_str(key));
    };
    const auto size = [](Object* d) { return is_a_dict(d) ? static_cast<VDictA*>(d)->table.used : static_cast<VDictS*>(d)->table.used; };
    if (size(a) != size(b))
        return 0;
    const auto same = [&](Word key, Word value, const std::int64_t* hash) {
        const Word* other = in(b, key, hash);
        return other != nullptr && any_same(value, *other);
    };
    if (is_a_dict(a)) {
        const auto& entries = static_cast<VDictA*>(a)->table.entries;
        for (std::size_t i = 0; i < entries.size(); ++i) {
            const auto e = entries[i];
            if (e.live && !same(e.key.w, e.value, &e.hash))
                return 0;
        }
    } else {
        const auto& entries = static_cast<VDictS*>(a)->table.entries;
        for (std::size_t i = 0; i < entries.size(); ++i) {
            const auto e = entries[i];
            if (e.live && !same(of_str(e.key), e.value, nullptr))
                return 0;
        }
    }
    return 1;
}

// A str or an int of 48 bits in a dict of dynamic code, at once: its hash and == run no code and raise nothing. The
// hash and the position (-1: none); at is `ask` where the general way must look (as dynamic.cpp's place_of).
using AnyTable = snakehead::detail::HashedTable<AnyKey, Word>;
struct Place {
    std::int64_t at, hash;
};
// The hash of a plain value, or of a tuple of them (coordinates, a memo's arguments), at once: a small int, a float, a
// bool, None, a str. false: another value, which hash_of asks
bool plain_hash(Word w, std::int64_t* h, int deep = 4)
{
    if (anyw::is_int48(w)) {
        const std::int64_t v = static_cast<std::int64_t>(w.u << 16) >> 16;
        *h = v == -1 ? -2 : v;
        return true;
    }
    if (w.u == anyw::none)
        return *h = snk_hash_none, true;
    if (w.u == anyw::false_ || w.u == anyw::true_)
        return *h = w.u == anyw::true_ ? 1 : 0, true;
    if (!anyw::is_ref(w))
        return *h = snk_hash_double(any_float(w)), true;
    if (w.p->type == &StrObject::gc_type) {
        *h = static_cast<const StrObject*>(w.p)->kept_hash();
        if (*h == 0)
            *h = snakehead::detail::hash_text(as_str(w));
        return true;
    }
    if (!is_tuple_object(w.p) || deep == 0)
        return false;
    std::uint64_t acc = snk_hash_tuple_start;
    const std::int64_t n = tuple_size(w.p);
    const Word* const items = fields_of(w.p);
    for (std::int64_t i = 0; i < n; ++i) {
        std::int64_t lane;
        if (!plain_hash(items[i], &lane, deep - 1))
            return false;
        acc = snk_hash_tuple_add(acc, lane);
    }
    *h = snk_hash_tuple_end(acc, static_cast<std::uint64_t>(n));
    return true;
}
inline int same_plain(Word a, Word b);
// Whether two of those are the same key: 1, 0, or -1 where only any_same can tell
int same_key_plain(Word a, Word b, int deep = 4)
{
    if (a.u == b.u)
        return 1;
    if (a.u == anyw::none || b.u == anyw::none || !anyw::is_ref(a) || !anyw::is_ref(b) || !is_tuple_object(a.p) || !is_tuple_object(b.p))
        return same_plain(a, b);
    if (deep == 0)
        return -1;
    const std::int64_t n = tuple_size(a.p);
    if (n != tuple_size(b.p))
        return 0;
    // (in their order, as CPython compares them: an item that only any_same can tell may be the program's)
    for (std::int64_t i = 0; i < n; ++i)
        if (const int same = same_key_plain(fields_of(a.p)[i], fields_of(b.p)[i], deep - 1); same != 1)
            return same;
    return 1;
}

// ... of a tuple of these n items, which need not be made; -2 (`ask`) where an item's hash or == may be the program's
Place place_of_items(const AnyTable& t, const Word* items, std::int64_t n)
{
    std::uint64_t acc = snk_hash_tuple_start;
    for (std::int64_t i = 0; i < n; ++i) {
        const Word w = items[i];
        std::int64_t lane;
        if (anyw::is_int48(w)) {
            lane = static_cast<std::int64_t>(w.u << 16) >> 16;
            lane = lane == -1 ? -2 : lane;
        } else if (!plain_hash(w, &lane, 3))
            return {AnyTable::ask, 0};
        acc = snk_hash_tuple_add(acc, lane);
    }
    const std::int64_t hash = snk_hash_tuple_end(acc, static_cast<std::uint64_t>(n));
    return {t.find_at_once(hash, [&](const AnyKey& held) {
        if (held.w.u == anyw::none || !anyw::is_ref(held.w))
            return 0;
        if (!is_tuple_object(held.w.p)) [[unlikely]]
            return held.w.p->type == &StrObject::gc_type ? 0 : -1;
        const Word* const x = fields_of(held.w.p);
        if (x == items)
            return 1;
        if (tuple_size(held.w.p) != n)
            return 0;
        for (std::int64_t i = 0; i < n; ++i)
            if (x[i].u != items[i].u)
                if (const int same = anyw::is_int48(x[i]) && anyw::is_int48(items[i]) ? 0 : same_key_plain(x[i], items[i], 3); same != 1)
                    return same;
        return 1;
    }), hash};
}

inline Place place_of(const AnyTable& t, Word key)
{
    if (anyw::is_int48(key)) {
        const std::int64_t v = static_cast<std::int64_t>(key.u << 16) >> 16, h = v == -1 ? -2 : v;
        if constexpr (snakehead::detail::word_bits == 64)
            return {t.find_at_once(h, [&](const AnyKey& held) { return held.w.u == key.u ? 1 : anyw::is_int48(held.w) ? 0 : -1; }), h};
    } else if (key.u != anyw::none && anyw::is_ref(key) && key.p->type == &StrObject::gc_type) {
        const auto* const k = static_cast<const StrObject*>(key.p);
        std::int64_t h = k->kept_hash();
        if (h == 0)
            h = snakehead::detail::hash_text(as_str(key));
        return {t.find_at_once(h, [&](const AnyKey& held) {
            if (held.w.u == key.u)
                return 1;
            if (anyw::is_int48(held.w))
                return 0;
            if (held.w.u == anyw::none || !anyw::is_ref(held.w) || held.w.p->type != &StrObject::gc_type)
                return -1;
            const auto* const x = static_cast<const StrObject*>(held.w.p);
            return x->size == k->size && std::memcmp(x->data(), k->data(), k->size) == 0 ? 1 : 0;
        }), h};
    }
    if (key.u != anyw::none && anyw::is_ref(key) && is_tuple_object(key.p))
        return place_of_items(t, fields_of(key.p), tuple_size(key.p));
    if (std::int64_t h; plain_hash(key, &h))
        return {t.find_at_once(h, [&](const AnyKey& held) { return same_key_plain(held.w, key); }), h};
    return {AnyTable::ask, 0};
}
// d[key] = x at its place there
inline void put_at(AnyTable& t, const Place& p, Word key, Word x)
{
    (void)stored(&t, x);
    if (p.at >= 0) {
        t.entries.in_place(static_cast<std::size_t>(p.at)).value = x;
        return;
    }
    (void)stored(&t, key);
    (void)t.put(-1, static_cast<std::uint64_t>(p.hash), AnyKey{key}, x);
}

// a dict of dynamic code's keys, values or (key, value) tuples, as a list
Word dict_a_list(Word d, int what)
{
    list<Word> out;
    SNAKEHEAD_VM_HOLD(d.p);
    for (auto [k, v] : dict_a(d).items()) {
        if (what == 0)
            out.append(k.w);
        else if (what == 1)
            out.append(v);
        else {
            Object* t = new_tuple(2, TREF_ANY);
            shade_word(fields_of(t)[0] = k.w);
            shade_word(fields_of(t)[1] = v);
            out.append(wp(t));
        }
    }
    return wp(out.object());
}

// -- sets of dynamic code: CPython's table (Objects/setobject.c) -----------------------------
// A set keeps CPython's open-addressed table of (key, hash) slots, probed, resized and merged
// as setobject.c does, with CPython's hashes of None, bool, int, float and tuple: so a set of
// them iterates and prints in CPython's order (a str's under the same seed). A set is an object of five words (its table, fill, used,
// mask and pop's finger), its table an object of two words a slot (the key, then its hash).

constexpr std::uint64_t SLOT_EMPTY = 2, SLOT_DUMMY = 3;
constexpr std::uint64_t UNBOUND = 4;   // a local of dynamic code before its first assignment   // words no Any is (None 0, bools 6 and 7)
constexpr std::uint64_t LINEAR_PROBES = 9;
enum : int { SF_TABLE, SF_FILL, SF_USED, SF_MASK, SF_FINGER, SF_N };
VClass set_class, settable_class, frozenset_class;   // (a frozenset: a set's layout, hashable)
// Jobs (SPEC.md 5.3) as the VM runs them: each at its submit, on the caller's thread (the
// deterministic mode). An executor is one word (shut down: 1); a Future three: its state (1 a
// value, 2 an exception), the value (a register's word of the function's return type, marked
// conservatively) and the exception.
VClass executor_class, future_class;

// An object of Words: a set (its table, then counts), a set's table (an Any key, or
// SLOT_EMPTY or SLOT_DUMMY, then its hash, in each pair) or a dict view (its dict, an Any)
void trace_words(snakehead::gc::Object* g, Tracer& t) noexcept
{
    auto* o = static_cast<Object*>(g);
    Word* f = fields_of(o);
    const std::uint32_t n = static_cast<VObj*>(o)->nfields;
    if (o->type == &set_class.gctype || o->type == &frozenset_class.gctype)
        f[SF_TABLE].trace_fields(t);
    else if (o->type == &future_class.gctype) {
        mark_raw(t, f[1]);
        f[2].trace_fields(t);
    }
    else if (o->type == &settable_class.gctype)
        for (std::uint32_t i = 0; i < n; i += 2)
            f[i].trace_fields(t);
    else
        for (std::uint32_t i = 0; i < n; i++)
            f[i].trace_fields(t);
}

// the class of objects of words, set up the first time
void words_class(VClass& c, const char* name)
{
    if (c.gctype.trace == nullptr) {
        c.name = name;
        c.module = "builtins";
        c.field_offset = align8(sizeof(VObj));
        c.gctype.trace = trace_words;
        c.gctype.extension = &c.desc;
        c.desc = Descriptor{name, nullptr, &c.gctype, "builtins", 0, Kind::Class, 0, 0, 0, nullptr};
    }
}

// an object of n words, each `fill`
Object* new_words(VClass& c, const char* name, std::uint32_t n, std::uint64_t fill)
{
    words_class(c, name);
    void* p = snakehead::allocate(c.field_offset + n * sizeof(Word));
    const snakehead::gc::Type* t = &c.gctype;
    std::memcpy(p, &t, sizeof t);
    adopt_new(p);
    static_cast<VObj*>(p)->nfields = n;
    Word* f = fields_of(static_cast<Object*>(p));
    for (std::uint32_t i = 0; i < n; i++)
        f[i].u = fill;
    return static_cast<Object*>(p);
}

bool is_set_object(const Object* o) { return o->type == &set_class.gctype || o->type == &frozenset_class.gctype; }
bool is_frozenset_object(const Object* o) { return o->type == &frozenset_class.gctype; }
bool is_set(Word w) { return any_kind(w) == A_OBJ && is_set_object(w.p); }
inline Word* sf(Object* s) { return fields_of(s); }
inline Word* st(Object* s) { return fields_of(sf(s)[SF_TABLE].p); }
std::int64_t set_used(Object* s) { return sf(s)[SF_USED].i; }

Object* new_set_table(std::uint64_t size)
{
    words_class(settable_class, "settable");
    void* const p = snakehead::allocate(settable_class.field_offset + 2 * size * sizeof(Word));   // (zeroed)
    const snakehead::gc::Type* const type = &settable_class.gctype;
    std::memcpy(p, &type, sizeof type);
    adopt_new(p);
    static_cast<VObj*>(p)->nfields = static_cast<std::uint32_t>(2 * size);
    Word* const f = fields_of(static_cast<Object*>(p));
    for (std::uint64_t i = 0; i < size; i++)
        f[2 * i].u = SLOT_EMPTY;
    return static_cast<Object*>(p);
}

// a set made a frozenset (one no one else holds yet)
Object* freeze(Object* s)
{
    words_class(frozenset_class, "frozenset");
    s->type = &frozenset_class.gctype;
    return s;
}
// a new set's result as so's kind: a frozenset of a frozenset's operation
inline Object* like(const Object* so, Object* r) { return is_frozenset_object(so) && !is_frozenset_object(r) ? freeze(r) : r; }

Object* new_set(std::uint64_t size = 8)
{
    Object* table = new_set_table(size);
#if SNAKEHEAD_VM_BORDER   // (room for the runtime's: border.inc)
    Object* s = new_words(set_class, "set", static_cast<std::uint32_t>(snakehead::dyn::border::set_size() / sizeof(Word)), 0);
#else
    Object* s = new_words(set_class, "set", SF_N, 0);
#endif
    sf(s)[SF_TABLE] = wp(table);
    sf(s)[SF_MASK].u = size - 1;
    return s;
}

// (CPython's hashes: snakehead/core/hash.hpp)

int dview_kind(const Object* o);

using snakehead::detail::Few;   // (few.hpp)
using Names = Few<std::string_view>;
const Names no_names;
#if SNAKEHEAD_VM_BORDER
// "name/k1,k2", as a call with keywords is written
std::string with_names(std::string_view name, const Names& kws)
{
    std::string s(name);
    for (std::size_t i = 0; i < kws.size(); i++)
        s += (i == 0 ? "/" : ",") + std::string(kws[i]);
    return s;
}
#endif

const VClass* script_class(Word w);
const Func* find_method(const VClass* c, std::string_view name);
const Func* seen_method(const VClass* c, std::string_view name);
bool is_property(const VClass* c, std::string_view name);
bool hidden_methods(const VClass* c);
Word dyn_call(const Func* f, Word* args, std::uint32_t n, std::uint32_t skip, const Names& kws);
Word* items_of(Object* l);

std::int64_t frozenset_hash(Object* s);

// The __hash__ of class c: the nearest class's that has one, unless a class below it writes (or, a
// dataclass, generates) an __eq__ alone, which sets its __hash__ to None in CPython
const Func* hash_method(const VClass* c)
{
    while (c != nullptr) {
        bool eq = false;
        for (const auto& [n, f] : c->methods) {
            if (n == "__hash__")
                return f;
            eq = eq || n == "__eq__";
        }
        const Descriptor* b = c->descp->base;
        const VClass* above = b != nullptr && b->type != nullptr && b->type->trace == trace_vobj ? reinterpret_cast<const VClass*>(b->type) : nullptr;
        if (eq || (c->dataclass_eq && (above == nullptr || !above->dataclass_eq || above->eq_fields != c->eq_fields)))
            return nullptr;
        c = above;
    }
    return nullptr;
}

// hash(w), false (and the type in *bad) for an unhashable one; true too with an exception pending
bool is_bound(Word w) { return any_kind(w) == A_OBJ && w.p->type == &fn_class_gctype() && static_cast<const FnObj*>(w.p)->self_ != nullptr; }

// Whether two objects are equal that are no containers and no class's: ranges of the same values, the
// same method of the same object; -1 for others
// a bytes or a bytearray (their operations: dynamic_bytes.cpp, for both engines)
inline bool is_bytes_w(Word w) { return any_kind(w) == A_OBJ && is_bytes_like(w.p); }
// an array.array (dynamic_array.cpp, for both engines)
inline bool is_array_w(Word w) { return any_kind(w) == A_OBJ && is_array(w.p); }

int value_equal(Word a, Word b)
{
    if (is_range(a) && is_range(b)) {
        const auto *x = static_cast<const DynIter*>(a.p), *y = static_cast<const DynIter*>(b.p);
        const std::uint64_t n = range_len(x);
        return n == range_len(y) && (n == 0 || (x->index == y->index && (n == 1 || x->step == y->step))) ? 1 : 0;
    }
    if (is_bound(a) && is_bound(b)) {
        const auto *x = static_cast<const FnObj*>(a.p), *y = static_cast<const FnObj*>(b.p);
        return x->fn == y->fn && x->self_ == y->self_ && x->ncap == y->ncap
               && (x->ncap == 0 || std::memcmp(const_cast<FnObj*>(x)->caps(), const_cast<FnObj*>(y)->caps(), x->ncap * sizeof(Word)) == 0);
    }
    if (is_native_bound(a) && is_native_bound(b)) {   // (its value and the method's name)
        const Word x = static_cast<const DynIter*>(a.p)->src, y = static_cast<const DynIter*>(b.p)->src;
        const Word s = fields_of(x.p)[0], t = fields_of(y.p)[0];
        return (s.u == t.u || (is_typebox(s) && is_typebox(t) && fields_of(s.p)[0].u == fields_of(t.p)[0].u)) && any_equal(fields_of(x.p)[1], fields_of(y.p)[1]) ? 1 : 0;
    }
    return -1;
}

// w as a tuple of Anys where it is an object of a NamedTuple class (image version 26), else w
Word as_tuple_w(Word w);
bool is_namedtuple_w(Word w);

bool hash_of(Word w, std::int64_t* out, const char** bad)
{
    if (plain_hash(w, out))
        return true;
    SNAKEHEAD_VM_DEFER(foreign(w), hash_foreign(w, out))
    if (nested_check())
        return true;
    switch (any_kind(w)) {
    case A_NONE: *out = snk_hash_none; return true;
    case A_BOOL: *out = w.u == anyw::true_ ? 1 : 0; return true;
    case A_INT: *out = hash_int(any_Int(w)).value(); return true;
    case A_FLOAT: *out = snk_hash_double(any_float(w)); return true;
    case A_OBJ: break;
    }
    Object* o = w.p;
    if (o->type == &StrObject::gc_type) {
        *out = snakehead::detail::hash_text(as_str(w));   // (CPython's under the same seed)
        return true;
    }
    if (is_typebox(o)) {   // a type object: by its class
        *out = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(snakehead::dyn::type_identity(reinterpret_cast<const Descriptor*>(fields_of(o)[0].p))) >> 4);
        return true;
    }
    if (const EnumBox* e = enum_box(w)) {   // Enum.__hash__: its name's; an IntEnum's or a StrEnum's value's
        Word v;
        if (enum_box_value(e, &v))
            return hash_of(v, out, bad);
        const TypeDesc& d = e->im->types[e->t];
        *out = snakehead::detail::hash_text(as_str(e->im->consts[d.items[2 * e->pos]]));
        return true;
    }
    // a dataclass's generated __hash__: its eq fields' (boxed) as a tuple of them hashes
    const VClass* dc = script_class(w);
    const bool by_fields = dc != nullptr && dc->dataclass_hash;
    if (is_tuple_object(o) || by_fields) {
        std::uint64_t acc = snk_hash_tuple_start;
        const std::int64_t n = by_fields ? static_cast<std::int64_t>(dc->eq_fields.size()) : tuple_size(o);
        for (std::int64_t i = 0; i < n; i++) {
            std::int64_t lane;
            const Word item = by_fields ? box_as(field_value(o, dc->eq_fields[i]), dc->image, dc->field_types[dc->eq_fields[i]]) : fields_of(o)[i];
            if (!hash_of(item, &lane, bad))
                return false;
            if (raised())
                return true;
            acc = snk_hash_tuple_add(acc, lane);
        }
        *out = snk_hash_tuple_end(acc, static_cast<std::uint64_t>(n));
        return true;
    }
    if (is_range(w)) {   // the tuple (length, first, step), None for what an empty or a one-value range has not
        const auto* r = static_cast<const DynIter*>(o);
        const std::uint64_t n = range_len(r);
        Object* t = new_tuple(3, TREF_ANY);
        shade_word(fields_of(t)[0] = box_int(snakehead::dyn::range_size(n)));
        shade_word(fields_of(t)[1] = n == 0 ? wp(nullptr) : box_int(r->index));
        shade_word(fields_of(t)[2] = n <= 1 ? wp(nullptr) : box_int(r->step));
        return hash_of(wp(t), out, bad);
    }
    if (is_frozenset_object(o)) {
        *out = frozenset_hash(o);
        return true;
    }
    if (o->type == &BytesObject::gc_type) {   // CPython's, as a str of the same bytes hashes
        *out = snakehead::hash_bytes(bytes::of_object(static_cast<BytesObject*>(o))).value();
        return true;
    }
    if (is_list_object(o) || is_dict_object(o) || is_set_object(o) || dview_kind(o) >= 0 || o->type == &ByteArrayObject::gc_type || is_array(o)) {
        *bad = is_array(o) ? "array.array" : any_type_name(w);
        return false;
    }
    // a class's own __hash__; one with __eq__ and no __hash__ is unhashable (CPython sets its
    // __hash__ to None)
    if (const VClass* c = script_class(w); c != nullptr) {
        if (const Func* f = hash_method(c)) {
            Word self = w;
            const Word r = dyn_call(f, &self, 1, 1, {});
            if (raised())
                return true;
            if (any_kind(r) != A_INT && any_kind(r) != A_BOOL)
                return throw_text<TypeError>("__hash__ method should return an integer"), true;
            *out = any_kind(r) == A_BOOL ? (r.u == anyw::true_ ? 1 : 0) : snakehead::detail::hash_word(any_Int(r));
            return true;
        }
        if (find_method(c, "__eq__") != nullptr || c->dataclass_eq) {   // (a dataclass's eq without its hash)
            *bad = any_type_name(w);
            return false;
        }
    }
    if (is_native_bound(w)) {   // by its value, or its class, and its name
        const Word* bound = fields_of(static_cast<const DynIter*>(o)->src.p);
        std::int64_t of = 0;
        if (any_kind(bound[0]) == A_OBJ && !is_typebox(bound[0].p))
            of = snakehead::identity_hash(bound[0].p);
        else if (!hash_of(bound[0], &of, bad))
            return false;
        *out = snk_hash_fix(of ^ snakehead::detail::hash_text(as_str(bound[1])));
        return true;
    }
    if (is_bound_method(o)) {   // by its object and its function
        const auto* m = static_cast<const FnObj*>(o);
        *out = snk_hash_fix(snakehead::identity_hash(m->self_) ^ static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(m->fn) >> 4));
        return true;
    }
    // object.__hash__: from the object's identity number, which a compaction keeps (builtins.hpp)
    *out = snk_hash_fix(snakehead::identity_hash(o));
    return true;
}

// hash(w) as a dict key or set element (`as`): CPython's TypeError for an unhashable one
std::int64_t py_hash(Word w, const char* as)
{
    std::int64_t h;
    const char* bad = nullptr;
    if (!hash_of(w, &h, &bad))
        return throw_text<TypeError>(as == nullptr ? std::string("unhashable type: '") + bad + "'" : std::string("cannot use '") + any_tp_name(w) + "' as a " + as + " (unhashable type: '" + bad + "')"), 0;
    return h;
}

// the built-in hash()
std::int64_t hash_builtin(Word w)
{
    std::int64_t h;
    const char* bad = nullptr;
    if (!hash_of(w, &h, &bad))
        return throw_text<TypeError>(std::string("unhashable type: '") + bad + "'"), 0;
    if (raised())
        return 0;
    return h;
}

// -- the table --

// whether s still has the table of this mask that a search began in (CPython's table of eight slots is in the
// set itself: one made anew is at the same place, and only the slot compared tells)
bool same_table(Object* s, const Object* table, std::uint64_t mask) { return sf(s)[SF_MASK].u == mask && (mask == 7 || sf(s)[SF_TABLE].p == table); }

// the slot of key (hash h): its own, or the empty slot that ends the search (0 with an exception pending)
std::uint64_t set_lookkey(Object* s, Word key, std::int64_t h)
{
    SNAKEHEAD_VM_WALK();
again:   // from the start when an __eq__ made the table anew or changed the slot, as CPython's
    Object* const table = sf(s)[SF_TABLE].p;
    const std::uint64_t mask = sf(s)[SF_MASK].u;
    std::uint64_t perturb = static_cast<std::uint64_t>(h), i = perturb & mask;
    for (;;) {
        const Object* table = sf(s)[SF_TABLE].p;
        Word* t = st(s);
        std::uint64_t probes = i + LINEAR_PROBES <= mask ? LINEAR_PROBES : 0, j = i;
        for (;;) {
            const Word k = t[2 * j];
            if (k.u == SLOT_EMPTY)
                return j;
            if (t[2 * j + 1].i == h && k.u != SLOT_DUMMY) {
                const int same = same_key_plain(k, key);
                if (same >= 0) {
                    if (same != 0)
                        return j;
                    goto next;
                }
                const bool equal = any_same(k, key);
                if (raised())
                    return 0;
                if (!same_table(s, table, mask) || (t = st(s))[2 * j].u != k.u)
                    goto again;
                if (equal)
                    return j;
            }
        next:
            if (probes-- == 0)
                break;
            j++;
        }
        perturb >>= 5;
        i = (i * 5 + 1 + perturb) & mask;
    }
}

bool set_has_h(Object* s, Word key, std::int64_t h)
{
    const std::uint64_t j = set_lookkey(s, key, h);   // (first: an __eq__ may make the table anew)
    return !raised() && st(s)[2 * j].u != SLOT_EMPTY;
}
// (dynamic.cpp's looked_hash: a set is looked for as the frozenset of its elements)
std::int64_t looked_hash(Word key)
{
    return is_set(key) && !is_frozenset_object(key.p) ? frozenset_hash(key.p) : hash_element(key);
}
bool set_has(Object* s, Word key)
{
    const std::int64_t h = looked_hash(key);
    return !raised() && set_has_h(s, key, h);
}

void set_insert_clean(Word* t, std::uint64_t mask, Word key, std::int64_t h)
{
    const std::size_t e = snakehead::detail::set_clean_slot(mask, h, [&](std::size_t j) { return t[2 * j].u == SLOT_EMPTY; });
    shade_word(t[2 * e] = key);
    t[2 * e + 1].i = h;
}

void set_resize(Object* s, std::int64_t minused)
{
    std::uint64_t size = 8;
    while (size <= static_cast<std::uint64_t>(minused))
        size <<= 1;
    const std::uint64_t oldmask = sf(s)[SF_MASK].u;
    if (size == 8 && oldmask == 7 && sf(s)[SF_FILL].i == set_used(s))
        return;   // no dummies, so nothing to do
    Object* old = sf(s)[SF_TABLE].p;
    Object* table = new_set_table(size);
    const Word* ot = fields_of(old);
    Word* nt = fields_of(table);
    for (std::uint64_t i = 0; i <= oldmask; i++)
        if (ot[2 * i].u != SLOT_EMPTY && ot[2 * i].u != SLOT_DUMMY)
            set_insert_clean(nt, size - 1, ot[2 * i], ot[2 * i + 1].i);
    sf(s)[SF_TABLE] = wp(table);
    sf(s)[SF_MASK].u = size - 1;
    sf(s)[SF_FILL].i = set_used(s);
}

void set_add_h(Object* s, Word key, std::int64_t h)
{
    SNAKEHEAD_VM_WALK();
again:   // (as set_lookkey's; an equal element ends the search first, as in CPython's set_add_entry)
    Object* const table = sf(s)[SF_TABLE].p;
    const std::uint64_t mask = sf(s)[SF_MASK].u;
    std::uint64_t perturb = static_cast<std::uint64_t>(h), i = perturb & mask;
    std::int64_t freeslot = -1;
    std::uint64_t at = 0;
    for (bool found = false; !found;) {
        const Object* table = sf(s)[SF_TABLE].p;
        Word* t = st(s);
        std::uint64_t probes = i + LINEAR_PROBES <= mask ? LINEAR_PROBES : 0, j = i;
        for (;;) {
            const Word k = t[2 * j];
            if (k.u == SLOT_EMPTY) {
                at = j;
                found = true;
                break;
            }
            if (t[2 * j + 1].i == h) {
                const int same = same_key_plain(k, key);
                if (same > 0 || (same < 0 && (any_same(k, key) || raised())))
                    return;   // there already
                if (!same_table(s, table, mask) || (t = st(s))[2 * j].u != k.u)
                    goto again;
            } else if (k.u == SLOT_DUMMY) {
                freeslot = static_cast<std::int64_t>(j);
            }
            if (probes-- == 0)
                break;
            j++;
        }
        perturb >>= 5;
        i = (i * 5 + 1 + perturb) & mask;
    }
    Word* f = sf(s);
    Word* t = st(s);
    if (freeslot >= 0) {   // a dummy's slot
        if (t[2 * freeslot].u != SLOT_DUMMY)   // an __eq__ took it
            goto again;
        shade_word(t[2 * freeslot] = key);
        t[2 * freeslot + 1].i = h;
        f[SF_USED].i++;
        return;
    }
    shade_word(t[2 * at] = key);
    t[2 * at + 1].i = h;
    f[SF_FILL].i++;
    f[SF_USED].i++;
    if (static_cast<std::uint64_t>(f[SF_FILL].i) * 5 < mask * 3)
        return;
    set_resize(s, f[SF_USED].i > 50000 ? f[SF_USED].i * 2 : f[SF_USED].i * 4);
}

void set_add(Object* s, Word key)
{
    const std::int64_t h = hash_element(key);
    if (raised())
        return;
    set_add_h(s, key, h);
}

bool set_discard_h(Object* s, Word key, std::int64_t h)
{
    const std::uint64_t j = set_lookkey(s, key, h);
    if (raised())
        return false;
    Word* t = st(s);
    if (t[2 * j].u == SLOT_EMPTY)
        return false;
    t[2 * j].u = SLOT_DUMMY;
    t[2 * j + 1].i = -1;
    sf(s)[SF_USED].i--;
    return true;
}

bool set_discard(Object* s, Word key)
{
    const std::int64_t h = looked_hash(key);
    return !raised() && set_discard_h(s, key, h);
}

// fn(key, hash) of each element, in the table's order, until it gives false or raises; the table as it is at
// each step (fn may change it), as CPython's set_next reads it
template <class F>
void set_each(Object* s, F fn, std::uint64_t from = 0)
{
    SNAKEHEAD_VM_HOLD(s);
    for (std::uint64_t i = from; i <= sf(s)[SF_MASK].u; i++) {
        const Word k = st(s)[2 * i];
        if (k.u == SLOT_EMPTY || k.u == SLOT_DUMMY)
            continue;
        const std::int64_t h = st(s)[2 * i + 1].i;
        if constexpr (std::is_same_v<decltype(fn(k, h)), bool>) {
            if (!fn(k, h))
                return;
        } else
            fn(k, h);
        if (raised())
            return;
    }
}

void set_clear(Object* s)
{
    Object* table = new_set_table(8);
    sf(s)[SF_TABLE] = wp(table);
    sf(s)[SF_MASK].u = 7;
    sf(s)[SF_FILL].i = 0;
    sf(s)[SF_USED].i = 0;
}

void set_merge(Object* so, Object* other)
{
    if (so == other || set_used(other) == 0)
        return;
    if ((sf(so)[SF_FILL].i + set_used(other)) * 5 >= static_cast<std::int64_t>(sf(so)[SF_MASK].u) * 3)
        set_resize(so, (set_used(so) + set_used(other)) * 2);
    const std::uint64_t omask = sf(other)[SF_MASK].u;
    const Word* ot = st(other);
    if (sf(so)[SF_FILL].i == 0 && sf(so)[SF_MASK].u == omask && sf(other)[SF_FILL].i == set_used(other)) {
        Word* t = st(so);   // the same size and no dummies: the slots copied
        for (std::uint64_t i = 0; i <= omask; i++)
            if (ot[2 * i].u != SLOT_EMPTY) {
                shade_word(t[2 * i] = ot[2 * i]);
                t[2 * i + 1] = ot[2 * i + 1];
            }
        sf(so)[SF_FILL] = sf(other)[SF_FILL];
        sf(so)[SF_USED] = sf(other)[SF_USED];
        return;
    }
    if (sf(so)[SF_FILL].i == 0) {
        Word* t = st(so);
        const std::uint64_t mask = sf(so)[SF_MASK].u;
        sf(so)[SF_FILL] = sf(other)[SF_USED];
        sf(so)[SF_USED] = sf(other)[SF_USED];
        for (std::uint64_t i = 0; i <= omask; i++)
            if (ot[2 * i].u != SLOT_EMPTY && ot[2 * i].u != SLOT_DUMMY)
                set_insert_clean(t, mask, ot[2 * i], ot[2 * i + 1].i);
        return;
    }
    set_each(other, [&](Word k, std::int64_t h) { set_add_h(so, k, h); });
}

// CPython's frozenset_hash (snakehead/builtins.hpp): its entries' hashes shuffled and
// combined by exclusive or, then mixed with its size
std::int64_t frozenset_hash(Object* s)
{
    std::uint64_t h = 0;
    set_each(s, [&](Word, std::int64_t eh) { h = snk_hash_set_add(h, eh); });
    return snk_hash_set_end(h, static_cast<std::uint64_t>(set_used(s)));
}

Object* set_copy(Object* s)
{
    Object* r = new_set();
    set_merge(r, s);
    return r;
}

Word dyn_aslist(Word v, const char* no_items = nullptr);

bool is_gen(Word w);
bool is_dyniter(Word w);
bool is_tuple_w(Word w);
bool has_method(Word w, std::string_view name);
Word dyn_iter(Word v, bool stepped);
bool dyn_step(DynIter* it, Word* out);

// fn(x) of each value of an iterable until it gives false or an exception is pending. An iterator's come one at a time, so that
// what it does and what fn does alternate as in CPython, with no list between
template <class F>
void each_value(Word v, F fn)
{
    if (is_gen(v) || is_dyniter(v) || (script_class(v) != nullptr && !is_namedtuple_w(v) && has_method(v, "__iter__"))) {
        auto* const it = static_cast<DynIter*>(dyn_iter(v, true).p);
        if (raised())
            return;
        for (Word x; dyn_step(it, &x);)
            if (!fn(x) || raised())
                return;
        return;
    }
    const Word items = dyn_aslist(v);
    if (raised())
        return;
    for (std::int64_t i = 0; i < list_size(items.p); i++)
        if (!fn(any_of_element(items.p, i)) || raised())
            return;
}

// s.update(other): another set's table merged, a dict's keys, or an iterable's values
void set_update(Object* s, Word other)
{
    if (is_set(other)) {
        set_merge(s, other.p);
        return;
    }
    if (is_dict_a(other)) {   // (set_update_dict: by the hashes the dict keeps)
        const auto& d = static_cast<VDictA*>(other.p)->table;
        if ((sf(s)[SF_FILL].i + d.used) * 5 >= static_cast<std::int64_t>(sf(s)[SF_MASK].u) * 3)
            set_resize(s, (set_used(s) + d.used) * 2);
        for (std::size_t i = 0; i < d.entries.size(); ++i)
            if (d.entries[i].live) {
                const Word k = d.entries[i].key.w;
                set_add_h(s, k, d.entries[i].hash);
                if (raised())
                    return;
            }
        return;
    }
    if (any_kind(other) == A_OBJ && is_dict_s(other.p)) {
        const Word keys = dyn_aslist(other);
        if (raised())
            return;
        const std::int64_t n = list_size(keys.p);
        if ((sf(s)[SF_FILL].i + n) * 5 >= static_cast<std::int64_t>(sf(s)[SF_MASK].u) * 3)
            set_resize(s, (set_used(s) + n) * 2);
        for (std::int64_t i = 0; i < n && !raised(); i++)
            set_add(s, any_of_element(keys.p, i));
        return;
    }
    each_value(other, [&](Word x) { return set_add(s, x), true; });
}

Object* set_of(Word iterable)
{
    Object* s = new_set();
    set_update(s, iterable);
    return s;
}

Word set_list(Object* s)
{
    list<Word> out;
    set_each(s, [&](Word k, std::int64_t) { out.append(k); });
    return wp(out.object());
}

Word set_pop(Object* s)
{
    if (set_used(s) == 0)
        return throw_text<KeyError>("pop from an empty set"), Word();
    Word* t = st(s);
    const std::uint64_t mask = sf(s)[SF_MASK].u;
    std::uint64_t e = sf(s)[SF_FINGER].u & mask;
    while (t[2 * e].u == SLOT_EMPTY || t[2 * e].u == SLOT_DUMMY)
        e = e + 1 > mask ? 0 : e + 1;
    const Word key = t[2 * e];
    t[2 * e].u = SLOT_DUMMY;
    t[2 * e + 1].i = -1;
    sf(s)[SF_USED].i--;
    sf(s)[SF_FINGER].u = e + 1;
    return key;
}

bool dyn_contains(Word c, Word x);

// (set_sifted, set_union: as dynamic.cpp's)
// Whether a small int or a str is in the set: 1 or 0; -1 where an element of the hash is of another kind
int set_peek(Object* s, Word key, std::int64_t h)
{
    const auto is_text = [](Word w) { return anyw::is_ref(w) && w.p->type == &StrObject::gc_type; };
    const Word* const t = st(s);
    int there = 0;
    (void)snakehead::detail::set_clean_slot(sf(s)[SF_MASK].u, h, [&](std::size_t j) {
        const Word k = t[2 * j];
        if (k.u == SLOT_EMPTY)
            return true;
        if (t[2 * j + 1].i != h || k.u == SLOT_DUMMY)
            return false;
        if (k.u == key.u)
            there = 1;
        else if (is_text(k) && is_text(key))
            there = as_str(k).view() == as_str(key).view() ? 1 : 0;
        else if (!anyw::is_int48(k) || !anyw::is_int48(key))   // (a larger int is an object)
            there = -1;
        return there != 0;
    });
    return there;
}
// r: a new set of walked's elements that are in `other`, or that are not, as long as they are small ints and strs that
// meet no other kind of the same hash, so that none of the program's code runs: up to the slot given back.
std::uint64_t set_sifted(Object*& r, Object* walked, Object* other, bool in)
{
    SNAKEHEAD_VM_HOLD(walked);
    const auto is_text = [](Word w) { return anyw::is_ref(w) && w.p->type == &StrObject::gc_type; };
    const std::uint64_t size = sf(walked)[SF_MASK].u + 1;
    if (size > snakehead::detail::set_scratch_most) {
        r = new_set();
        return 0;
    }
    snakehead::detail::SetScratch<128> found(static_cast<std::size_t>(set_used(walked)));   // (the places in walked)
    std::size_t n = 0;
    std::uint64_t i = 0;
    const Word* t = st(walked);
    for (; i < size; i++) {
        const Word k = t[2 * i];
        if (k.u == SLOT_EMPTY || k.u == SLOT_DUMMY)
            continue;
        if (!anyw::is_int48(k) && !is_text(k))
            break;
        const int there = set_peek(other, k, t[2 * i + 1].i);
        if (there < 0)
            break;
        if ((there != 0) == in)
            found[n++] = static_cast<std::uint32_t>(i);
    }
    const std::size_t grown = snakehead::detail::set_grown_size(n);
    r = new_set(grown);
    t = st(walked);
    Word* const to = st(r);
    snakehead::detail::set_grown(n, [&](std::size_t k) { return t[2 * found[k] + 1].i; }, [&](std::size_t k) {
        set_insert_clean(to, grown - 1, t[2 * found[k]], t[2 * found[k] + 1].i);
    });
    sf(r)[SF_USED].i = sf(r)[SF_FILL].i = static_cast<std::int64_t>(n);
    return i;
}

// set_or: a new set, a copy of so and then o's elements. The table that o's elements need is there from the start, with so's in the
// order in which they would come out of the copy.
Object* set_union(Object* so, Object* o)
{
    namespace d = snakehead::detail;
    const auto mine = static_cast<std::uint64_t>(set_used(so)), both = mine + static_cast<std::uint64_t>(set_used(o));
    const std::size_t copy = d::set_too_full(mine, 8) ? d::set_table_size(mine * 2) : 8;
    const std::uint64_t slots = sf(so)[SF_MASK].u + 1;
    if (so == o || mine == 0 || both == mine || !d::set_too_full(both, copy) || slots > d::set_scratch_most) {
        Object* const u = set_copy(so);
        if (so != o)
            set_merge(u, o);
        return u;
    }
    const std::size_t size = d::set_table_size(both * 2);
    Object* const u = new_set(size);
    const Word* const t = st(so);
    Word* const to = st(u);
    const auto live = [&](std::uint64_t i) { return t[2 * i].u != SLOT_EMPTY && t[2 * i].u != SLOT_DUMMY; };
    const auto take = [&](std::uint64_t i) { set_insert_clean(to, size - 1, t[2 * i], t[2 * i + 1].i); };
    if (slots == copy && sf(so)[SF_FILL].i == set_used(so)) {   // (the copy is slot for slot)
        for (std::uint64_t i = 0; i < slots; i++)
            if (live(i))
                take(i);
    } else {
        d::SetScratch<128> order(static_cast<std::size_t>(mine));   // (the places in so)
        d::SetScratch<256> table(copy);
        std::size_t n = 0;
        for (std::uint64_t i = 0; i < slots; i++)
            if (live(i))
                order[n++] = static_cast<std::uint32_t>(i);
        d::set_lie(copy, n, order, table, [&](std::uint32_t i) { return t[2 * i + 1].i; });
        for (std::size_t k = 0; k < n; k++)
            take(order[k]);
    }
    sf(u)[SF_USED] = sf(u)[SF_FILL] = sf(so)[SF_USED];
    set_merge(u, o);
    return u;
}

Object* set_intersection(Object* so, Word other)
{
    if (is_set(other) && other.p == so)
        return set_copy(so);
    Object* r = nullptr;
    if (is_set(other)) {
        Object* a = so;
        Object* b = other.p;
        if (set_used(b) > set_used(a))
            std::swap(a, b);
        const std::uint64_t from = set_sifted(r, b, a, true);
        set_each(b, [&](Word k, std::int64_t h) {
            if (set_has_h(a, k, h) && !raised())
                set_add_h(r, k, h);
        }, from);
        return r;
    }
    r = new_set();
    each_value(other, [&](Word k) {
        SNAKEHEAD_VM_WALK();
        const std::int64_t h = py_hash(k, nullptr);
        if (raised() || !set_has_h(so, k, h) || raised())
            return true;
        set_add_h(r, k, h);
        return set_used(r) < set_used(so);
    });
    return r;
}

void set_difference_update(Object* so, Word other)
{
    if (is_set(other) && other.p == so) {
        set_clear(so);
        return;
    }
    if (is_set(other)) {
        Object* o = other.p;
        if ((set_used(o) >> 3) > set_used(so))
            o = set_intersection(so, other);
        if (raised())
            return;
        set_each(o, [&](Word k, std::int64_t h) { set_discard_h(so, k, h); });
    } else {
        each_value(other, [&](Word x) { return set_discard(so, x), true; });
    }
    if (raised())
        return;
    if (static_cast<std::uint64_t>(sf(so)[SF_FILL].i - set_used(so)) <= sf(so)[SF_MASK].u / 4)
        return;
    set_resize(so, set_used(so) > 50000 ? set_used(so) * 2 : set_used(so) * 4);
}

Object* set_difference(Object* so, Word other)
{
    std::int64_t other_size;
    if (is_set(other))
        other_size = set_used(other.p);
    else if (any_kind(other) == A_OBJ && (is_dict_a(other) || is_dict_s(other.p)))
        other_size = list_size(dyn_aslist(other).p);
    else
        other_size = -1;
    if (other_size < 0 || (set_used(so) >> 2) > other_size) {
        Object* r = set_copy(so);
        if (raised())
            return r;
        set_difference_update(r, other);
        return r;
    }
    Object* r = nullptr;
    std::uint64_t from = 0;
    if (is_set(other))
        from = set_sifted(r, so, other.p, false);
    else
        r = new_set();
    set_each(so, [&](Word k, std::int64_t h) {
        const bool in = is_set(other) ? set_has_h(other.p, k, h) : dyn_contains(other, k);
        if (raised())
            return;
        if (!in)
            set_add_h(r, k, h);
    }, from);
    return r;
}

void set_symmetric_difference_update(Object* so, Word other)
{
    if (is_set(other) && other.p == so) {
        set_clear(so);
        return;
    }
    Object* o = is_set(other) || is_dict_a(other) || (any_kind(other) == A_OBJ && is_dict_s(other.p)) ? nullptr : set_of(other);
    if (raised())
        return;
    if (o == nullptr && !is_set(other)) {   // a dict: its keys in its order
        const Word keys = dyn_aslist(other);
        if (raised())
            return;
        for (std::int64_t i = 0; i < list_size(keys.p); i++) {
            const Word k = any_of_element(keys.p, i);
            const std::int64_t h = hash_element(k);
            if (raised())
                return;
            if (!set_discard_h(so, k, h) && !raised())
                set_add_h(so, k, h);
            if (raised())
                return;
        }
        return;
    }
    if (o == nullptr)
        o = other.p;
    set_each(o, [&](Word k, std::int64_t h) {
        if (!set_discard_h(so, k, h) && !raised())
            set_add_h(so, k, h);
    });
}

Object* set_symmetric_difference(Object* so, Word other)
{
    Object* r = new_set();
    set_update(r, other);
    if (raised())
        return r;
    set_symmetric_difference_update(r, wp(so));
    return r;
}

bool set_isdisjoint(Object* so, Word other)
{
    if (is_set(other)) {
        if (other.p == so)
            return set_used(so) == 0;
        Object *a = so, *b = other.p;
        if (set_used(b) > set_used(a))
            std::swap(a, b);
        bool none = true;
        set_each(b, [&](Word k, std::int64_t h) { return none = !set_has_h(a, k, h); });
        return none;
    }
    bool none = true;
    each_value(other, [&](Word x) { return none = !set_has(so, x); });
    return none && !raised();
}

bool set_issubset(Object* so, Word other)
{
    if (!is_set(other))
        return set_used(set_intersection(so, other)) == set_used(so);
    if (set_used(so) > set_used(other.p))
        return false;
    bool all = true;
    set_each(so, [&](Word k, std::int64_t h) { return all = set_has_h(other.p, k, h); });
    return all;
}

bool set_issuperset(Object* so, Word other)
{
    if (is_set(other))
        return set_issubset(other.p, wp(so));
    bool all = true;
    each_value(other, [&](Word x) { return all = set_has(so, x); });
    return all && !raised();
}

bool sets_equal(Object* a, Object* b)
{
    return set_used(a) == set_used(b) && set_issubset(a, wp(b));
}

std::string set_text(Object* s)
{
    const bool frozen = is_frozenset_object(s);
    if (set_used(s) == 0)
        return frozen ? "frozenset()" : "set()";
    snakehead::repr_guard guard(s);   // (one that holds itself)
    if (guard.running())
        return frozen ? "frozenset(...)" : "set(...)";
    std::string out = frozen ? "frozenset({" : "{";
    bool first = true;
    set_each(s, [&](Word k, std::int64_t) {
        if (!first)
            out += ", ";
        first = false;
        out += any_text(k, false);
    });
    return out + (frozen ? "})" : "}");
}

// -- dict views: keys(), values() and items() of a dict of dynamic code --------------------
// An object of one word, the dict: its len, `in` and repr (dict_keys(['a'])) read the dict as it
// is now; a `for` over it walks a snapshot, as one over the dict does.

VClass dview_class[3];
const char* const dview_names[3] = {"dict_keys", "dict_values", "dict_items"};

int dview_kind(const Object* o)
{
    for (int k = 0; k < 3; k++)
        if (o->type == &dview_class[k].gctype)
            return k;
    return -1;
}
bool is_dview(Word w) { return any_kind(w) == A_OBJ && dview_kind(w.p) >= 0; }

Word new_dview(Word dict, int kind)
{
    Object* o = new_words(dview_class[kind], dview_names[kind], 1, 0);
    shade_word(fields_of(o)[0] = dict);
    return wp(o);
}

// a typed dict's view (its type, T_VIEW, says which): an object of one word, the dict
VClass tview_class;
Word tview_new(Word dict)
{
    Object* o = new_words(tview_class, "dict_view", 1, 0);
    shade_word(fields_of(o)[0] = dict);
    return wp(o);
}

// the view's keys, values or (key, value) tuples, as a list
Word dview_list(Object* v)
{
    const Word d = fields_of(v)[0];
    const int kind = dview_kind(v);
    if (is_dict_a(d))
        return dict_a_list(d, kind);
    list<Word> out;
    for (auto [k, x] : dict<str, Word>::of_object(static_cast<VDictS*>(d.p)).items()) {
        if (kind == 0)
            out.append(of_str(k));
        else if (kind == 1)
            out.append(value_of_dict(d.p, x));
        else {
            Object* t = new_tuple(2, TREF_ANY);
            shade_word(fields_of(t)[0] = of_str(k));
            shade_word(fields_of(t)[1] = value_of_dict(d.p, x));
            out.append(wp(t));
        }
    }
    return wp(out.object());
}

std::string dview_text(Object* v) { return std::string(dview_names[dview_kind(v)]) + "(" + any_text(dview_list(v), false) + ")"; }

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
    case T_TUPOF: return "tuple[" + type_text(im, d.a) + ", ...]";
    case T_TUPLE: {
        std::string t = "tuple[";
        for (std::size_t i = 0; i < d.items.size(); i++)
            t += (i > 0 ? ", " : "") + type_text(im, d.items[i]);
        return t + "]";
    }
    case T_DICT: return "dict[" + type_text(im, d.a) + ", " + type_text(im, d.b) + "]";
    case T_CLASS: return type_short_name(im->classrefs[d.a].desc);
    case T_OPT: return type_text(im, d.a) + " | None";
    case T_ANY: return d.a == 5 ? "dict[" + type_text(im, d.b) + ", " + type_text(im, d.str_fn) + "]" : d.a != 0 ? (d.a == 1 ? "bytes" : d.a == 2 ? "bytearray" : d.a == 3 ? "array[int]" : "array[float]") : d.items.size() == 1 ? type_text(im, d.items[0]) : "Any";
    case T_ENUM: return as_str_text(im->consts[d.a]);
    case T_FUNC: {
        if (d.a == 0)
            return "Callable";
        std::string s = "Callable[[";
        for (const std::uint32_t x : d.items)
            s += (s.ends_with('[') ? "" : ", ") + type_text(im, x);
        return s + "], " + type_text(im, d.a - 1) + "]";
    }
    case T_PROTOCOL: return as_str_text(im->consts[d.a]);
    case T_UNION: {
        std::string t;
        for (const std::uint32_t x : d.items)
            t += (t.empty() ? "" : " | ") + type_text(im, x);
        return t;
    }
    case T_TYPE: return "type";
    case T_GEN: return d.a != 0 ? "Iterator[" + type_text(im, d.a - 1) + "]" : "an iterator";
    case T_KIND: return d.a == 0 ? "dict" : d.a == 1 ? "set" : "frozenset";
    default: return "this type";
    }
}

// Whether a value of type t in im is one of type u in jm, held the same way
bool type_goes_as(const Image* im, std::uint32_t t, const Image* jm, std::uint32_t u)
{
    if (im == jm && t == u)
        return true;
    const TypeDesc &d = im->types[t], &e = jm->types[u];
    if (d.tag != e.tag || d.items.size() != e.items.size())
        return false;
    switch (d.tag) {
    case T_INT: case T_FLOAT: case T_BOOL: case T_NONE: case T_STR: case T_EXC: return true;
    case T_CLASS: return snakehead::dyn::subclass_of(im->classrefs[d.a].desc, jm->classrefs[e.a].desc);
    case T_LIST: return d.b == e.b && type_goes_as(im, d.a, jm, e.a);
    case T_OPT: case T_TUPOF: return type_goes_as(im, d.a, jm, e.a);
    case T_DICT: return type_goes_as(im, d.a, jm, e.a) && type_goes_as(im, d.b, jm, e.b);
    case T_TUPLE:
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!type_goes_as(im, d.items[i], jm, e.items[i]))
                return false;
        return true;
    case T_ANY: return d.a == e.a && d.items.empty() && (d.a != 5 || (type_goes_as(im, d.b, jm, e.b) && type_goes_as(im, d.str_fn, jm, e.str_fn)));
    default: return false;
    }
}
// Whether two images' types are the same
bool same_type(const Image* im, std::uint32_t t, const Image* jm, std::uint32_t u)
{
    if (im == jm && t == u)
        return true;
    const TypeDesc &d = im->types[t], &e = jm->types[u];
    if (d.tag != e.tag || d.items.size() != e.items.size())
        return false;
    switch (d.tag) {
    case T_INT: case T_FLOAT: case T_BOOL: case T_NONE: case T_STR: return true;
    case T_CLASS: return im->classrefs[d.a].desc == jm->classrefs[e.a].desc;
    case T_LIST: return d.b == e.b && same_type(im, d.a, jm, e.a);
    case T_OPT: case T_TUPOF: return same_type(im, d.a, jm, e.a);
    case T_DICT: return same_type(im, d.a, jm, e.a) && same_type(im, d.b, jm, e.b);
    case T_TUPLE:
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!same_type(im, d.items[i], jm, e.items[i]))
                return false;
        return true;
    case T_ANY: return d.a == e.a && d.items.empty() && (d.a != 5 || (same_type(im, d.b, jm, e.b) && same_type(im, d.str_fn, jm, e.str_fn)));
    default: return false;
    }
}

// Whether o is a function of the signature t (a Callable[[...], R] of image im) as it is: typed code calls it with its values as they are
bool has_signature(const FnObj* o, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    const Func* const f = o->fn;
    const std::uint32_t skip = o->self_ != nullptr ? 1 : 0;
    bool same = !o->loose && f->rtype != 0 && f->nparams == d.items.size() + skip && f->ptypes.size() == f->nparams && !f->varied && same_type(f->image, f->rtype - 1, im, d.a - 1);
    for (std::uint32_t i = skip; same && i < f->nparams; i++)
        same = f->ptypes[i] != 0 && (i >= f->params.size() || f->params[i].kind <= 2) && same_type(f->image, f->ptypes[i] - 1, im, d.items[i - skip]);
    return same;
}

#if SNAKEHEAD_VM_LOADING
extern bool only_read, refused_inside;
// The type that a dict of dynamic code has from the moment on that it is typed code's as well, of type t (TypeDesc::shared_dict)
const snakehead::gc::Type* held_type(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    if (d.held == nullptr)
        d.held = new HeldDict{variant_of(VDictA::gc_type), im, t};
    return &d.held->type;
}
// x, an Any, as a value (or a key) that such a dict holds: a list of a type as typed code's own, by reference, of which x is one side
// from then on (how: Given), the rest as it is. False: it is of another type (or the exception is pending)
bool held_item(Word* x, const Image* im, std::uint32_t t, Given how)
{
    const TypeDesc& d = im->types[t];
    if (d.any_value() && d.items.empty())
        return true;
    Word out;
    only_read = how == Given::Read;
    refused_inside = how == Given::Refuse;
    const bool fits = dyn_to(*x, im, t, &out);
    only_read = refused_inside = false;
    if (!fits)
        return false;
    if (foreign_dict(*x))
        *x = out;
    const TypeDesc& e = d.tag == T_OPT ? im->types[d.a] : d;
    if (e.tag != T_LIST || out.p == nullptr || is_field_list(*x) || (im->types[e.a].any_value() && im->types[e.a].items.empty()))
        return !raised();
    if (how != Given::Read)
        out = lend_word(*x, im, t, out, how);
    if (!raised() && !(how != Given::Read && is_gone(x->p)))   // (the list itself)
        *x = box_field(out, im, t);
    return !raised();
}
bool held_takes(const HeldDict* h, Object* d, Word key, Word* x)
{
    const TypeDesc& t = h->im->types[h->t];
    Word k = key;
    if ((held_item(&k, h->im, t.b, Given::Keep) || (!raised() && dict<AnyKey, Word>::of_object(static_cast<VDictA*>(d)).contains(AnyKey{key})))
        && !raised() && (x == nullptr || held_item(x, h->im, t.str_fn, Given::Keep)))
        return true;
    if (!raised())
        throw_refused<TypeError>("a " + type_text(h->im, h->t) + " takes no " + (x == nullptr ? std::string() : std::string(any_type_name(*x)) + " at a key that is a ")
                                 + any_type_name(key) + " (typed code holds it, whose hint gives the types in it)");
    return false;
}
// w where typed code takes a dict of type t: the object itself, which takes no other keys and values from then on. Typed code that
// only reads it (Given::Read) gives no such promise back, and has a copy where an entry has to be another object
bool shared_dict_to(Word w, const Image* im, std::uint32_t t, Word* out)
{
    const TypeDesc& d = im->types[t];
    const bool read = only_read;
    const Given inside = read ? Given::Read : refused_inside ? Given::Refuse : Given::Keep;   // (of the lists in it)
    only_read = refused_inside = false;
#if SNAKEHEAD_VM_BORDER
    if (foreign_dict(w))
        return dict_from(w, inside, out, [](Word own, const Image* image, std::uint32_t type, Word* made, Given how) {
            *made = own;
            only_read = how == Given::Read;
            refused_inside = how == Given::Refuse;
            return shared_dict_to(own, image, type, made);
        }, im, t);
#endif
    if (any_kind(w) != A_OBJ || w.p == nullptr || !has_strs(w.p))
        return false;
    if (w.p->type == held_type(im, t))
        return true;
    if (const HeldDict* const h = is_a_dict(w.p) ? held_dict(w.p) : nullptr; h != nullptr && same_type(h->im, h->t, im, t))
        return true;
    if (!read && w.p->type != &VDictA::gc_type) {
        const HeldDict* const h = is_a_dict(w.p) ? held_dict(w.p) : nullptr;
        return throw_refused<TypeError>("typed code takes this dict as " + type_text(im, t) + ", and other typed code holds it as "
                                        + (h != nullptr ? type_text(h->im, h->t) : std::string("dict[str, Any]")) + " (give one of them a copy)"), false;
    }
    SNAKEHEAD_VM_HOLD(w.p);
    Object* const pairs = is_a_dict(w.p) ? dict_a_list(w, 2).p : dyn_aslist(new_dview(w, 2)).p;
    list<Word> now;
    bool same = is_a_dict(w.p);
    for (std::int64_t i = 0; i < list_size(pairs) && !raised(); i++) {
        const Word kv = any_of_element(pairs, i);
        Word k = fields_of(kv.p)[0], x = fields_of(kv.p)[1];
        const auto taken = [&](Word* y, std::uint32_t of) {
            if (!held_item(y, im, of, inside) && !raised())
                snakehead::detail::raise_narrowed_type(snakehead::detail::NarrowForm::narrowed, nullptr, type_text(im, of).c_str(), nullptr, 0, any_type_name(*y));
            return !raised();
        };
        if (!taken(&k, d.b) || !taken(&x, d.str_fn))
            return false;
        same = same && x.u == fields_of(kv.p)[1].u;
        now.append(k);
        now.append(x);
    }
    if (raised())
        return false;
    if (!same) {
        const dict<AnyKey, Word> into = read ? dict<AnyKey, Word>() : dict_a(w);
        for (std::int64_t i = 0; i < now.size().value(); i += 2)
            into.set(AnyKey{now[Int(i)]}, now[Int(i + 1)]);
        if (read)
            *out = wp(into.object());
    }
    if (!read)
        w.p->type = held_type(im, t);
    return !raised();
}
#endif
// w where typed code takes an Iterator[T] (yields: 1 + T's type): a generator of such values itself; another iterable's as a
// generator that converts each, which the program has for each T (Driver.Exports.steps)
bool steps_of(Word w, const Image* im, std::uint32_t yields, Word* out)
{
    if (any_kind(w) == A_OBJ && w.p != nullptr && w.p->type == &gen_class_gctype())
        if (const Func* const g = static_cast<const GenObj*>(w.p)->fn; g->ytype != 0 && type_goes_as(g->image, g->ytype - 1, im, yields - 1))
            return true;
    for (const Func* f : im->funcs)   // (0: of any values)
        if (yields == 0 ? f->name.ends_with("._snk_steps_any") : f->ytype == yields && f->nparams == 1 && f->name.find("._snk_steps") != std::string_view::npos) {
            *out = call_function(f, &w, 1);
            return !raised();
        }
    return false;
}

bool is_callable_value(Word v)
{
    const VClass* const c = script_class(v);
#if SNAKEHEAD_VM_BORDER
    if (foreign(v) && !is_typebox(v))
        return snakehead::dyn::is_callable(to_any(v));
#endif
    return any_kind(v) == A_OBJ && v.p != nullptr && (v.p->type == &fn_class_gctype() || is_native_bound(v) || is_typebox(v) || (c != nullptr && find_method(c, "__call__") != nullptr));
}
// w where typed code takes a Callable[[...], R], type t: a function of typed code's with that signature itself; for another callable one that converts
// what goes in and out, which the program has for each such type (Driver.Exports.steps, Vmgen.emit_typed_functions)
bool typed_function(Word w, const Image* im, std::uint32_t t, Word* out)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr)
        return false;
    const TypeDesc& d = im->types[t];
    FnObj* const o = w.p->type == &fn_class_gctype() ? static_cast<FnObj*>(w.p) : nullptr;
    if (o != nullptr && !o->loose) {
        if (has_signature(o, im, t))
            return true;
        if (o->typed != nullptr && static_cast<const FnObj*>(o->typed)->fn->image == im && typed_function(wp(o->typed), im, t, out)) {
            *out = wp(o->typed);
            return true;
        }
    }
    if (!is_callable_value(w))
        return false;
    for (const Func* f : im->funcs)
        if (f->rtype == t + 1 && f->nparams == 1 && f->name.find("._snk_typed") != std::string_view::npos) {
            *out = call_function(f, &w, 1);
            if (raised())
                return false;
            if (o != nullptr) {   // (it is called as the module's is; and there is one)
                auto* const made = static_cast<FnObj*>(out->p);
                made->wraps = snakehead::stored(made, static_cast<Object*>(o));
                o->typed = snakehead::stored(o, static_cast<Object*>(made));
            }
            return true;
        }
    return throw_refused<TypeError>("a function of dynamic code given as " + type_text(im, t) + " is not supported here (its types are not all ones that dynamic code can have)"), false;
}

// the list kind of a list[T]'s storage, T of image im
const snakehead::gc::Type* list_storage(const Image* im, std::uint32_t elem)
{
    switch (im->types[elem].tag) {
    case T_INT: case T_ENUM: return &ListObject<Int>::gc_type;
    case T_FLOAT: return &ListObject<double>::gc_type;
    case T_BOOL: return &ListObject<bool>::gc_type;
    case T_ANY: case T_UNION: return &ListObject<Word>::gc_type;
    case T_GEN: case T_FUNC: return nullptr;
    default: return &ListObject<Object*>::gc_type;   // (a tuple's: each converted, a copy)
    }
}


const VClass* script_class(Word w);
const Func* find_method(const VClass* c, std::string_view name);
int field_of(const VClass* c, std::string_view name);

// whether w's class has the members of the Protocol d, each of the same types
bool has_members(Word w, const Image* im, const TypeDesc& d)
{
    const VClass* c = script_class(w);
    if (c == nullptr)
        return false;
    for (std::size_t i = 0; i + 2 < d.items.size();) {
        const str text = as_str(im->consts[d.items[i]]);
        const std::string_view name = text.view();
        const std::uint32_t n = d.items[i + 1], type = d.items[i + 2];
        i += 3;
        if (n == 0) {
            const int f = field_of(c, name);
            if (f < 0 || c->image != im || c->field_types[static_cast<std::size_t>(f)] + 1 != type)
                return false;
            continue;
        }
        if (n == 1u << 31) {   // a property: a field, or a property of the class
            if (const int at = field_of(c, name); at >= 0 && c->image == im && c->field_types[static_cast<std::size_t>(at)] + 1 == type)
                continue;
            const Func* get = find_method(c, name);
            if (get == nullptr || get->image != im || get->rtype != type || !is_property(c, name))
                return false;
            continue;
        }
        const Func* f = find_method(c, name);
        if (f == nullptr || f->image != im || f->nparams != n || f->rtype != type)
            return false;
        for (std::uint32_t j = 1; j < n; j++)
            if (f->ptypes[j] != d.items[i++])
                return false;
    }
    return true;
}

// An Any word where a union is expected: the first member that takes it. The union's word is an
// Any, so what is no list, dict or function stays as it is.
bool union_takes(Word w, const Image* im, const TypeDesc& d, Word* out, bool member)
{
    bool has_int = false, has_float = false;
    for (const std::uint32_t t : d.items) {
        *out = w;
        switch (im->types[t].tag) {
        case T_TUPLE: case T_TUPOF: {
            Word x;
            if (dyn_to(w, im, t, &x, member)) {
                *out = as_tuple_w(w);
                return true;
            }
            break;
        }
        case T_LIST: case T_DICT: case T_FUNC: case T_GEN: case T_CLASS: case T_EXC: case T_PROTOCOL:
            if (dyn_to(w, im, t, out, member))
                return true;
            break;
        case T_TYPE:
            if (is_typebox(w))
                return true;
            break;
        case T_ANY:
            if (im->types[t].shared_dict()) {
                if (dyn_to(w, im, t, out, member))
                    return true;
                if (raised())
                    return false;
                break;
            }
            [[fallthrough]];
        default:
            has_int = has_int || im->types[t].tag == T_INT;
            has_float = has_float || im->types[t].tag == T_FLOAT;
            // (a bool for an int, as a parameter of type int takes it; a union with a bool in it has it as it is)
            if (im->types[t].tag == T_INT && any_kind(w) == A_BOOL && std::none_of(d.items.begin(), d.items.end(), [&](std::uint32_t m) { return im->types[m].tag == T_BOOL; })) {
                *out = box_int(w.u == anyw::true_ ? 1 : 0);
                return true;
            }
            if (any_isinstance(w, im, false, t))
                return true;
        }
    }
    if (snakehead::Any x; script_class(w) != nullptr && snakehead::dyn::plain_value(to_any(w), x))
        return union_takes(from_any(x), im, d, out, member);
#if SNAKEHEAD_VM_LOADING
    // a path of another image's or of the program's C++, whose methods typed code cannot call here: the text that it gives
    if (std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t t) { return im->types[t].tag == T_STR; })
        && std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t t) { return im->types[t].tag == T_PROTOCOL && type_text(im, t) == "PathLike"; })
        && has_method(w, "__fspath__")) {
        Word x = w;
        const Word given = dyn_callmethod(&x, 1, "__fspath__");
        if (raised() || any_kind(given) != A_OBJ || given.p->type != &StrObject::gc_type)
            return false;
        *out = given;
        return true;
    }
#endif
    if (!has_float || has_int || (any_kind(w) != A_INT && any_kind(w) != A_BOOL))
        return false;
    *out = box_float(any_kind(w) == A_BOOL ? (w.u == anyw::true_ ? 1.0 : 0.0) : to_float(any_Int(w)));
    return true;
}

bool as_member(Word w, const Image* im, std::uint32_t t, Word* out);
// Whether x, dynamic code's, is a value of a typed dict whose values are of type t: *out, as it is there
bool dict_is(Object* o, const Image* im, std::uint32_t t);
bool value_fits(Word x, const Image* im, std::uint32_t t, Word* out)
{
    const TypeDesc& d = im->types[t];
    *out = x;
    if (d.tag == T_OPT)
        return any_kind(x) == A_NONE || value_fits(x, im, d.a, out);
    // (a number in a dict of `int | None`: an Any as it is)
    if (d.tag == T_INT || d.tag == T_FLOAT || d.tag == T_BOOL) {
        Word raw;
        if (!dyn_to(x, im, t, &raw))
            return false;
        *out = d.tag == T_INT ? box_int(iv(raw)) : d.tag == T_FLOAT ? box_float(raw.f) : x;
        return true;
    }
    // (a dict of dynamic code in a typed one: itself, where its keys are strs and its values of the type)
    if (d.tag == T_DICT && is_dict_a(x)) {
        if (im->types[d.a].tag != T_STR)
            return false;
        SNAKEHEAD_VM_HOLD(x.p);
        for (auto [key, v] : dict_a(x).items()) {
            Word same;
            if (any_kind(key.w) != A_OBJ || key.w.p == nullptr || key.w.p->type != &StrObject::gc_type || !value_fits(v, im, d.b, &same) || same.u != v.u)
                return false;
        }
        note_dict(x.p, im, t);
        return dict_is(x.p, im, t);
    }
    return dyn_to(x, im, t, out);
}
// Whether typed code may have the dict o as one of type t: what it was noted as, by the text (another module's type is another). One
// that nobody noted (a copy that dynamic code made) is one where its values are
bool only_read_dict();
bool dict_is(Object* o, const Image* im, std::uint32_t t)
{
    if (im->types[im->types[t].a].tag != T_STR || !(is_dict_type_refs(o->type) || is_dict_a_strs(o)))
        return true;
    // (its values are Anys or objects, and those of a dict[str, int] are numbers as they are)
    if (const TypeTag v = im->types[im->types[t].b].tag; v == T_INT || v == T_FLOAT || v == T_BOOL)
        return false;
    if (const NotedDictType* const n = noted_dict(o); n != nullptr) {
        const TypeDesc& v = im->types[im->types[t].b];
        const bool takes_all = v.tag == T_ANY && v.a == 0 && v.items.empty();
        if ((n->im == im && n->t == t) || (takes_all && only_read_dict()) || type_text(n->im, n->t) == type_text(im, t))
            return true;
        if (!only_read_dict() || is_dict_a_strs(o))   // (typed code that only reads it may have it where its values are of the type)
            return false;
    } else if (is_dict_a_strs(o))   // (typed code's dict[str, Any])
        return im->types[im->types[t].b].tag == T_ANY;
    for (auto [k, x] : dict<str, Word>::of_object(static_cast<VDictS*>(o)).items())
        if (Word same; !value_fits(x, im, im->types[t].b, &same) || same.u != x.u)
            return false;
    if (!only_read_dict())
        note_dict(o, im, t);
    return true;
}
#if !SNAKEHEAD_VM_LOADING
// A dict of dynamic code given to typed code that changes or keeps what it is given (Vmgen.taking_type): the lists in it, which typed code has by its hint's
// type, are both's from then on. False: it is no dict, or an error is pending
bool lists_in(Word w, const Image* im, std::uint32_t t)
{
    if (any_kind(w) != A_OBJ || w.p == nullptr || !is_dict_object(w.p))
        return false;
    SNAKEHEAD_VM_HOLD(w.p);
    const std::uint32_t of = im->types[t].str_fn;
    const bool inner = im->types[of].tag == T_ANY && im->types[of].a == 5;
    Object* const pairs = is_a_dict(w.p) ? dict_a_list(w, 2).p : dyn_aslist(new_dview(w, 2)).p;
    SNAKEHEAD_VM_HOLD(pairs);
    for (std::int64_t i = 0; i < list_size(pairs) && !raised(); i++) {
        const Word x = fields_of(any_of_element(pairs, i).p)[1];
        if (any_kind(x) != A_OBJ || x.p == nullptr || !(is_list_object(x.p) || is_dict_object(x.p) || is_tuple_object(x.p)))
            continue;
        Word as;
        // (one of another type: an error where typed code reads it)
        if (dyn_to(x, im, of, &as) && !inner && !raised())
            (void)lend_word(x, im, of, as, Given::Keep);
    }
    return !raised();
}
#endif
// An Any word where a value of type t is expected (DYNTO, a parameter of a dynamic call): the
// typed word, a float taking an int, an Optional taking None. False when it holds another type.
bool only_read = false;   // whether typed code only reads what is converted (Given::Read)
bool only_read_dict() { return only_read; }
bool refused_inside = false;   // ... changes a list in it (Given::Refuse)
bool dyn_to(Word w, const Image* im, std::uint32_t t, Word* out, bool member)
{
    const TypeDesc& d = im->types[t];
    const AnyKind k = any_kind(w);
    *out = w;
    switch (d.tag) {
#if SNAKEHEAD_VM_LOADING
    case T_ANY:
        if (d.a == 5) [[unlikely]]
            return shared_dict_to(w, im, t, out);
        return fits_any(w, d) && (member || d.items.empty() || as_member(w, im, t, out));
#else
    case T_ANY:
        if (d.a == 5) [[unlikely]]
            return lists_in(w, im, t);
        return fits_any(w, d) && (member || d.items.empty() || as_member(w, im, t, out));
#endif
    case T_UNION: return union_takes(w, im, d, out, member);
    case T_PROTOCOL: return has_members(w, im, d);
    case T_INT:
        if (k == A_INT) { *out = wI(any_Int(w)); return true; }
        if (k == A_BOOL) { *out = wi(w.u == anyw::true_ ? 1 : 0); return true; }
        if (Word x; k == A_OBJ && enum_prim(w, false, &x)) { *out = wI(any_Int(x)); return true; }
        return false;
    case T_FLOAT:
        if (k == A_FLOAT) { *out = wf(any_float(w)); return true; }
        if (k == A_INT) {
            *out = wf(to_float(any_Int(w)));
#if SNAKEHEAD_VM_LOADING
            if (!im->loaded)
                snakehead::dyn::note_rounded(any_Int(w), out->f);
#endif
            return true;
        }
        if (k == A_BOOL) { *out = wf(w.u == anyw::true_ ? 1.0 : 0.0); return true; }
        if (Word x; k == A_OBJ && enum_prim(w, false, &x)) { *out = wf(to_float(any_Int(x))); return true; }
        if (snakehead::Any x; k == A_OBJ && script_class(w) != nullptr && snakehead::dyn::held_value(to_any(w), "float", x)) { *out = wf(any_float(from_any(x))); return true; }
        return false;
    case T_BOOL:
        if (k == A_BOOL) { *out = wi(w.u == anyw::true_ ? 1 : 0); return true; }
        return false;
    case T_NONE: return k == A_NONE;
    case T_OPT: return k == A_NONE || dyn_to(w, im, d.a, out, member);
    case T_TYPE:   // (its descriptor)
        if (!is_typebox(w))
            return false;
        *out = fields_of(w.p)[0];
        return true;
    case T_STR: return k == A_OBJ && (w.p->type == &StrObject::gc_type || enum_prim(w, true, out));
    case T_LIST: {
#if SNAKEHEAD_VM_BORDER
        // (a list of Anys of dynamic code's that both sides have: the VM's own operations on a list[Any] take it as it is, as one that goes over later)
        if (k == A_OBJ && w.p != nullptr && is_shared_list(w.p) && im->types[d.a].any_value() && im->types[d.a].items.empty()) {
            *out = w;
            return true;
        }
        if (k == A_OBJ && w.p != nullptr && foreign_list(w)) {
            if (const Word own = own_behind(w); own.p != w.p)
                return dyn_to(own, im, t, out, member);
            if (!only_read && im->types[d.a].any_value() && im->types[d.a].items.empty()) {
                *out = list_of_any_foreign(w);
                return true;
            }
            if (!only_read)
                loosen_foreign(w);
            // (the program's: its items, and lend_word makes them the program's list's)
            const Word own = list_of_foreign(w);
            return !raised() && dyn_to(own, im, t, out, member);
        }
#endif
        if (k != A_OBJ || !is_list_object(w.p))
            return false;
        const snakehead::gc::Type* want = list_storage(im, d.a);
        const Kinds* const left = left_of(w.p);
        if (is_field_list(w)) {   // the list itself, or a list of its own
            if (im->types[d.a].any_value() && im->types[d.a].items.empty()) {   // (a list[Any]: the same list)
                *out = wp(only_read && !is_gone(w.p) ? any_list_of(w.p) : shared_words(w.p));
                return true;
            }
            const RefPart* const f = &ref_part(w.p);
            if ((im == f->im && t == f->t) || (plain_type(f->of) == want && (im->types[d.a].tag == T_INT || im->types[d.a].tag == T_FLOAT
                                        || im->types[d.a].tag == T_BOOL || type_text(im, t) == type_text(f->im, f->t)))) {
                *out = wp(typed_ref_of(w.p));
                return true;
            }
            if (f->loose && !only_read)
                loosen(w.p);
            else
                *out = w = wp(any_list_of(w.p));
        }
        if (im->types[d.a].tag != T_UNION && (plain_type(w.p) == want || (want == &ListObject<Word>::gc_type && is_any_list(w.p))))
            return true;
        if (want == nullptr)
            return false;
        if (!kinds_fit(left, im, d.a)) {
            held_others = true;
            return false;
        }
        // a list of other storage (a list[Any] where a list[int] is expected): a copy, each
        // element converted
        const ListKind kind = im->types[d.a].tag == T_INT ? K_I : im->types[d.a].tag == T_FLOAT ? K_F
                             : im->types[d.a].tag == T_BOOL ? K_B : K_R;
        Object* src = any_list_of(w.p);
        Object* l = new_list(kind);
        const std::int64_t n = list_size(src);
        for (std::int64_t i = 0; i < n; i++) {
            Word x;
            const Word from = list_get(src, i);
            if ((im->types[d.a].tag == T_INT && any_kind(from) == A_BOOL) || !dyn_to(from, im, d.a, &x, member))   // (a bool is no int here)
                return false;
            list_append(l, x);
        }
        *out = wp(l);
        return true;
    }
    case T_DICT: {
#if SNAKEHEAD_VM_BORDER
        if (foreign_dict(w))
            return dict_from(w, only_read ? Given::Read : refused_inside ? Given::Refuse : Given::Keep, out, [](Word own, const Image* image, std::uint32_t type, Word* made, Given how) {
                only_read = how == Given::Read;
                refused_inside = how == Given::Refuse;
                return dyn_to(own, image, type, made);
            }, im, t);
#endif
        if (member || im->types[d.a].tag != T_STR || im->types[d.b].tag != T_ANY)   // (a typed dict held as it is)
            return k == A_OBJ && is_typed_dict(w.p, im, t) && dict_is(w.p, im, t);
        if (k == A_OBJ && is_dict_s(w.p))
            return dict_is(w.p, im, t);
        // a dict of dynamic code whose keys are strs: itself, which takes no other key from then on
        if (!is_dict_a(w))
            return false;
        if (is_dict_a_strs(w.p))
            return dict_is(w.p, im, t);
        SNAKEHEAD_VM_HOLD(w.p);
        for (auto [key, x] : dict_a(w).items())
            if (any_kind(key.w) != A_OBJ || key.w.p == nullptr || key.w.p->type != &StrObject::gc_type)
                return false;
        if (!only_read)
            w.p->type = dict_a_strs();
        return true;
    }
    case T_CLASS: return k == A_OBJ && is_instance(w.p, im->classrefs[d.a].desc);
    case T_EXC: return k == A_OBJ && is_instance(w.p, &BaseException::descriptor);
    case T_FUNC:
        if (d.a != 0)
            return typed_function(w, im, t, out);
        return k == A_OBJ && w.p->type == &fn_class_gctype() && !static_cast<const FnObj*>(w.p)->loose;
    case T_GEN:
#if SNAKEHEAD_VM_LOADING
        if (k == A_OBJ && im->loaded && w.p->type == &gen_class_gctype() && !yields_anys(w.p))
            return throw_text<TypeError>("a generator whose values have a type of the program's is not supported here in a loaded module"), false;
#endif
#if SNAKEHEAD_VM_BORDER
        if (d.a == 0 && foreign(w))
            return steps_of(w, im, 0, out);
#endif
        return d.a != 0 ? steps_of(w, im, d.a, out) : k == A_OBJ && w.p->type == &gen_class_gctype();
    case T_ENUM:
        if ((d.b & 32) != 0) {   // (a Flag: its value, an int)
            if (k != A_INT)
                return false;
            *out = wI(any_Int(w));
            return true;
        }
        if (const EnumBox* e = enum_box(w); e != nullptr && e->im == im && e->t == t) {
            *out = wI(std::int64_t{e->pos});
            return true;
        }
        if (const std::int64_t at = enum_twin_position(w, im, t); at >= 0) {
            *out = wI(at);
            return true;
        }
        return false;
    case T_TUPOF: {   // a tuple of Anys where a tuple[T, ...] is expected: its items converted, a copy
        w = as_tuple_w(w);
        if (raised())
            return false;
        if (k != A_OBJ || !is_tuple_object(w.p))
            return false;
        const TypeTag e = im->types[d.a].tag;
        const ListKind kind = e == T_INT ? K_I : e == T_FLOAT ? K_F : e == T_BOOL ? K_B : e == T_ANY || e == T_UNION ? K_W : K_R;
        Object* l = new_list(kind);
        for (std::int64_t i = 0; i < tuple_size(w.p); i++) {
            Word x;
            if (!dyn_to(fields_of(w.p)[i], im, d.a, &x, member))
                return false;
            list_append(l, x);
        }
        *out = wp(l);
        return true;
    }
    case T_TUPLE: {   // a tuple of Anys of the same length: each field converted, a copy
        w = as_tuple_w(w);
        if (raised())
            return false;
        if (k != A_OBJ || !is_tuple_object(w.p) || tuple_size(w.p) != static_cast<std::int64_t>(d.items.size()))
            return false;
        Object* o = new_tuple(static_cast<std::uint32_t>(d.items.size()), im->trefs[t]);
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!dyn_to(fields_of(w.p)[i], im, d.items[i], &fields_of(o)[i], member))
                return false;
        *out = wp(o);
        return true;
    }
    default: return false;
    }
}

// The TypeError of a list whose items are of another type than typed code has them, and which both would have (dynamic.hpp, other_items)
void other_words(Word w, const Image* im, std::uint32_t t, Word out)
{
    std::string found = "other values";
    const std::uint32_t e = im->types[t].a;
    for (std::int64_t i = 0; i < list_size(w.p); i++)
        if (const Word x = list_get(w.p, i); !just_word(x, im, e, list_get(out.p, i))) {
            found = "a '" + std::string(any_type_name(x)) + "'";
            break;
        }
    snakehead::dyn::other_found(found, type_text(im, t));
}
// w (Anys) was converted to `out`, a value of type t: what becomes of each list that is a new one there (dynamic.hpp, Given), and the value
// that typed code has
Word lend_word(Word w, const Image* im, std::uint32_t t, Word out, Given how)
{
    const TypeDesc& d = im->types[t];
    if (any_kind(w) != A_OBJ || w.p == nullptr || (w.p == out.p && !is_taken(w.p)) || how == Given::Read)   // (one taken: held once more)
        return out;
    switch (d.tag) {
    case T_OPT: return lend_word(w, im, d.a, out, how);
    case T_UNION:   // the member it was converted to (union_takes: the first)
        for (const std::uint32_t m : d.items)
            if (Word x; im->types[m].tag == T_LIST && any_kind(out) == A_OBJ && list_storage(im, im->types[m].a) == plain_type(out.p)
                        && dyn_to(w, im, m, &x))
                return lend_word(w, im, m, out, how);
        return out;
    case T_LIST: {
        if (im->types[d.a].any_value() && im->types[d.a].items.empty())   // (a list[Any]: the same one)
            return out;
        const std::string type = type_text(im, t);
        const TypeTag e = im->types[d.a].tag;
        if (is_field_list(w)) {
            // (a list that is twice in another: it became one of this type where it came first)
            if (ref_part(w.p).of != out.p)
                if (Word same; dyn_to(w, im, t, &same) && same.p == ref_part(w.p).of)
                    out = same;
            if (raised())
                return out;
            if (ref_part(w.p).of == out.p) {   // (typed code holds it from now on)
                hold_list(w.p, how);
                if (how != Given::Hold)
                    (void)snakehead::dyn::changing_typed(out.p);
            } else if (how != Given::Hold) {
                throw_text<TypeError>("a " + type_text(ref_part(w.p).im, ref_part(w.p).t)
                                      + " given where typed code keeps or changes a " + type);
            }
            return out;
        }
#if SNAKEHEAD_VM_BORDER
        if (foreign(w))
            return lend_foreign(w, im, t, out, how);
#endif
        // (before the items are read: the runtime reads a list of its own, at another level of calls)
        const int hand = how == Given::Keep && snakehead::handed_now != 0 ? snakehead::dyn::is_handed(w.p, nframes) : 0;
        const std::int64_t n = list_size(out.p);
        const bool inside = e == T_LIST || e == T_OPT || e == T_TUPLE || e == T_TUPOF;
        const auto items = [&](Given each) {
            for (std::int64_t i = 0; i < n && !raised(); i++) {
                const snakehead::dyn::HandedItems in{hand - 1};   // (for each: as above)
                const Word x = list_get(out.p, i), y = lend_word(list_get(w.p, i), im, d.a, x, each);
                if (y.u != x.u && !raised())
                    list_set_checked(out.p, Int(i), y);
            }
        };
        if (hand != 0) {   // (nobody else has it: no second list)
            if (inside)
                items(how);
            return out;
        }
        const bool just = just_word(w, im, t, out);
        if (how == Given::Hold && !just) {   // (a copy, whose items typed code reads as other values)
            snakehead::dyn::lend_list(w.p, out.p, how, type.c_str(), just, visit_own_list(out.p, [](auto l) { return sizeof(l.object()->items[0]); }));
            if (inside && !raised())
                items(how);
            return out;
        }
        if (!just)
            return other_words(w, im, t, out), out;
        if (snakehead::dyn::is_lent(w.p))   // (typed code reads a copy of it at the moment)
            return (void)snakehead::dyn::check_change(w.p), out;
        if (inside)
            items(how == Given::Hold || how == Given::Back ? Given::Inside : how);
        if (!raised())
            return wp(take_list(w.p, out.p, im, t, how));
        return out;
    }
    case T_TUPOF: case T_TUPLE: {
        w = as_tuple_w(w);
        const std::int64_t n = d.tag == T_TUPLE ? static_cast<std::int64_t>(d.items.size()) : list_size(out.p);
        for (std::int64_t i = 0; i < n && !raised(); i++) {
            const Word x = d.tag == T_TUPLE ? fields_of(out.p)[i] : list_get(out.p, i);
            const Word y = lend_word(fields_of(w.p)[i], im, d.tag == T_TUPLE ? d.items[static_cast<std::size_t>(i)] : d.a, x, how);
            if (y.u == x.u || raised())
                continue;
            if (d.tag == T_TUPLE)
                shade_word(fields_of(out.p)[i] = y);
            else
                list_set_checked(out.p, Int(i), y);
        }
        return out;
    }
    default: return out;
    }
}

Word bytes_taken(Word w);
// A tuple of Anys that are ints of 48 bits, floats, bools and strs as the tuple[...] of such that it is; false: dyn_to's
inline bool plain_tuple_to(Word w, const Image* im, const TypeDesc& d, std::uint32_t t, Word* out)
{
    constexpr std::size_t most = 8;
    const std::size_t n = d.items.size();
    if (w.u == anyw::none || !anyw::is_ref(w) || !is_tuple_object(w.p) || n > most || tuple_size(w.p) != static_cast<std::int64_t>(n))
        return false;
    Word items[most];
    const Word* const from = fields_of(w.p);
    for (std::size_t i = 0; i < n; ++i) {
        const Word x = from[i];
        const TypeTag tag = im->types[d.items[i]].tag;
        if (tag == T_INT && anyw::is_int48(x))
            items[i] = wi(static_cast<std::int64_t>(x.u << 16) >> 16);
        else if (tag == T_STR && x.u != anyw::none && anyw::is_ref(x) && x.p->type == &StrObject::gc_type)
            items[i] = x;
        else if (tag == T_FLOAT && anyw::is_float(x))
            items[i] = wf(any_float(x));
        else if (tag == T_BOOL && (x.u == anyw::true_ || x.u == anyw::false_))
            items[i] = wi(x.u == anyw::true_ ? 1 : 0);
        else
            return false;
    }
    Object* const o = new_tuple(static_cast<std::uint32_t>(n), im->trefs[t]);
    for (std::size_t i = 0; i < n; ++i)
        fields_of(o)[i] = items[i];   // (a new object is traced before a mark ends, and w holds the strs)
    *out = wp(o);
    return true;
}
bool is_type(Word w, const Image* im, std::uint32_t t);
// Whether the list w of Anys' could be given where typed code has one of type t (a T_LIST whose type in the table says it all), which changes nothing
// of it and raises nothing: one that no typed code holds by every value that it ever held (kinds.hpp), one that typed code has by its type.
bool would_take(Word w, const Image* im, std::uint32_t t)
{
    if (is_list_object(w.p) && is_typed_ref(w.p) && !ref_part(w.p).loose) {
        const RefPart& r = ref_part(w.p);
        return (r.im == im && r.t == t) || type_text(r.im, r.t) == type_text(im, t);
    }
    if (is_list_object(w.p))
        if (const Kinds* const left = left_of(w.p); !kinds_fit(left, im, im->types[t].a) || (left != nullptr && im->types[im->types[t].a].tag == T_FLOAT && (left->basics & Kinds::Int) != 0))
            return false;
    const list<Word> xs = list_at<Word>(dyn_aslist(w).p);
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (!is_type(xs[Int(i)], im, im->types[t].a))
            return false;
    return true;
}
// Whether the Any w is a value of type t, as typed code would be given it (snakehead.types.is_type, ANYIS): a bool is no int, an int no float. A dict
// and a set are tuples of their kind and the types in them there (Vmgen.test_type).
bool is_type(Word w, const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    const AnyKind k = any_kind(w);
    const bool object = k == A_OBJ && w.p != nullptr;
    const auto all = [&](Word items, std::uint32_t of) {
        const list<Word> xs = list_at<Word>(items.p);
        for (std::int64_t i = 0; i < xs.size().value(); i++)
            if (!is_type(xs[Int(i)], im, of))
                return false;
        return true;
    };
    const auto whole = [&](auto self, std::uint32_t u) -> bool {   // (whether the type u has neither a dict nor a set in it)
        const TypeDesc& e = im->types[u];
        return e.tag != T_KIND && e.tag != T_UNION && (e.tag == T_LIST || e.tag == T_OPT || e.tag == T_TUPOF ? self(self, e.a) : e.tag != T_TUPLE || std::all_of(e.items.begin(), e.items.end(), [&](std::uint32_t m) { return self(self, m); }));
    };
    switch (d.tag) {
    case T_ANY: return d.a == 0 || any_isinstance(w, im, false, t);
    case T_UNION: return std::any_of(d.items.begin(), d.items.end(), [&](std::uint32_t m) { return is_type(w, im, m); });
    case T_OPT: return k == A_NONE || is_type(w, im, d.a);
    case T_INT: return k == A_INT;
    case T_LIST:
        if (!object || !(is_list_object(w.p) || foreign_list(w)))
            return false;
        if (im->types[d.a].tag == T_ANY && im->types[d.a].a == 0)
            return true;
        return whole(whole, d.a) ? would_take(w, im, t) : all(dyn_aslist(w), d.a);
    case T_TUPLE: {
        if (!d.items.empty() && im->types[d.items[0]].tag == T_KIND) {
            if (!any_isinstance(w, im, false, d.items[0]) || !all(dyn_aslist(w), d.items[1]))
                return false;
            Word args[1] = {w};
            return d.items.size() == 2 || all(dyn_aslist(dyn_callmethod(args, 1, "values")), d.items[2]);
        }
        if (!object || !is_tuple_object(w.p) || tuple_size(w.p) != static_cast<std::int64_t>(d.items.size()))
            return false;
        for (std::size_t i = 0; i < d.items.size(); i++)
            if (!is_type(fields_of(w.p)[i], im, d.items[i]))
                return false;
        return true;
    }
    case T_TUPOF:
        if (!object || !is_tuple_object(w.p))
            return false;
        for (std::int64_t i = 0; i < tuple_size(w.p); i++)
            if (!is_type(fields_of(w.p)[i], im, d.a))
                return false;
        return true;
    case T_CLASS: return any_isinstance(w, im, true, d.a);
    case T_EXC: return object && is_instance(w.p, &BaseException::descriptor);
    default: return any_isinstance(w, im, false, t);
    }
}
Word dyn_convert(Word w, const Image* im, std::uint32_t t, const char* where, Given how)
{
    if (const std::uint8_t kinds = im->types[t].as_is; kinds != 0)   // (an int, or None, where an `int | None` is expected)
        if (const AnyKind k = any_kind(w); (kinds >> k & 1) != 0 && (k != A_OBJ || w.p->type == &StrObject::gc_type))
            return w;
    if (Word x; im->types[t].tag == T_TUPLE && plain_tuple_to(w, im, im->types[t], t, &x))
        return x;
    if (how == Given::Bytes) [[unlikely]] {
        if (im->types[t].tag == T_ANY && im->types[t].a == 1)
            return bytes_taken(w);
        how = Given::Keep;   // (a loaded module's image may say anything)
    }
    Word out;
    if (how == Given::Loop)
        how = Given::Read;
    only_read = how == Given::Read;
    refused_inside = how == Given::Refuse;
    held_others = false;
    const bool fits = dyn_to(w, im, t, &out);
    only_read = refused_inside = false;
    if (!fits) {
        if (raised())
            return Word();
        const std::string expected = type_text(im, t);
        if (held_others && any_kind(w) == A_OBJ && is_list_object(w.p))
            return snakehead::dyn::held_others(expected.c_str()), Word();
        if (im->types[t].tag == T_DICT && any_kind(w) == A_OBJ && w.p != nullptr && is_a_dict(w.p) && im->types[im->types[t].b].tag != T_ANY)
            return throw_refused<TypeError>("a dict of dynamic code given as a " + expected + " is not supported in the VM yet (a program compiled to C++ has it): give the variable that hint"), Word();
#if SNAKEHEAD_VM_LOADING
        snakehead::loading::note_hint(expected, any_type_name(w));
#endif
        snakehead::detail::raise_narrowed_type(snakehead::detail::NarrowForm::narrowed, where, expected.c_str(), nullptr, 0,
                                               any_type_name(w));
        return Word();
    }
    return how != Given::Read ? lend_word(w, im, t, out, how) : out;
}
// w (an Any) as a union that keeps the lists, dicts and tuples in it as typed code has them (an Any with its
// members, TypeDesc::items): the first of its members that takes it. False: none does. (Which scalars it takes its
// type does not say: those as they are.)
bool as_member(Word w, const Image* im, std::uint32_t t, Word* out)
{
    const TypeDesc& d = im->types[t];
    *out = w;
    if (d.tag == T_OPT)
        return any_kind(w) == A_NONE || as_member(w, im, d.a, out);
    if (d.tag != T_ANY)
        return dyn_to(w, im, t, out);
    const bool tuple = any_kind(w) == A_OBJ && is_tuple_object(w.p);
    if (d.items.empty() || any_kind(w) != A_OBJ || !(tuple || is_list_object(w.p) || is_dict_object(w.p)))
        return true;
    for (const std::uint32_t m : d.items) {
        const TypeDesc& md = im->types[m];
        if (md.tag != T_TUPLE && md.tag != T_TUPOF) {
            if (dyn_to(w, im, m, out))
                return true;
            if (raised())
                return false;
            continue;
        }
        // (a tuple of Anys, the lists in it typed)
        const std::int64_t n = tuple ? tuple_size(w.p) : -1;
        if (n < 0 || (md.tag == T_TUPLE && n != static_cast<std::int64_t>(md.items.size())))
            continue;
        Object* const o = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        bool all = true;
        for (std::int64_t i = 0; i < n && all; i++)
            all = as_member(fields_of(w.p)[i], im, md.tag == T_TUPLE ? md.items[static_cast<std::size_t>(i)] : md.a, &fields_of(o)[i]);
        if (raised())
            return false;
        if (all) {   // (the tuple itself where nothing in it changed)
            const auto k = static_cast<std::size_t>(n) * sizeof(Word);
            *out = std::memcmp(static_cast<const void*>(fields_of(o)), static_cast<const void*>(fields_of(w.p)), k) == 0 ? w : wp(o);
            return true;
        }
    }
    return false;
}

// The end of the call that the list w of dynamic code was given to, as the typed list `of`
void give_back_word(Word w, const Object* of)
{
    bool changed = false;
#if SNAKEHEAD_VM_BORDER
    if (any_kind(w) == A_OBJ && w.p != nullptr && foreign_list(w))
        return give_back_foreign(w, of);
#endif
    if (any_kind(w) != A_OBJ || w.p == nullptr || !is_list_object(w.p))
        return;
    if (!is_typed_ref(w.p))   // (a copy: Hold)
        (void)snakehead::dyn::take_back(w.p, of, &ListObject<Word>::gc_type, &changed);
    else if (ref_part(w.p).of == of)
        release_ref(w.p);
}
// what becomes of the list that parameter i of f is given
Given lent_to(const Func* f, std::uint32_t i) { return i < f->params.size() ? static_cast<Given>(f->params[i].lent) : Given::Keep; }

// an object of a script class (not an exception's built-in class, a function or a generator)
const VClass* script_class(Word w)
{
    if (any_kind(w) != A_OBJ || w.p->type->trace != trace_vobj || is_tuple_object(w.p))
        return nullptr;
    return class_of(w.p);
}

// the class above c, where it is one of the VM's
const VClass* base_of(const VClass* c)
{
    if (c->derived != nullptr)   // (one below a class compiled to C++: what a loaded module has between)
        return c->base_vc;
    const Descriptor* b = c->descp->base;
    return b != nullptr && b->type != nullptr && b->type->trace == trace_vobj ? reinterpret_cast<const VClass*>(b->type) : nullptr;
}

// the method `name` of class c or of a base
const Func* find_method(const VClass* c, std::string_view name)
{
    while (c != nullptr) {
        for (const auto& [n, f] : c->methods)
            if (n == name)
                return f;
        c = base_of(c);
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

// The arguments of a call of f from dynamic code bound to its parameters as CPython binds them:
// npos by position (from parameter `skip` on), then nkw by keyword (their names in kws, their
// values after the positional ones), the rest from their defaults; CPython's TypeErrors. The
// result has f->nparams - skip words.
Few<Word> bind_args(const Func* f, std::uint32_t skip, const Word* args, std::uint32_t npos,
                            const Names& kws)
{
    const std::uint32_t np = f->nparams - skip;
    // as CPython names it in its errors: its qualified name (Class.name, outer.<locals>.f)
    const std::string_view shown = f->qualname;
    auto param = [&](std::uint32_t i) -> const Func::Param* {
        return skip + i < f->params.size() ? &f->params[skip + i] : nullptr;
    };
    std::uint32_t npositional = 0, nrequired = 0;
    std::uint32_t varargs = np, varkw = np;
    for (std::uint32_t i = 0; i < np; i++) {
        const Func::Param* p = param(i);
        if (p == nullptr || p->kind <= 1) {
            npositional++;
            if (p == nullptr || p->dflt == 0)
                nrequired++;
        } else if (p->kind == 3)
            varargs = i;
        else if (p->kind == 4)
            varkw = i;
    }
    Few<Word> out(np);
    Few<std::uint8_t> set(np);
    // the values of the keyword arguments, after all those by position
    const Word* named = args + npos;
    if (varargs != np) {   // *args: the positional arguments past the others
        const std::uint32_t taken = std::min(npos, npositional);
        Object* rest = new_tuple(npos - taken, TREF_ANY);
        for (std::uint32_t i = taken; i < npos; i++)
            shade_word(fields_of(rest)[i - taken] = args[i]);
        out[varargs] = wp(rest);
        set[varargs] = true;
        npos = taken;
    }
    if (varkw != np) {   // **kwargs: the keyword arguments no parameter names
        dict<AnyKey, Word> rest;
        out[varkw] = wp(rest.object());
        set[varkw] = true;
    }
    for (std::uint32_t i = 0; i < std::min(npos, npositional); i++) {
        out[i] = args[i];
        set[i] = true;
    }
    for (std::size_t k = 0; k < kws.size(); k++) {
        std::uint32_t i = 0;
        while (i < np && !(param(i) != nullptr && (param(i)->kind == 0 || param(i)->kind == 2) && param(i)->name == kws[k]))
            i++;
        if (i == np && varkw != np) {
            // (the default of **kwargs is the name of the method's self or cls, where one may give it: Decl.plain_signature)
            if (const Func::Param* const rest = param(varkw); skip != 0 && rest != nullptr && rest->dflt == 6 && rest->s() == kws[k])
                return throw_text<TypeError>(std::string(shown) + "() got multiple values for argument '" + std::string(kws[k]) + "'"), out;
            dict_a(out[varkw]).set(AnyKey{of_str(str(kws[k]))}, named[k]);
            continue;
        }
        if (i == np) {
            auto text = [&] {
                std::string by_position;
                std::vector<std::string_view> names;
                for (std::uint32_t j = 0; j < np; j++)
                    if (const Func::Param* p = param(j); p != nullptr && (p->kind == 0 || p->kind == 2))
                        names.push_back(p->name);
                    else if (p != nullptr && p->kind == 1 && std::find(kws.begin(), kws.end(), p->name) != kws.end())
                        by_position += (by_position.empty() ? "" : ", ") + std::string(p->name);
                return by_position.empty() ? snakehead::dyn::unexpected_keyword_text(shown, kws[k], names)
                                           : snakehead::dyn::positional_only_text(shown, by_position);
            };
            return throw_text<TypeError>(text()), out;
        }
        if (set[i])
            return throw_text<TypeError>(std::string(shown) + "() got multiple values for argument '" + std::string(kws[k]) + "'"), out;
        out[i] = named[k];
        set[i] = true;
    }
    if (npos > npositional) {   // (after the keywords' errors, as CPython looks; a method's self counted)
        std::size_t kwonly = 0;
        for (std::uint32_t i = 0; i < np; i++)
            if (set[i] && param(i) != nullptr && param(i)->kind == 2)
                kwonly++;
        return throw_text<TypeError>(snakehead::dyn::too_many_text(shown, nrequired + skip, npositional + skip, npos + skip, kwonly)), out;
    }
    // (CPython names the missing positional ones first; the keyword-only ones only when none is)
    Names missing;
    bool kwonly_missing = true;
    list<Word> kept;   // (what a default_factory made, while the next one runs)
    for (std::uint32_t i = 0; i < np; i++) {
        if (set[i])
            continue;
        const Func::Param* p = param(i);
        switch (p == nullptr ? 0 : p->dflt) {
        case 0:
            if (p == nullptr || p->kind != 2)
                kwonly_missing = false;
            else if (!missing.empty() && !kwonly_missing)
                break;
            missing.push_back(p != nullptr ? std::string_view(p->name) : std::string_view("?"));
            break;
        case 1: out[i] = wp(nullptr); break;
        case 2: out[i] = box_bool(false); break;
        case 3: out[i] = box_bool(true); break;
        case 4: out[i] = box_int(p->i()); break;
        case 5: out[i] = box_float(p->f()); break;
        case 6: out[i] = of_str(str(p->s())); break;
        case 8: out[i] = from_any(snakehead::Any::of_type(&snakehead::dyn::omitted)); break;   // (one computed when the def ran)
        case 9: out[i] = box_dynamic(*f->image->globals[p->u(0)], f->image, p->u(1)); break;
        default:
            // (a dataclass field's default_factory: a function of the image makes its value, Vmgen.compile_dc_init)
            if (const Func* const make = find_named(linker.funcs, std::string(f->name) + ".$make_" + std::string(p->name)); make != nullptr && make->rtype != 0) {
                const Word made = call_function(make, nullptr, 0);
                if (raised())
                    return out;
                kept.append(out[i] = box_dynamic(made, make->image, make->rtype - 1));
                break;
            }
            return throw_refused<TypeError>(std::string(shown) + "(): the default of '" + std::string(p->name)
                                  + "' is not a constant, which Snakehead passes in a direct call only"), out;
        }
    }
    if (!missing.empty()) {   // CPython's "'a', 'b' and 'c'"
        auto text = [&] {
            std::string names;
            for (std::size_t i = 0; i < missing.size(); i++) {
                if (i != 0)
                    names += missing.size() == 2 ? " and " : i + 1 == missing.size() ? ", and " : ", ";
                names += missing[i] == "?" ? "?" : "'" + std::string(missing[i]) + "'";
            }
            return std::string(shown) + "() missing " + std::to_string(missing.size()) + " required "
                   + (kwonly_missing ? "keyword-only" : "positional") + " argument" + (missing.size() == 1 ? "" : "s") + ": " + names;
        };
        return throw_text<TypeError>(text()), out;
    }
    return out;
}

// Whether w is an iterator itself, not what makes one; or it raises: w is no iterable
bool is_iterator(Word w)
{
    if (script_class(w) != nullptr)
        return has_method(w, "__next__");
#if SNAKEHEAD_VM_BORDER
    if (foreign(w))
        return defer(DOp::Iter, {}, {w}).u == w.u && !raised();
#endif
    const Word i = dyn_iter(w, false);
    return i.u == w.u && !raised();
}

// A function with a parameter of Iterable[T] or Sequence[T] is compiled once for each type that typed code gives there
// (Syntax.Read_params): of them the one that takes `args`, the arguments bound to f's parameters. Another iterable than a
// list, a tuple or an iterator is made a list of, which the function only reads.
const Func* variant_for(const Func* f, std::uint32_t skip, Few<Word>& args)
{
    constexpr std::size_t most = 10;   // (Read_params.expand)
    const Func* all[most] = {f};
    std::size_t n = 1;
    const auto dot = f->name.rfind('.');
    for (const std::string own(f->name.substr(dot + 1)), in(f->name.substr(0, dot + 1)); n < most; n++) {
        const std::string name = in + "$ov" + std::to_string(n) + "_" + own;
        for (const Func* const g : f->image->funcs)
            if (g->name == name && g->nparams == f->nparams && g->ptypes.size() == f->ptypes.size())
                all[n] = g;
        if (all[n] == nullptr)
            break;
    }
    const auto tag = [&](const Func* g, std::uint32_t i, const TypeDesc** of = nullptr) {
        if (g->ptypes[i] == 0)
            return T_NONE;
        const TypeDesc* d = &g->image->types[g->ptypes[i] - 1];
        if (d->tag == T_OPT)
            d = &g->image->types[d->a];
        else if (d->tag == T_UNION && d->items.size() == 2 && g->image->types[d->items[1]].tag == T_NONE)
            d = &g->image->types[d->items[0]];
        if (of != nullptr)
            *of = d;
        return d->tag;
    };
    bool out[most] = {};
    for (std::uint32_t i = skip; i < f->nparams && i < f->ptypes.size(); i++) {
        const TypeDesc* steps = nullptr;
        bool tuples = false;
        for (std::size_t k = 1; k < n; k++)
            if (const auto t = tag(all[k], i); t == T_TUPOF)
                tuples = true;
            else if (t == T_GEN)
                (void)tag(all[k], i, &steps);
        if (tag(f, i) != T_LIST || (!tuples && steps == nullptr))
            continue;
        Word& w = args[i - skip];
        auto takes = T_LIST;
        if (is_tuple_w(w) && tuples)
            takes = T_TUPOF;
        else if (any_kind(w) == A_NONE || (any_kind(w) == A_OBJ && (is_list_object(w.p) || foreign_list(w))))
            ;
        else if (Word g; steps != nullptr && is_iterator(w) && steps->a != 0 && steps_of(w, f->image, steps->a, &(g = w))) {
            takes = T_GEN;
            w = g;
        } else if (raised())
            return f;
        else if (steps != nullptr || (any_kind(w) == A_OBJ && (w.p->type == &StrObject::gc_type || is_range(w)))) {   // (an Iterable; a Sequence is no set)
            w = dyn_aslist(w);
            if (raised())
                return f;
        }
        for (std::size_t k = 0; k < n; k++)
            out[k] = out[k] || tag(all[k], i) != takes;
    }
    for (std::size_t k = 0; k < n; k++)
        if (!out[k])
            return all[k];
    return f;
}

// The lists that a function has until it returns (Given::Hold, Back), of a call from dynamic code: given back at its end. (Func::lends: a
// function without such a parameter asks nothing; one with it is called by dyn_call alone, not by a frame that the loop pushes)
class Lent {
public:
    explicit Lent(const Func* f) : f_(f) {}
    Lent(const Lent&) = delete;
    Lent& operator=(const Lent&) = delete;
    ~Lent()
    {
        for (std::size_t i = 0; i + 1 < all_.size(); i += 2)
            give_back_word(all_[i], all_[i + 1].p);
    }
    Word convert(Word w, std::uint32_t i)
    {
        const Given how = lent_to(f_, i);
        const std::uint32_t before = f_->lends ? holds_of(w) : 0;
        const Word out = dyn_convert(w, f_->image, f_->ptypes[i] - 1, nullptr, how);
        if ((how == Given::Hold || how == Given::Back) && !raised() && any_kind(w) == A_OBJ && w.p != nullptr && (is_list_object(w.p) || foreign_list(w)) && (out.p != w.p || holds_of(w) > before)) {
            all_.push_back(w);
            all_.push_back(out);
            kept_.append(w);
        }
        return out;
    }

private:
    static std::uint32_t holds_of(Word w) { return any_kind(w) == A_OBJ && w.p != nullptr && is_taken(w.p) ? ref_part(w.p).holds : 0; }
    const Func* f_;
    std::vector<Word> all_;
    list<Word> kept_ = f_->lends ? list<Word>() : snakehead::unfilled<list<Word>>();   // (a root)
};
// f(args...) from dynamic code: each argument (from the first, after `skip` passed as they are)
// converted to its parameter's type, the result boxed by f's return type; kws the names of the
// last arguments, passed by keyword
Word dyn_call(const Func* f, Word* args, std::uint32_t n, std::uint32_t skip, const Names& kws = no_names)
{
    // (the common call: as many positional arguments as f has parameters, none keyword-only,
    // converted in a frame of their own, with nothing to bind)
    constexpr std::uint32_t small = 16;
    if (kws.empty() && n == f->nparams && n <= small && f->ptypes.size() >= n && !f->varied) {
        bool plain = true;
        for (std::uint32_t i = skip; i < n && plain; i++)
            plain = f->ptypes[i] != 0 && (i >= f->params.size() || f->params[i].kind <= 1);
        if (plain) {
            Word all[small];
            Lent lent(f);
            for (std::uint32_t i = 0; i < n; i++) {
                all[i] = i < skip ? args[i] : lent.convert(args[i], i);
                if (raised())
                    return Word();
            }
            const Word r = call_function(f, all, n);
            if (raised())
                return Word();
            return f->rtype == 0 ? r : box_dynamic(r, f->image, f->rtype - 1);
        }
    }
    Few<Word> bound = bind_args(f, skip, args + skip, n - skip - static_cast<std::uint32_t>(kws.size()), kws);
    if (raised())
        return Word();
    if (f->varied) [[unlikely]]
        f = variant_for(f, skip, bound);
    if (raised())
        return Word();
    Few<Word> all(f->nparams);
    for (std::uint32_t i = 0; i < f->nparams; i++)
        all[i] = i < skip ? args[i] : bound[i - skip];
    Lent lent(f);
    for (std::uint32_t i = skip; i < f->nparams; i++) {
        const std::uint32_t t = i < f->ptypes.size() ? f->ptypes[i] : 0;
        if (t == 0)
            return throw_text<TypeError>(std::string(f->qualname) + "() has a parameter dynamic code cannot pass"), Word();
        all[i] = lent.convert(all[i], i);
        if (raised())
            return Word();
    }
    const Word r = call_function(f, all.data(), f->nparams);
    if (raised())
        return Word();
    return f->rtype == 0 ? r : box_dynamic(r, f->image, f->rtype - 1);
}

// a function value (a FnObj) called from dynamic code
// Whether a method may answer NotImplemented by a mark (snakehead::declined): one with a name of two underscores whose result is a bool
bool may_decline(const Func* f)
{
    if (f->rtype == 0 || f->image->types[f->rtype - 1].tag != T_BOOL)
        return false;
    const std::string_view name = f->name;
    const auto dot = name.rfind('.');
    return name.substr(dot == std::string_view::npos ? 0 : dot + 1).starts_with("__");
}
// ... called by its name, as any method: then NotImplemented is its value
template <class F>
Word asked_by_name(const Func* f, F call)
{
    if (!may_decline(f))
        return call();
    snakehead::Asking asking;
    const Word r = call();
    return asking.no() ? box_type(&snakehead::dyn::not_implemented) : r;
}

Word dyn_call_value(Word fn, Word* args, std::uint32_t n, const Names& kws = no_names)
{
    auto* o = static_cast<FnObj*>(fn.p);
    const Func* f = o->fn;
    if (o->loose) [[unlikely]] {   // the function itself, of the object and the arguments
        SNAKEHEAD_VM_HOLD(o);
        list<Word> all;
        all.append(wp(o->self_));
        for (std::uint32_t i = 0; i < n; i++)
            all.append(args[i]);
        FnObj* const plain = new_fn(f, nullptr, o->ncap);
        for (std::uint32_t i = 0; i < o->ncap; i++)
            plain->caps()[i] = o->caps()[i];
        return dyn_call_value(wp(plain), items_of(all.object()), n + 1, kws);
    }
    if (o->ncap != 0 || o->self_ != nullptr) {
        // a closure or a bound method: its own arguments bound and converted, then call_value
        const std::uint32_t skip = o->self_ != nullptr ? 1 : 0;
        if (f->varied && o->ncap == 0) [[unlikely]] {
            Few<Word> all(n + 1);
            all[0] = wp(o->self_);
            for (std::uint32_t i = 0; i < n; i++)
                all[i + 1] = args[i];
            return dyn_call(f, all.data(), n + 1, 1, kws);
        }
        Few<Word> bound = bind_args(f, skip, args, n - static_cast<std::uint32_t>(kws.size()), kws);
        if (raised())
            return Word();
        Lent lent(f);
        for (std::uint32_t i = 0; i < bound.size(); i++) {
            const std::uint32_t t = skip + i < f->ptypes.size() ? f->ptypes[skip + i] : 0;
            if (t == 0)
                return throw_text<TypeError>(std::string(f->qualname) + "() has a parameter dynamic code cannot pass"), Word();
            bound[i] = lent.convert(bound[i], skip + i);
            if (raised())
                return Word();
        }
        const Word r = call_value(fn, bound.data(), static_cast<std::uint32_t>(bound.size()));
        if (raised())
            return Word();
        return f->rtype == 0 ? r : box_dynamic(r, f->image, f->rtype - 1);
    }
    return dyn_call(f, args, n, 0, kws);
}

Word dyn_call_loose(Word fn, const Word* args, std::uint32_t n)
{
    Few<Word> given(n);
    for (std::uint32_t i = 0; i < n; i++)
        given[i] = args[i];
    return dyn_call_value(fn, given.data(), n);
}

// a dunder method of an object's class, called with the other operands, or false
bool dunder(Word self, const char* name, Word* rest, std::uint32_t n, Word* out)
{
    const VClass* c = script_class(self);
    if (c == nullptr)
        return false;
    const Func* f = seen_method(c, name);
    // (a typed __eq__ is asked about an object of its class alone; about another value, the one the class has for any)
    bool any_eq = false;
    if (f != nullptr && n == 1 && std::strcmp(name, "__eq__") == 0 && !eq_takes(f, rest[0])) {
        f = find_method(c, "$eq_object");
        any_eq = true;
    }
    if (f == nullptr)
        return false;
    Word args[4];
    args[0] = self;
    for (std::uint32_t i = 0; i < n; i++)
        args[1 + i] = rest[i];
    snakehead::Asking asking;
    *out = dyn_call(f, args, n + 1, 1);
    if (any_eq && any_kind(*out) == A_NONE && !raised())
        return false;
    return !snakehead::dyn::said_no(asking, is_typebox(*out) ? to_any(*out) : snakehead::Any())
           && !(n == 1 && raised() && snakehead::dyn::operand_declined(c->descp, name));
}

// The dict that an object of a class below dict holds (stdlib/_dyn_bases.py), where CPython copies it without asking the
// object: w itself of every other value.
Word plain_dict(Word w)
{
    if (Word raw; dunder(w, "_snk_raw", nullptr, 0, &raw) && !raised())
        return raw;
    return w;
}

Word indexed(Word x);
// snakehead::structs::number: what pack() takes an object of the program as
Word struct_number(Word x, std::int64_t kind)
{
    if (kind == 3)
        return of_str(str(any_type_name(x)));
    if (kind == 2)
        return box_bool(any_truth(x));
    if (Word r; kind == 1 && dunder(x, "__float__", nullptr, 0, &r)) {
        if (raised())
            return Word();
        if (any_kind(r) != A_FLOAT)
            return throw_text<TypeError>(std::string(any_tp_name(x)) + ".__float__ returned non-float (type " + any_tp_name(r) + ")"), Word();
        return r;
    }
    return indexed(x);
}

// whether w is an object whose class has an __eq__ of an Any
bool takes_any_eq(Word w)
{
    const VClass* c = script_class(w);
    const Func* f = c != nullptr ? find_method(c, "__eq__") : nullptr;
    if (f != nullptr && find_method(c, "$eq_object") != nullptr)
        return true;
    return f != nullptr && f->ptypes.size() > 1 && f->ptypes[1] != 0 && f->image->types[f->ptypes[1] - 1].any_value();
}

// a op b of objects by their classes' methods, as CPython's do_richcompare: each side asked once, the right
// one first (reflected) where its class is a proper subclass of the left one's; a side with no __ne__ gives
// its __eq__ negated. 1 or 0; -1 where neither has a method for it, -2 where all asked declined.
int rich_compare(DOp op, Word a, Word b)
{
    static const char* const names[] = {"__eq__", "__ne__", "__lt__", "__le__", "__gt__", "__ge__"};
    static const char* const swapped[] = {"__eq__", "__ne__", "__gt__", "__ge__", "__lt__", "__le__"};
    const int i = static_cast<int>(op) - static_cast<int>(DOp::Eq);
    const VClass *ca = script_class(a), *cb = script_class(b);
    int answer = -1;
    const auto ask = [&](const VClass* c, Word self, Word other, const char* name) {
        const bool negated = op == DOp::Ne && c != nullptr && find_method(c, name) == nullptr;
        if (negated)
            name = "__eq__";
        if (c == nullptr || find_method(c, name) == nullptr)
            return false;
        Word out;
        if (!dunder(self, name, &other, 1, &out)) {
            answer = -2;
            return false;
        }
        answer = any_truth(out) != negated ? 1 : 0;
        return true;
    };
    const bool right_first = ca != nullptr && cb != nullptr && cb != ca && is_instance(b.p, ca->descp);
    if (!right_first || !ask(cb, b, a, swapped[i]))
        if (!ask(ca, a, b, names[i]) && !right_first)
            (void)ask(cb, b, a, swapped[i]);
    return answer;
}

// a == b of objects where either's class has __eq__: 1 or 0, or -1 where neither has one
int dunder_equal(Word a, Word b)
{
    const int r = rich_compare(DOp::Eq, a, b);
    return r == -2 ? (a.u == b.u ? 1 : 0) : r;
}

std::int64_t index_of(Word key);

// what a __len__ gave, not below 0
std::int64_t len_of(Word out)
{
    const bool large = any_kind(out) == A_INT && any_Int(out) != Int(any_Int(out).clamped());
    const std::int64_t n = large ? any_Int(out).clamped() : index_of(out);
    if (raised())
        return 0;
    if (n < 0)
        return throw_text<ValueError>("__len__() should return >= 0"), 0;
    if (large)
        return throw_text<OverflowError>("cannot fit 'int' into an index-sized integer"), 0;
    return n;
}

// the truth of an object whose class has __bool__ (which must give a bool) or else __len__: 1
// or 0, or -1 where it has neither
int dunder_truth(Word w)
{
    Word out;
    if (dunder(w, "__bool__", nullptr, 0, &out)) {
        if (raised())
            return 0;
        if (any_kind(out) != A_BOOL)
            return throw_text<TypeError>(std::string("__bool__ should return bool, returned ") + any_tp_name(out)), 0;
        return out.u == anyw::true_ ? 1 : 0;
    }
    if (dunder(w, "__len__", nullptr, 0, &out))
        return !raised() && len_of(out) != 0 ? 1 : 0;
    return -1;
}

const char* binary_dunder(DOp op, bool reflected)
{
    static const char* const names[] = {"add", "sub", "mul", "matmul", "truediv", "floordiv", "mod", "pow",
                                        "lshift", "rshift", "and", "or", "xor"};
    static char bufs[2][24];
    char* const buf = bufs[reflected ? 1 : 0];
    snk_message name = snk_message_on(buf, sizeof bufs[0]);
    for (const std::string_view part : {"__", reflected ? "r" : "", names[static_cast<int>(op)], "__"})
        snk_message_text(&name, part.data(), part.size());
    return buf;
}

// a op b by a dunder method of either operand's class (a.__add__(b), then b.__radd__(a)); two objects of
// one class have a's asked alone, and b's goes first where its class derives from a's and has another
// __radd__ than a's (CPython's binary_op1 and slot functions)
bool either_dunder(const char* name, const char* reflected, Word a, Word b, Word* out)
{
    const VClass *ca = script_class(a), *cb = script_class(b);
    bool b_first = false;
    if (ca != nullptr && cb != nullptr && ca != cb) {
        const Func* theirs = find_method(cb, reflected);
        b_first = theirs != nullptr && theirs != find_method(ca, reflected) && is_instance(b.p, ca->descp);
    }
    if (b_first && dunder(b, reflected, &a, 1, out))
        return true;
    return dunder(a, name, &b, 1, out) || (!b_first && (ca == nullptr || ca != cb) && dunder(b, reflected, &a, 1, out));
}
bool binary_dunder_call(DOp op, Word a, Word b, Word* out)
{
    return either_dunder(binary_dunder(op, false), binary_dunder(op, true), a, b, out);
}

// a list[Any] of the values (a typed list's boxed)
Object* any_list_of(Object* o)
{
    if (is_any_list(o))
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
        return snakehead::dyn::index_sized(to_any(key), true);
    if (k == A_BOOL)
        return key.u == anyw::true_ ? 1 : 0;
    return throw_text<TypeError>(std::string("list indices must be integers or slices, not ") + any_tp_name(key)), 0;
}

// v[key]'s position: as index_of, a big one the IndexError CPython raises for it
std::int64_t position_of(Word key)
{
    if (any_kind(key) != A_INT)
        return index_of(key);
    std::int64_t at = 0;
    (void)snakehead::detail::index_fits(any_Int(key), at);
    return at;
}

bool has_method(Word w, std::string_view name)
{
    const VClass* c = script_class(w);
    return c != nullptr && seen_method(c, name) != nullptr;
}

// w where an int is needed as an index, a count or a bound: of an object with __index__, that int
Word indexed(Word w)
{
    Word out;
    if (!dunder(w, "__index__", nullptr, 0, &out))
        return enum_prim(w, true, &out) ? out : w;   // (a StrEnum's member: the str a method of a str takes)
    if (raised())
        return Word();
    if (any_kind(out) != A_INT && any_kind(out) != A_BOOL)
        return throw_text<TypeError>(std::string("__index__ returned non-int (type ") + any_tp_name(out) + ")"), Word();
    return out;
}

bool is_tuple_w(Word w) { return any_kind(w) == A_OBJ && is_tuple_object(w.p); }

bool is_namedtuple_w(Word w)
{
    const VClass* c = script_class(w);
    return c != nullptr && c->namedtuple;
}
Word as_tuple_w(Word w)
{
    if (!is_namedtuple_w(w))
        return w;
    const VClass* c = script_class(w);
    Object* t = new_tuple(static_cast<std::uint32_t>(c->eq_fields.size()), TREF_ANY);
    for (std::size_t i = 0; i < c->eq_fields.size(); i++)
        shade_word(fields_of(t)[i] = box_dynamic(field_value(w.p, c->eq_fields[i]), c->image, c->field_types[c->eq_fields[i]]));
    return wp(t);
}

// a tuple of Anys of a list's elements, and back
Word tuple_of_list(Object* l)
{
    const std::int64_t n = list_size(l);
    Object* o = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
    for (std::int64_t i = 0; i < n; i++)
        shade_word(fields_of(o)[i] = any_of_element(l, i));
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
bool item_equal_other(Word a, Word b);

// two items of containers: the same object, or == (PyObject_RichCompareBool); of two floats the same nan too, by its bits
bool same_nan(Word a, Word b) { return any_kind(a) == A_FLOAT && any_kind(b) == A_FLOAT && snakehead::detail::same_float(any_float(a), any_float(b)); }
bool any_eq(Word a, Word b) { return dyn_compare(DOp::Eq, a, b); }
inline bool is_plain_str(Word w) { return anyw::is_ref(w) && w.p->type == &StrObject::gc_type; }
// Whether two items are the same (item_equal), where their kinds alone say how to compare them: ints of 48 bits, floats, strs, None. 1, 0, or
// -1: another value is one of the two, whose == may be the program's (dynamic.cpp's same_plain)
inline int same_plain(Word a, Word b)
{
    if (a.u == b.u)   // (the same number, or the very same object)
        return 1;
    if (anyw::is_int48(a) && anyw::is_int48(b))
        return 0;
    if (anyw::is_float(a) && anyw::is_float(b))
        return snakehead::detail::same_float(any_float(a), any_float(b));
    const bool s = is_plain_str(a), t = is_plain_str(b);
    if (s && t)
        return as_str(a).view() == as_str(b).view();
    const auto plain = [](Word w) { return !anyw::is_ref(w); };   // (a number, a bool, None)
    if (s || t || a.u == anyw::none || b.u == anyw::none)
        return (s || plain(a)) && (t || plain(b)) ? 0 : -1;
    return -1;
}
// The items of a plain list of Anys, neither lent nor by reference, or a tuple's
struct PlainItems {
    const Word* p;
    std::int64_t n;
};
inline PlainItems items_now(Object* o)
{
    if (is_tuple_object(o))
        return {fields_of(o), tuple_size(o)};
    if (o->type != &ListObject<Word>::gc_type)
        return {nullptr, 0};
    const auto& items = static_cast<const ListObject<Word>*>(o)->items;
    return {items.begin(), static_cast<std::int64_t>(items.size())};
}
// The first item from the i-th on that is x, or that same_plain does not tell; the length where there is none. (Of what is no plain list or
// tuple nothing is looked at: i.)
std::int64_t first_like(Object* o, std::int64_t i, Word x)
{
    const auto [p, n] = items_now(o);
    if (p == nullptr)
        return i;
    if (anyw::is_int48(x))
        for (; i < n && anyw::is_int48(p[i]) && p[i].u != x.u; ++i)
            ;
    while (i < n && same_plain(p[i], x) == 0)
        ++i;
    return i;
}
// The first place from the i-th on where a and b have items that are not the same, or that same_plain does not tell; the shorter one's
// length where there is none
std::int64_t first_apart(Object* a, Object* b, std::int64_t i)
{
    const auto [p, n] = items_now(a);
    const auto [q, m] = items_now(b);
    if (p != nullptr && q != nullptr)
        while (i < n && i < m && same_plain(p[i], q[i]) == 1)
            ++i;
    return i;
}
bool item_equal(Word a, Word b)
{
    if (const int same = same_plain(a, b); same >= 0)
        return same != 0;
    return item_equal_other(a, b);
}
bool item_equal_other(Word a, Word b) { return dyn_compare(DOp::Eq, a, b) || same_nan(a, b); }

// < <= > >= of two lists or two tuples: by their first unequal elements, else their lengths
bool seq_compare(DOp op, Object* a, Object* b)
{
    if (nested_check())
        return false;
    auto size = [](Object* o) { return is_tuple_object(o) ? tuple_size(o) : list_size(o); };
    auto at = [](Object* o, std::int64_t i) { return is_tuple_object(o) ? fields_of(o)[i] : any_of_element(o, i); };
    const CompareDepth depth;
    if (raised())
        return false;
    for (std::int64_t i = 0; i < size(a) && i < size(b); i++) {   // (as they are now: an __eq__ may shorten one)
        const Word x = at(a, i), y = at(b, i);
        if (!any_same(x, y))
            return !raised() && dyn_compare(op, x, y);
    }
    const std::int64_t n = size(a), m = size(b);
    switch (op) {
    case DOp::Lt: return n < m;
    case DOp::Le: return n <= m;
    case DOp::Gt: return n > m;
    default: return n >= m;
    }
}

Word dyn_getitem(Word v, Word key);
Word dyn_callmethod(Word* args, std::uint32_t n, std::string_view spec);
bool set_view(Word w) { return any_kind(w) == A_OBJ && (dview_kind(w.p) == 0 || dview_kind(w.p) == 2); }   // (not dict_values)
bool is_dict_w(Word w) { return is_dict_a(w) || (any_kind(w) == A_OBJ && is_dict_s(w.p)); }
std::int64_t dyn_len(Word v);
bool dyn_contains(Word c, Word x);

// view & other: a new set of what is in both, met in the shorter one's order (dictobject.c)
Object* view_and(Word a, Word b)
{
    Word self = set_view(a) ? a : b, other = set_view(a) ? b : a;
    const std::int64_t n = dyn_len(self);
    if (is_set(other) && set_used(other.p) <= n)
        return set_intersection(other.p, self);
    if (set_view(other) && dyn_len(other) > n)
        std::swap(self, other);
    Object* r = new_set();
    Object* items = dyn_aslist(other).p;
    if (raised())
        return r;
    for (std::int64_t i = 0; i < list_size(items); i++)
        if (const Word x = any_of_element(items, i); dyn_contains(self, x) || raised()) {
            if (!raised())
                set_add(r, x);
            if (raised())
                break;
        }
    return r;
}

// a op b where one is a dict's keys or items: a new set
Word view_binary(DOp op, Word a, Word b)
{
    if (op == DOp::And)
        return wp(view_and(a, b));
    Object* r = set_of(a);
    if (raised())
        return Word();
    if (op == DOp::Or)
        set_update(r, b);
    else if (op == DOp::Sub)
        set_difference_update(r, b);
    else if (const Word other = is_set(b) ? b : wp(set_of(b)); !raised())
        set_symmetric_difference_update(r, other);
    return wp(r);
}

bool view_subset(Word a, Word b)
{
    Object* items = dyn_aslist(a).p;
    if (raised())
        return false;
    for (std::int64_t i = 0; i < list_size(items); i++)
        if (!dyn_contains(b, any_of_element(items, i)) || raised())
            return false;
    return true;
}

bool views(Word a, Word b) { return (set_view(a) && (set_view(b) || is_set(b))) || (set_view(b) && is_set(a)); }

// a op b of dict views or sets, one a view: by their sizes, then the smaller's members
bool view_compare(DOp op, Word a, Word b)
{
    const std::int64_t n = dyn_len(a), m = dyn_len(b);
    switch (op) {
    case DOp::Eq: return n == m && view_subset(a, b);
    case DOp::Ne: return !(n == m && view_subset(a, b));
    case DOp::Lt: return n < m && view_subset(a, b);
    case DOp::Le: return n <= m && view_subset(a, b);
    case DOp::Gt: return n > m && view_subset(b, a);
    default: return n >= m && view_subset(b, a);
    }
}

// a op b, and a op= b (inplace: only its error's text differs; dyn_inplace has what changes a)
// (`asked`: whose methods have declined already, operator_result: 1 a's, 2 b's, the only one there is)
Word dyn_binary(DOp op, Word a, Word b, bool inplace = false, int asked = 0)
{
    SNAKEHEAD_VM_DEFER(foreign(a) || foreign(b), defer(op, {}, {a, b}))
    if (asked == 0 && op == DOp::Mul && any_kind(a) == A_OBJ && a.p->type == &ListObject<Word>::gc_type && anyw::is_int48(b)) {   // [x] * n
        SNAKEHEAD_VM_HOLD(a.p);
        return wp((list_at<Word>(a.p) * any_Int(b)).object());
    }
    if (op == DOp::Mod && any_kind(a) == A_OBJ && a.p->type == &StrObject::gc_type) {
        if (snakehead::Any held; script_class(b) != nullptr && snakehead::dyn::held_value(to_any(b), "tuple", held))
            b = from_any(held);
        b = as_tuple_w(b);
        if (raised())
            return Word();
        // fmt % args: a tuple's values, or the one value
        const bool tup = is_tuple_w(b);
        const std::size_t n = tup ? static_cast<std::size_t>(tuple_size(b.p)) : 1;
        auto item = [&](std::size_t i) { return tup ? fields_of(b.p)[i] : b; };
        const std::function<snakehead::Any(const str&)> member = [&](const str& k) { return to_any(dyn_getitem(b, of_str(k))); };
        const bool map = is_dict_w(b) || (any_kind(b) == A_OBJ && is_list_object(b.p)) || is_range(b) || has_method(b, "__getitem__");
        return of_str(snakehead::dyn::percent(as_str(a).view(), n, [&](std::size_t i) { return to_any(item(i)); },
                                              [&](const snakehead::Any& v, bool r) { return any_text(from_any(v), !r); },
                                              map ? &member : nullptr));
    }
    snakehead::Any x = to_any(a), y = to_any(b), r;
    if (asked == 0 && snakehead::dyn::binary(op, x, y, r, inplace))
        return from_any(r);
    if (op == DOp::Pow && snakehead::dyn::complex_power(op, x, y)) {
        if (complex_zero.p == nullptr)
            return snakehead::dyn::no_complex_power(), Word();
        const Word base = dyn_binary(DOp::Add, complex_zero, a);
        return raised() ? Word() : dyn_binary(DOp::Pow, base, b, inplace);
    }
    Word out;
    if (asked == 0 ? binary_dunder_call(op, a, b, &out) : asked == 1 && script_class(a) != script_class(b) && dunder(b, binary_dunder(op, true), &a, 1, &out))
        return out;
    SNAKEHEAD_VM_OWN(own_container, a);
    SNAKEHEAD_VM_OWN(own_container, b);
    a = as_tuple_w(a);
    if (!raised())
        b = as_tuple_w(b);
    if (raised())
        return Word();
    if (op == DOp::Or && is_dict_w(a) && is_dict_w(b)) {   // dict_or: a copy, updated
        Word made[2];
        if (is_dict_a(a)) {
            made[0] = wp(dict_a(a).copy().object());
        } else {
            made[0] = wp(dict<AnyKey, Word>().object());
            made[1] = a;
            (void)dyn_callmethod(made, 2, "update");
            if (raised())
                return Word();
        }
        made[1] = b;
        const Word d = made[0];
        (void)dyn_callmethod(made, 2, "update");
        return d;
    }
    if (is_set(a) && is_set(b)) {   // CPython's set_or, set_and, set_sub, set_xor
        switch (op) {
        case DOp::Or: {
            Object* r = set_union(a.p, b.p);
            if (raised())
                return Word();
            return wp(like(a.p, r));
        }
        case DOp::And: return wp(like(a.p, set_intersection(a.p, b)));
        case DOp::Sub: return wp(like(a.p, set_difference(a.p, b)));
        case DOp::Xor: return wp(like(a.p, set_symmetric_difference(a.p, b)));
        default: break;
        }
    }
    if ((set_view(a) || set_view(b)) && (op == DOp::Or || op == DOp::And || op == DOp::Sub || op == DOp::Xor))
        return view_binary(op, a, b);
    const bool la = any_kind(a) == A_OBJ && is_list_object(a.p), lb = any_kind(b) == A_OBJ && is_list_object(b.p);
    if (op == DOp::Add && la && lb) {
        list<Word> l;
        list_each(any_list_of(a.p), [&](Word w) { l.append(w); });
        list_each(any_list_of(b.p), [&](Word w) { l.append(w); });
        return wp(l.object());
    }
    if (op == DOp::Add && la)
        return throw_text<TypeError>(std::string("can only concatenate list (not \"") + any_tp_name(b) + "\") to list"), Word();
    const bool ta = is_tuple_w(a), tb = is_tuple_w(b);
    if (op == DOp::Add && ta && tb) {
        const std::int64_t n = tuple_size(a.p), m = tuple_size(b.p);
        if (n == 0 || m == 0)   // (the other one itself, as CPython's)
            return m == 0 ? a : b;
        Object* o = new_tuple(static_cast<std::uint32_t>(n + m), TREF_ANY);
        for (std::int64_t i = 0; i < n; i++)
            shade_word(fields_of(o)[i] = fields_of(a.p)[i]);
        for (std::int64_t i = 0; i < m; i++)
            shade_word(fields_of(o)[n + i] = fields_of(b.p)[i]);
        return wp(o);
    }
    if (op == DOp::Add && ta)
        return throw_text<TypeError>(std::string("can only concatenate tuple (not \"") + any_tp_name(b) + "\") to tuple"), Word();
    // what a sequence is multiplied by, as CPython names it: the second where the first is a sequence
    auto other = [&] {
        const bool first = la || ta || is_bytes_w(a) || is_array_w(a) || any_type_name(a) == std::string_view("str");
        return indexed(first ? b : a);
    };
    if (op == DOp::Mul && (ta || tb)) {
        const Word t = ta ? a : b, n = indexed(ta ? b : a);
        if (raised())
            return Word();
        if (const AnyKind kn = any_kind(n); kn != A_INT && kn != A_BOOL) {   // (whose own __mul__ or __rmul__ was asked before)
            const Word by = other();
            return raised() ? Word() : (throw_text<TypeError>(std::string("can't multiply sequence by non-int of type '") + any_tp_name(by) + "'"), Word());
        }
        if (tuple_size(t.p) == 0 || (any_kind(n) == A_BOOL ? index_of(n) == 1 : any_Int(n) == Int(1)))
            return t;   // (as CPython's: no other tuple of the same items)
        const Word times = dyn_binary(DOp::Mul, wp(list_of_tuple(t.p)), n, inplace);
        if (raised())
            return Word();
        return tuple_of_list(times.p);
    }
    if (op == DOp::Mul && (la || lb)) {
        const Word l = la ? a : b, k = indexed(la ? b : a);
        if (raised())
            return Word();
        const AnyKind kk = any_kind(k);
        if (kk == A_INT || kk == A_BOOL) {
            list<Word> out_l;
            Object* src = any_list_of(l.p);
            const std::int64_t given = snakehead::dyn::index_sized(to_any(k), false), times = list_size(src) == 0 ? 0 : given;
            if (raised())
                return Word();
            if (src->type == &ListObject<Word>::gc_type)
                return wp((list_at<Word>(src) * Int(times)).object());
            if (times > 0 && list_size(src) > INT64_MAX / static_cast<std::int64_t>(sizeof(Word)) / times)
                return snakehead::raise_kind(snakehead::FaultKind::MemoryError, ""), Word();
            if (times > 0)   // (all of it asked for at once: what memory does not hold is a MemoryError now)
                static_cast<ListObject<Word>*>(out_l.object())->items.reserve(static_cast<std::size_t>(list_size(src) * times));
            for (std::int64_t t = 0; t < times; t++)
                list_each(src, [&](Word w) { out_l.append(w); });
            return wp(out_l.object());
        }
        const Word by = other();
        return raised() ? Word() : (throw_text<TypeError>(std::string("can't multiply sequence by non-int of type '") + any_tp_name(by) + "'"), Word());
    }
    auto text = [](Word w) { return is_bytes_w(w) || is_array_w(w) || (any_kind(w) == A_OBJ && w.p->type == &StrObject::gc_type); };
    if (op == DOp::Add && text(a) && !is_array_w(a))
        return snakehead::dyn::concat_error(x, y), Word();
    if (op == DOp::Mul) {   // "ab" * an object with __index__
        const bool first = text(a);
        if (first || text(b)) {
            const Word k = first ? b : a, times = indexed(k);
            if (raised())
                return Word();
            if (times.u == k.u)
                return throw_text<TypeError>(std::string("can't multiply sequence by non-int of type '") + any_tp_name(k) + "'"), Word();
            return dyn_binary(op, first ? a : times, first ? times : b, inplace);
        }
    }
    if (op == DOp::Or)
        if (const Descriptor* const t = snakehead::dyn::type_union(x, y); t != nullptr || raised())
            return raised() ? Word() : box_type(t);
    return snakehead::dyn::binary_error(op, x, y, inplace), Word();
}

constexpr const char* inplace_dunders[] = {"__iadd__", "__isub__", "__imul__", "__imatmul__", "__itruediv__", "__ifloordiv__", "__imod__",
                                          "__ipow__", "__ilshift__", "__irshift__", "__iand__", "__ior__", "__ixor__"};
// a op= b: a list, a set or a dict changed in place (another name of it sees the change), an
// object's __iadd__ and the rest, else a op b
Word dyn_inplace(DOp op, Word a, Word b)
{
    SNAKEHEAD_VM_DEFER(foreign(a) || foreign(b), defer(static_cast<DOp>(static_cast<int>(op) + static_cast<int>(DOp::IAdd)), {}, {a, b}))
    const bool list_a = any_kind(a) == A_OBJ && is_any_list(a.p);
    // (b's __radd__ or __rmul__ first: the number protocol comes before a list's or a bytearray's own += and *=, and before b's __index__)
    if (Word r; (list_a || is_field_list(a) || (is_bytes_w(a) && a.p->type != &BytesObject::gc_type)) && (op == DOp::Add || op == DOp::Mul) && dunder(b, op == DOp::Add ? "__radd__" : "__rmul__", &a, 1, &r))
        return r;
    if (list_a && op == DOp::Add) {   // extended by any iterable
        Word args[2] = {a, b};
        (void)dyn_callmethod(args, 2, "extend");
        return a;
    }
    if (is_field_list(a) && op == DOp::Add) {
        Word args[2] = {a, b};
        (void)dyn_callmethod(args, 2, "extend");
        return a;
    }
    if (is_field_list(a) && op == DOp::Mul)
        return (void)change_typed(a, [&](Word l) { return dyn_inplace(op, l, b); }), a;
    if (is_bytes_w(a)) {
        const Word with = op == DOp::Mul && (a.p->type != &BytesObject::gc_type || !has_method(b, "__rmul__")) ? indexed(b) : b;
        if (raised() || snakehead::dyn::bytes_inplace(op, to_any(a), to_any(with)))
            return a;
        if (op == DOp::Add && a.p->type != &BytesObject::gc_type)   // (its __radd__ was asked)
            return snakehead::dyn::concat_error(to_any(a), to_any(b)), Word();
    }
    if (is_array_w(a) && (op == DOp::Add ? !has_method(b, "__radd__") : op == DOp::Mul && !has_method(b, "__rmul__")))
        if (const Word by = op == DOp::Mul ? indexed(b) : b; raised() || snakehead::dyn::array_inplace(op, to_any(a), to_any(by)))
            return a;
    if (list_a && op == DOp::Mul && (any_kind(b) == A_INT || any_kind(b) == A_BOOL || has_method(b, "__index__"))) {
        SNAKEHEAD_VM_HOLD(a.p);
        const Word times = indexed(b);
        const Word r = raised() ? Word() : dyn_binary(op, a, times, true);   // (of an int: a list)
        if (raised())
            return Word();
        list_at<Word>(a.p).set_slice(nullptr, nullptr, Int(1), list_at<Word>(r.p));
        return a;
    }
    if (is_set(a) && !is_frozenset_object(a.p) && is_set(b)
        && (op == DOp::Or || op == DOp::And || op == DOp::Sub || op == DOp::Xor)) {
        Word args[2] = {a, b};
        (void)dyn_callmethod(args, 2, op == DOp::Or ? "update" : op == DOp::And ? "intersection_update"
                                      : op == DOp::Sub ? "difference_update" : "symmetric_difference_update");
        return a;
    }
    if (op == DOp::Or && is_dict_w(a)) {
        Word args[2] = {a, b};
        (void)dyn_callmethod(args, 2, "update");
        return a;
    }
    if (Word out; dunder(a, inplace_dunders[static_cast<int>(op)], &b, 1, &out))
        return out;
    return dyn_binary(op, a, b, true);
}


// a == b of two ranges, or of dict views (one may be a set): 1 or 0; -1 for others
int ranges_or_views_equal(Word a, Word b)
{
    if (is_range(a) && is_range(b))
        return ranges_equal(a.p, b.p) ? 1 : 0;
    return views(a, b) ? view_compare(DOp::Eq, a, b) : -1;
}

// Whether two objects are one to `is` by their value, as in PyPy: ints that are too large for a word, whose boxes come and go,
// and the empty tuple and bytes
bool same_value(Word a, Word b)
{
    if (any_kind(a) == A_INT)
        return any_kind(b) == A_INT && is_intbox(a) && is_intbox(b) && any_Int(a) == any_Int(b);
    if (any_kind(a) != A_OBJ || any_kind(b) != A_OBJ || a.p->type != b.p->type)
        return false;
    return is_tuple_object(a.p) ? tuple_size(a.p) == 0 && tuple_size(b.p) == 0 : a.p->type == &BytesObject::gc_type && bview(a).size == 0 && bview(b).size == 0;
}

#if SNAKEHEAD_VM_LOADING
// `is` of two objects in `snakehead test`, where a list that typed code has a copy of is one with it (dynamic.hpp, watch_lists)
bool same_watched(Word a, Word b)
{
#if SNAKEHEAD_VM_BORDER
    if (foreign(a) && foreign(b))
        return defer_truth(DOp::Is, {a, b});
#endif
    const auto list = [](Word w) -> const Object* {
        return is_field_list(w) ? identity_of_list(w.p) : is_list_object(w.p) ? w.p : nullptr;
    };
    if (const Object* const x = list(a); x != nullptr)
        return x == list(b);
    if (is_tuple_object(a.p) && is_tuple_object(b.p) && tuple_size(a.p) == tuple_size(b.p) && tuple_size(a.p) != 0)
        snakehead::loading::note_refused("`is` between two tuples, which typed code holds by value, so that they may be one object in CPython (compare them with ==)");
    return false;
}
#endif

bool dyn_compare(DOp op, Word a, Word b)
{
#if SNAKEHEAD_VM_BORDER
    if (op == DOp::Is || op == DOp::IsNot)   // (a list of the program's that typed code here took is the typed one)
        a = own_behind(a), b = own_behind(b);
#endif
    SNAKEHEAD_VM_DEFER((foreign(a) || foreign(b)) && op != DOp::Is && op != DOp::IsNot, defer_truth(op, {a, b}))
    if ((op == DOp::Is || op == DOp::IsNot) && is_field_list(a) != is_field_list(b)) {
        const Word typed = is_field_list(a) ? a : b, other = is_field_list(a) ? b : a;
        if (any_kind(other) == A_OBJ && other.p != nullptr && is_any_list(other.p))
            snakehead::dyn::check_same_list(other.p, ref_part(typed.p).of);
    }
    if (op == DOp::Is || op == DOp::IsNot) {
        const bool same = a.u == b.u || same_typebox(a, b) || same_value(a, b)
                          || (is_native_bound(a) && is_native_bound(b) && is_typebox(fields_of(static_cast<DynIter*>(a.p)->src.p)[0]) && any_equal(a, b))   // (C.m, a value of its own at each read)
                          || (is_field_list(a) && is_field_list(b) && ref_part(a.p).of == ref_part(b.p).of);
#if SNAKEHEAD_VM_BORDER
        if (!same && ((foreign(a) && foreign(b)) || foreign_dict(a) || foreign_dict(b)))   // (a dict that typed code took is one with the typed one)
            return defer_truth(op, {a, b});
#endif
#if SNAKEHEAD_VM_LOADING
        if (!same && snakehead::dyn::watching_lists && any_kind(a) == A_OBJ && any_kind(b) == A_OBJ && a.p != nullptr && b.p != nullptr) [[unlikely]]
            return same_watched(a, b) == (op == DOp::Is);
#endif
        return same == (op == DOp::Is);
    }
    if ((op == DOp::Eq || op == DOp::Ne) && a.u == b.u && is_set(a))   // s == s looks its elements up, as set_richcompare
        return set_issubset(a.p, b) == (op == DOp::Eq);
    if ((op == DOp::Eq || op == DOp::Ne) && a.u == b.u && is_dict_a(a))
        return (dicts_equal(a.p, b.p) > 0) == (op == DOp::Eq);
    snakehead::Any x = to_any(a), y = to_any(b);
    bool r = false;
    if (snakehead::dyn::compare(op, x, y, r))
        return r;
    if (op != DOp::Eq && op != DOp::Ne && views(a, b))   // (== is any_equal's, below)
        return view_compare(op, a, b);
    if (op != DOp::Is && op != DOp::IsNot) {   // (a NamedTuple and a tuple: as tuples, but for a method of its own)
        const Word s = as_tuple_w(a), t = raised() ? b : as_tuple_w(b);
        if (raised())
            return false;
        if ((s.u != a.u || t.u != b.u) && is_tuple_w(s) && is_tuple_w(t) && rich_compare(op, a, b) == -1)
            return dyn_compare(op, s, t);
    }
    const VClass* ca = script_class(a);
    const VClass* cb = script_class(b);
    if (const int asked = rich_compare(op, a, b); asked >= 0 || raised())
        return asked > 0 && !raised();
    else if (asked == -2 && (op == DOp::Eq || op == DOp::Ne))   // all declined: by identity
        return (a.u == b.u) == (op == DOp::Eq);
    if (op == DOp::Eq || op == DOp::Ne)
        return any_equal(a, b) == (op == DOp::Eq);
    if (any_kind(a) == A_OBJ && any_kind(b) == A_OBJ
        && ((is_list_object(a.p) && is_list_object(b.p)) || (is_tuple_object(a.p) && is_tuple_object(b.p))))
        return seq_compare(op, a.p, b.p);
    const VClass* ordered = ca != nullptr && ca == cb ? ca : nullptr;   // the class whose generated __lt__ it is, a base's too
    while (ordered != nullptr && !ordered->dataclass_order)
        ordered = ordered->base_vc;
    if (ordered != nullptr) {   // two of one class, its fields as tuples
        const snakehead::recursion_guard depth;
        if (!depth)
            return false;
        for (const std::uint32_t f : ordered->eq_fields) {
            const Word x1 = box_dynamic(field_value(a.p, f), ca->image, ca->field_types[f]);
            const Word y1 = raised() ? Word() : box_dynamic(field_value(b.p, f), cb->image, cb->field_types[f]);
            if (raised() || !any_same(x1, y1))
                return !raised() && dyn_compare(op, x1, y1);
        }
        return op == DOp::Le || op == DOp::Ge;
    }
    if (is_set(a) && is_set(b)) {   // subset and superset (CPython's set_richcompare)
        switch (op) {
        case DOp::Le: return set_issubset(a.p, b);
        case DOp::Ge: return set_issuperset(a.p, b);
        case DOp::Lt: return set_used(a.p) < set_used(b.p) && set_issubset(a.p, b);
        default: return set_used(a.p) > set_used(b.p) && set_issuperset(a.p, b);
        }
    }
    if (ca != nullptr && ca == cb && ca->dataclass_order) {   // (@dataclass(order=True): as tuples of its fields)
        for (const std::uint32_t f : ca->eq_fields) {
            const Word p = box_as(field_value(a.p, f), ca->image, ca->field_types[f]);
            const Word q = box_as(field_value(b.p, f), ca->image, ca->field_types[f]);
            if (!any_same(p, q))
                return !raised() && dyn_compare(op, p, q);
        }
        return op == DOp::Le || op == DOp::Ge;
    }
    return snakehead::dyn::compare_error(op, x, y), false;
}

Word dyn_getitem(Word v, Word key);
bool is_gen(Word w);
Word gen_send(GenObj* g, Word v);
Word dyn_iter(Word v, bool stepped);
bool enum_members(Word v, Word* out);
bool enum_find(Word members, Word x, Word* out);
Word dyn_callmethod_kw(Word* args, std::uint32_t n, std::string_view name, const Names& kws);
bool dyn_step(DynIter* it, Word* out);
void dyn_setitem(Word v, Word key, Word x);

Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n);

// What dynamic_array.cpp asks of this engine
constexpr snakehead::dyn::ArrayHost array_host{
    [](const snakehead::Any& a, bool (*f)(void*, const snakehead::Any&), void* with) {
        const Word v = from_any(a);
        const bool iterable = any_kind(v) == A_OBJ && !is_bound_method(v.p) && v.p->type != &fn_class_gctype() && !is_typebox(v)
                           && (script_class(v) == nullptr || has_method(v, "__iter__") || has_method(v, "__getitem__"));
        if (!iterable)
            return false;
        auto* it = static_cast<DynIter*>(dyn_iter(v, true).p);
        for (Word x; !raised() && dyn_step(it, &x);)
            if (raised() || !f(with, to_any(x)))
                break;
        return true;
    },
    [](const snakehead::Any& a) { return to_any(indexed(from_any(a))); },
    [](const snakehead::Any& a) {
        Word w = from_any(a);
        if (!has_method(w, "__float__") && !has_method(w, "__index__"))
            return a;
        return to_any(box_float(dyn_exec(DOp::Float, "", &w, 1).f));
    },
    [](const snakehead::Any& a, const snakehead::Any& b) { return any_eq(from_any(a), from_any(b)); }};

// A plain list of Anys, neither lent nor by reference, that has items: null for anything else
inline const ListObject<Word>* plain_items(Word v)
{
    if (any_kind(v) != A_OBJ || v.p->type != &ListObject<Word>::gc_type)
        return nullptr;
    const auto* o = static_cast<const ListObject<Word>*>(v.p);
    return o->items.size() == 0 ? nullptr : o;
}
// an int or a bool that a word of 64 bits holds
bool fits_word(Word w)
{
    if (any_kind(w) != A_INT || anyw::is_int48(w))
        return true;
    const Int i = any_Int(w);
    return i >= Int(INT64_MIN) && i <= Int(INT64_MAX);
}
// The sum of a list of 48-bit ints alone, or of floats alone (dynamic.cpp's sum_plain); false: nothing was done
bool sum_plain(Word of, Word start, Word& out)
{
    const auto* o = plain_items(of);
    if (o == nullptr)
        return false;
    const Word* p = o->items.begin();
    const Word* const end = p + o->items.size();
    if (anyw::is_int48(*p) && anyw::is_int48(start)) {
        std::int64_t t = static_cast<std::int64_t>(start.u << 16) >> 16;
        for (; p != end; ++p) {
            if (!anyw::is_int48(*p) || __builtin_add_overflow(t, static_cast<std::int64_t>(p->u << 16) >> 16, &t)) [[unlikely]]
                return false;
        }
        if (t < anyw::int_min || t > anyw::int_max)
            return false;
        out = box_int(Int(t));
        return true;
    }
    if (!anyw::is_float(*p) || !(anyw::is_float(start) || (anyw::is_int48(start) && (start.u & anyw::payload) == 0)))
        return false;
    snakehead::dyn::FloatSum floats;
    floats.high = anyw::is_float(start) ? any_float(start) : 0.0 + any_float(*p++);
    for (; p != end; ++p) {
        if (!anyw::is_float(*p)) [[unlikely]]
            return false;
        floats.add(any_float(*p));
    }
    out = box_float(floats.value());
    return true;
}
// The least (or the greatest) of a list of 48-bit ints alone, or of floats alone: the first of those that are equal
bool most_plain(Word of, bool least, Word& out)
{
    const auto* o = plain_items(of);
    if (o == nullptr)
        return false;
    const Word* p = o->items.begin();
    const Word* const end = p + o->items.size();
    Word best = *p;
    const auto walk = [&](auto fits, auto value) {
        for (; p != end; ++p) {
            if (!fits(*p)) [[unlikely]]
                return false;
            if (least ? value(*p) < value(best) : value(*p) > value(best))
                best = *p;
        }
        out = best;
        return true;
    };
    if (anyw::is_int48(best))
        return walk([](Word w) { return anyw::is_int48(w); }, [](Word w) { return static_cast<std::int64_t>(w.u << 16); });
    if (is_plain_str(best))
        return walk(is_plain_str, [](Word w) { return as_str(w).view(); });
    return anyw::is_float(best) && walk([](Word w) { return anyw::is_float(w); }, [](Word w) { return any_float(w); });
}

bool dyn_contains(Word c, Word x)
{
    SNAKEHEAD_VM_DEFER(foreign(c), defer_truth(DOp::Contains, {x, c}))
    Word item = x;
    if (is_bytes_w(c)) {   // (an error names what was given)
        if (const Word at = indexed(x); raised() || any_kind(at) == A_INT || any_kind(at) == A_BOOL)
            item = at;
    }
    if (any_kind(c) == A_OBJ && c.p->type == &StrObject::gc_type)
        (void)enum_prim(x, true, &item);   // (a StrEnum's member is a str)
    if (raised())
        return false;
    if (is_array_w(c))
        return snakehead::dyn::array_contains(to_any(c), to_any(x), array_host);
    const snakehead::Any cc = to_any(c), xx = to_any(item);
    bool r = false;
    if (snakehead::dyn::contains(cc, xx, r))
        return r;
    if (Word members, m; enum_members(c, &members)) {
        if (enum_find(members, x, &m))
            return true;
        Word asked[2] = {c, x};
        return !raised() && any_truth(dyn_callmethod_kw(asked, 2, "_contained_", {})) && !raised();
    }
    if (is_range(c)) {
        const auto* r = static_cast<const DynIter*>(c.p);
        if (any_kind(x) != A_INT && any_kind(x) != A_BOOL) {
            const Word l = dyn_aslist(c);
            if (raised())
                return false;
            return dyn_contains(l, x);
        }
        return snakehead::dyn::range_holds(any_kind(x) == A_INT ? any_Int(x) : Int(index_of(x)), r->index, r->step, range_len(r));
    }
    c = as_tuple_w(c);
    if (raised())
        return false;
    if (is_tuple_w(c)) {
        for (std::int64_t i = first_like(c.p, 0, x); i < tuple_size(c.p); i = first_like(c.p, i + 1, x))
            if (item_equal(fields_of(c.p)[i], x) || raised())
                return !raised();
        return false;
    }
    if (any_kind(c) == A_OBJ && is_list_object(c.p)) {
        Object* const l = any_list_of(c.p);
        for (std::int64_t i = first_like(l, 0, x); i < list_size(l); i = first_like(l, i + 1, x))
            if (item_equal(any_of_element(l, i), x) || raised())
                return !raised();
        return false;
    }
    if (is_dict_a(c))
        return dict_a(c).contains(AnyKey{x});
    if (is_set(c))
        return set_has(c.p, x);
    if (is_dview(c)) {   // a key; a value; a (key, value) pair
        const Word d = fields_of(c.p)[0];
        switch (dview_kind(c.p)) {
        case 0: return dyn_contains(d, x);
        case 1: return dyn_contains(dview_list(c.p), x);
        default:
            if (!is_tuple_w(x) || tuple_size(x.p) != 2)
                return false;
            if (is_dict_a(d)) {
                const Word* v = dict_a(d).find(AnyKey{fields_of(x.p)[0]});
                return v != nullptr && !raised() && any_same(*v, fields_of(x.p)[1]);
            }
            if (!dyn_contains(d, fields_of(x.p)[0]))
                return false;
            {
                const Word v = dyn_getitem(d, fields_of(x.p)[0]);
                return !raised() && any_same(v, fields_of(x.p)[1]);
            }
        }
    }
    if (any_kind(c) == A_OBJ && is_dict_s(c.p)) {
        if (any_kind(x) != A_OBJ || x.p->type != &StrObject::gc_type)
            return false;
        return dict<str, Word>::of_object(static_cast<VDictS*>(c.p)).contains(as_str(x));
    }
    if (is_gen(c) || is_dyniter(c)) {   // consumed up to the value
        auto* it = static_cast<DynIter*>(static_cast<Object*>(dyn_iter(c, true).p));
        if (raised())
            return false;
        for (Word v; dyn_step(it, &v);)
            if (item_equal(v, x) || raised())
                return !raised();
        return false;
    }
    Word out;
    if (dunder(c, "__contains__", &x, 1, &out))
        return !raised() && any_truth(out);
    if (has_method(c, "__iter__") || has_method(c, "__getitem__")) {
        const Word it = dyn_iter(c, true);
        return !raised() && dyn_contains(it, x);
    }
    return snakehead::dyn::not_container(cc), false;
}

// An Enum of dynamic code (stdlib/_enum.py) as a value: its __members__, the dict of its members by
// name, which the class's iteration, len(), `in`, C[name] and C(value) read
bool type_getattr(Word v, std::string_view name, Word* out);
Word default_word(const Func::Param& p, const Image* im);
bool try_getattr(Word v, std::string_view name, Word* out);
bool enum_members(Word v, Word* out)
{
    return any_kind(v) == A_OBJ && is_typebox(v) && type_getattr(v, "__members__", out) && is_dict_w(*out);
}
// (each once, under its own name: another name of one is an alias; a list too where a comparison raised)
Word enum_list(Word members)
{
    list<Word> out;
    Object* names = dyn_aslist(members).p;   // (of a dict: it raises nothing)
    for (std::int64_t i = 0; i < list_size(names); i++) {
        const Word name = any_of_element(names, i), m = dyn_getitem(members, name);
        if (Word own, at; !raised() && try_getattr(m, "_name_", &own) && !raised() && any_equal(own, name)   // (a Flag's of several bits: no part of the class)
                          && !(try_getattr(m, "_sort_order_", &at) && any_kind(at) == A_INT && any_Int(at) < 0))
            out.append(m);
        if (raised())
            break;
    }
    return wp(out.object());
}
// the member that is x or has the value x (true too with an exception pending)
bool enum_find(Word members, Word x, Word* out)
{
    Object* all = enum_list(members).p;
    for (std::int64_t i = 0; i < list_size(all); i++) {
        const Word m = any_of_element(all, i);
        if (Word value; (any_kind(x) == A_OBJ && x.p == m.p) || (try_getattr(m, "_value_", &value) && !raised() && item_equal(value, x))
            || raised()) {
            *out = m;
            return true;
        }
    }
    return raised();
}

Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n);

// What dynamic_bytes.cpp asks of this engine
constexpr snakehead::dyn::BytesHost bytes_host{
    [](const snakehead::Any& a, list<snakehead::Any>& out) {
        const Word v = from_any(a);
        const bool iterable = any_kind(v) == A_OBJ && !is_bound_method(v.p) && v.p->type != &fn_class_gctype() && !is_typebox(v)
                           && (script_class(v) == nullptr || has_method(v, "__iter__") || has_method(v, "__getitem__"));
        if (!iterable)
            return false;
        Object* l = dyn_aslist(v).p;
        for (std::int64_t i = 0; !raised() && i < list_size(l); i++)
            out.append(to_any(any_of_element(l, i)));
        return true;
    },
    [](const snakehead::Any& a) { return to_any(indexed(from_any(a))); },
    [](const snakehead::Any& a) { return any_truth(from_any(a)); },
    [](const snakehead::Any& a) {
        Word v = from_any(a);
        const AnyKind k = any_kind(v);
        if (k != A_INT && k != A_BOOL && k != A_FLOAT && !has_method(v, "__float__") && !has_method(v, "__index__"))
            return snakehead::Any();
        const Word r = dyn_exec(DOp::Float, "", &v, 1);
        return raised() ? snakehead::Any() : snakehead::Any::of_float(r.f);
    },
    [](const snakehead::Any& a, snakehead::Any& out) {
        Word v = from_any(a);
        if (script_class(v) == nullptr || !has_method(v, "__bytes__"))
            return false;
        const Word made = dyn_exec(DOp::CallMethod, "__bytes__", &v, 1);
        out = raised() ? snakehead::Any() : to_any(made);
        return true;
    }};

// Whether the built-in sequence v is indexed by an object, which may be a slice (stdlib/_dyn_slice.py)
inline bool takes_slice(Word v, Word key)
{
    return script_class(key) != nullptr && !is_dict_w(v) && (script_class(v) == nullptr || is_namedtuple_w(v));
}

Word dyn_getitem(Word v, Word key)
{
    if (takes_slice(v, key)) [[unlikely]]
        if (Word out; dunder(key, "_snk_get", &v, 1, &out))
            return out;
    SNAKEHEAD_VM_DEFER(foreign(v), defer(DOp::GetItem, {}, {v, key}))
    if (is_typebox(v)) {
        std::vector<snakehead::Any> args;
        if (is_tuple_w(key))
            for (std::int64_t i = 0; i < tuple_size(key.p); i++)
                args.push_back(to_any(fields_of(key.p)[i]));
        else
            args.push_back(to_any(key));
        if (const Descriptor* const t = snakehead::dyn::type_subscript(to_any(v), args); t != nullptr || raised())
            return raised() ? Word() : box_type(t);
    }
    if (Word members; enum_members(v, &members))
        return dyn_getitem(members, key);
    const bool of_program = script_class(v) != nullptr;
    const auto as_index = [&key] {   // (an error names what was given, a StrEnum's member by its class)
        if (const Word at = indexed(key); any_kind(at) == A_INT || any_kind(at) == A_BOOL)
            key = at;
    };
    if (!of_program && !is_dict_w(v))
        as_index();
    if (raised())
        return Word();
    SNAKEHEAD_VM_DEFER(foreign(v), defer(DOp::GetItem, {}, {v, key}))   // (the key's __index__ may have given it to the program)
    if (is_array_w(v)) {
        const snakehead::Any item = snakehead::dyn::array_getitem(to_any(v), to_any(key), array_host);
        return raised() ? Word() : from_any(item);
    }
    snakehead::Any vv = to_any(v), kk = to_any(key), r;
    if (snakehead::dyn::getitem(vv, kk, r))
        return from_any(r);
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        std::int64_t i = position_of(key);
        if (raised())
            return Word();
        const std::int64_t n = list_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return throw_text<IndexError>("list index out of range"), Word();
        return any_of_element(v.p, i);
    }
    if (is_range(v)) {
        const auto* r = static_cast<const DynIter*>(v.p);
        if (any_kind(key) != A_INT && any_kind(key) != A_BOOL)
            return throw_text<TypeError>(std::string("range indices must be integers or slices, not ") + any_tp_name(key)), Word();
        Int value;
        if (!snakehead::dyn::range_item(any_kind(key) == A_INT ? any_Int(key) : Int(index_of(key)), r->index, r->step, range_len(r), value))
            return throw_text<IndexError>("range object index out of range"), Word();
        return box_int(value);
    }
    if (of_program && is_namedtuple_w(v))
        as_index();
    v = as_tuple_w(v);
    if (raised())
        return Word();
    if (is_tuple_w(v)) {
        if (any_kind(key) != A_INT && any_kind(key) != A_BOOL)
            return throw_text<TypeError>(std::string("tuple indices must be integers or slices, not ") + any_tp_name(key)), Word();
        std::int64_t i = position_of(key);
        if (raised())
            return Word();
        const std::int64_t n = tuple_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return throw_text<IndexError>("tuple index out of range"), Word();
        return fields_of(v.p)[i];
    }
    if (is_dict_a(v))
        return dict_a(v)[AnyKey{key}];
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            return throw_key(key), Word();
        const Word x = dict<str, Word>::of_object(static_cast<VDictS*>(v.p))[as_str(key)];
        return raised() ? x : value_of_dict(v.p, x);
    }
    Word out;
    if (dunder(v, "__getitem__", &key, 1, &out))
        return out;
    return snakehead::dyn::not_subscriptable(vv), Word();
}

void dyn_setitem(Word v, Word key, Word x)
{
    if (takes_slice(v, key)) [[unlikely]]
        if (Word given[2] = {v, x}, out; dunder(key, "_snk_set", given, 2, &out))
            return;
    SNAKEHEAD_VM_DEFER(foreign(v), (void)defer(DOp::SetItem, {}, {v, key, x}))
    SNAKEHEAD_VM_HOLD(v.p);
    if (any_kind(v) == A_OBJ && is_any_list(v.p)) {
        key = indexed(key);
        std::int64_t i = raised() ? 0 : position_of(key);
        if (raised())
            return;
        auto l = list_at<Word>(v.p);
        const std::int64_t n = l.size().value();
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return throw_text<IndexError>("list assignment index out of range");
        l.set(Int(i), x);
        return;
    }
    if (is_field_list(v)) {
        key = indexed(key);
        std::int64_t i = raised() ? 0 : position_of(key);
        if (raised())
            return;
        const std::int64_t n = list_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return throw_text<IndexError>("list assignment index out of range");
        return put_item(v, i, x);
    }
    if (is_array_w(v))
        return snakehead::dyn::array_setitem(to_any(v), to_any(key), to_any(x), array_host);
    if (is_bytes_w(v)) {
        snakehead::dyn::bytes_setitem(to_any(v), to_any(key), to_any(x), bytes_host);
        return;
    }
    if (is_dict_a(v)) {
        set_dict_a(v.p, key, x);
        return;
    }
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            return throw_text<TypeError>(std::string("this dict takes str keys only, not ") + any_type_name(key) + ": typed code holds it as a dict[str, Any] (give typed code dict(...) of it)");
        const Word made = value_for_dict(v.p, x);
        if (!raised())
            dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).set(as_str(key), made);
        return;
    }
    Word rest[2] = {key, x}, out;
    if (dunder(v, "__setitem__", rest, 2, &out))
        return;
    return snakehead::dyn::no_item_assignment(to_any(v));
}

// d[key] += v, 0 where the dict d has no key (snakehead::dyn::bump)
void dyn_bump(Word d, Word key, Word v)
{
    SNAKEHEAD_VM_DEFER(foreign(d), snakehead::dyn::bump(to_any(d), to_any(key), to_any(v)))
    SNAKEHEAD_VM_HOLD(d.p);
    Word was = box_int(0);
    if (is_dict_a(d)) {
        if (const Word* const there = dict_a(d).find(AnyKey{key}); there != nullptr)
            was = *there;
    } else {
        Word args[3] = {d, key, was};
        was = dyn_callmethod(args, 3, "get");
    }
    if (raised())
        return;
    const Word sum = dyn_inplace(DOp::Add, was, v);
    if (!raised())
        dyn_setitem(d, key, sum);
}

// v[lo:hi:st] and its assignment and deletion: lists and strs, the bounds None or ints
snakehead::Bound slice_bound(Word w)
{
    const Word at = indexed(w);
    return raised() ? snakehead::Bound(nullptr) : snakehead::dyn::bound_of(to_any(at));
}
// (false: pending)
bool slice_bounds(Word from, Word to, snakehead::Bound& lo, snakehead::Bound& hi)
{
    lo = slice_bound(from);
    if (!raised())
        hi = slice_bound(to);
    return !raised();
}

Int slice_step(Word w)
{
    const Int st(any_kind(w) == A_NONE ? 1 : slice_bound(w).value);
    if (raised())
        return Int(0);
    if (st.value() == 0)
        return throw_text<ValueError>("slice step cannot be zero"), Int(0);
    return st;
}

// (whether v takes keys that are no index: a dict, an object with the method)
bool takes_keys(Word v, const char* method)
{
    return is_dict_a(v) || (any_kind(v) == A_OBJ && is_dict_s(v.p)) || has_method(v, method);
}

// xs[lo:hi:st] and xs[lo:hi:st] = ys of lists of Anys, each bound None or an int of 48 bits (x: xs, lo, hi, st and ys): nothing to
// ask, neither what they are nor for an __index__. false, having done nothing, for the general path
bool dyn_slice_fast(DOp op, const Word* x, Word* out)
{
    const auto plain = [](Word w) { return any_kind(w) == A_OBJ && w.p->type == &ListObject<Word>::gc_type; };
    if (!plain(x[0]) || (op == DOp::SetSlice && !plain(x[4])))
        return false;
    SNAKEHEAD_VM_DEFER(foreign(x[0]) || (op == DOp::SetSlice && foreign(x[4])), false)
    snakehead::Bound at[3] = {nullptr, nullptr, nullptr};
    for (int i = 0; i < 3; i++) {
        if (x[1 + i].u == 0)
            continue;
        if (!anyw::is_int48(x[1 + i]))
            return false;
        at[i] = Int(static_cast<std::int64_t>(x[1 + i].u << 16) >> 16);
    }
    if (at[2].given && at[2].value == 0)
        return false;
    const Int step(at[2].given ? at[2].value : 1);
    SNAKEHEAD_VM_HOLD(x[0].p);
    if (op == DOp::GetSlice) {
        *out = wp(list_at<Word>(x[0].p).slice_stepped(at[0], at[1], step).object());
    } else {
        list_at<Word>(x[0].p).set_slice(at[0], at[1], step, list_at<Word>(x[4].p));
        out->u = 0;
    }
    return true;
}

Word dyn_getslice(Word v, Word lo, Word hi, Word st)
{
    SNAKEHEAD_VM_DEFER(foreign(v), defer(DOp::GetSlice, {}, {v, lo, hi, st}))
    SNAKEHEAD_VM_HOLD(v.p);
    if (Word text; enum_prim(v, true, &text))
        return dyn_getslice(text, lo, hi, st);   // (a StrEnum's member's is its str's)
    if (v.p == nullptr)   // (before a bound is looked at)
        return throw_text<TypeError>("'NoneType' object is not subscriptable"), Word();
    // (what has no slices says so before its bounds are looked at)
    if (any_kind(v) != A_OBJ || (v.p->type != &StrObject::gc_type && !is_bytes_w(v) && !is_array_w(v) && !is_list_object(v.p) && !is_tuple_w(v) && !is_namedtuple_w(v) && !is_range(v)))
        return snakehead::dyn::no_slice(to_any(v), snakehead::dyn::SliceUse::Get, takes_keys(v, "__getitem__")), Word();
    const Int step = slice_step(st);
    if (raised())
        return Word();
    snakehead::Bound a(nullptr), b(nullptr);
    if (!slice_bounds(lo, hi, a, b))
        return Word();
    if (v.p->type == &StrObject::gc_type)
        return of_str(as_str(v).slice(a, b, step));
    if (is_bytes_w(v))
        return from_any(snakehead::dyn::bytes_slice(to_any(v), a, b, step));
    if (is_array_w(v))
        return from_any(snakehead::dyn::array_slice(to_any(v), a, b, step));
    if (is_field_list(v)) {   // (its items as Anys, those of the slice alone)
        Object* const part = typed_part(v.p, a, b, step);
        return raised() ? Word() : wp(part);
    }
    if (any_kind(v) == A_OBJ && is_list_object(v.p))
        return visit_list(v.p, [&](auto l) { return wp(l.slice(a, b, step).object()); });
    v = as_tuple_w(v);
    if (raised())
        return Word();
    if (is_tuple_w(v)) {
        const list<Word> part = list_at<Word>(list_of_tuple(v.p)).slice(a, b, step);
        return step == 1 && part.size().value() == tuple_size(v.p) ? v : tuple_of_list(part.object());   // (all of it: itself, as CPython's)
    }
    if (is_range(v)) {
        const auto* r = static_cast<const DynIter*>(v.p);
        std::int64_t at[3];
        if (!snakehead::dyn::range_slice_of(r->index, r->step, range_len(r), a, b, step, at))
            return throw_text<OverflowError>(snakehead::dyn::range_past_64), Word();
        DynIter* out = new_dyniter_of(range_class, "range", wp(nullptr), DI_RANGE, at[0]);
        out->stop = at[1];
        out->step = at[2];
        return wp(out);
    }
    return snakehead::dyn::no_slice(to_any(v), snakehead::dyn::SliceUse::Get, takes_keys(v, "__getitem__")), Word();
}

void dyn_setslice(Word v, Word lo, Word hi, Word st, Word x)
{
    SNAKEHEAD_VM_DEFER(foreign(v), (void)defer(DOp::SetSlice, {}, {v, lo, hi, st, x}))
    SNAKEHEAD_VM_HOLD(v.p);
    if (any_kind(v) == A_OBJ && is_any_list(v.p)) {
        const Int step = slice_step(st);
        if (raised())
            return;
        snakehead::Bound a(nullptr), b(nullptr);
        if (!slice_bounds(lo, hi, a, b))
            return;
        Object* items = dyn_aslist(x, snakehead::dyn::no_slice_items).p;   // any iterable, as CPython takes it
        if (raised())
            return;
        list_at<Word>(v.p).set_slice(a, b, step, list_at<Word>(items));
        return;
    }
    if (is_field_list(v)) {
        const Int step = slice_step(st);
        if (raised())
            return;
        snakehead::Bound a(nullptr), b(nullptr);
        if (!slice_bounds(lo, hi, a, b))
            return;
        const Word items = dyn_aslist(x, snakehead::dyn::no_slice_items);
        if (!raised())
            splice_typed(v, a, b, step, list_at<Word>(items.p));
        return;
    }
    if ((is_bytes_w(v) && v.p->type != &BytesObject::gc_type) || is_array_w(v)) {
        const Int step = slice_step(st);
        if (raised())
            return;
        if (snakehead::Bound a(nullptr), b(nullptr); slice_bounds(lo, hi, a, b))
            is_array_w(v) ? snakehead::dyn::array_setslice(to_any(v), a, b, step, to_any(x))
                          : snakehead::dyn::bytes_setslice(to_any(v), a, b, step, to_any(x), bytes_host);
        return;
    }
    return snakehead::dyn::no_slice(to_any(v), snakehead::dyn::SliceUse::Set, takes_keys(v, "__setitem__"));
}

void dyn_delitem(Word v, Word key)
{
    if (takes_slice(v, key)) [[unlikely]]
        if (Word out; dunder(key, "_snk_del", &v, 1, &out))
            return;
    SNAKEHEAD_VM_DEFER(foreign(v), (void)defer(DOp::DelItem, {}, {v, key}))
    SNAKEHEAD_VM_HOLD(v.p);
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        key = indexed(key);
        std::int64_t i = raised() ? 0 : position_of(key);
        if (raised())
            return;
        const std::int64_t n = list_size(v.p);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return throw_text<IndexError>("list assignment index out of range");
        if (is_field_list(v))
            erase_typed(v, snakehead::Bound(Int(i)), snakehead::Bound(Int(i + 1)), Int(1));
        else
            visit_list(v.p, [&](auto l) { l.erase(Int(i)); });
        return;
    }
    if (is_dict_a(v)) {
        auto& table = static_cast<VDictA*>(v.p)->table;
        if (const Place p = place_of(table, key); p.at >= 0)
            table.remove_at(p.at);
        else
            dict_a(v).erase(AnyKey{key});   // (not pop(), which hashes no key of an empty dict)
        return;
    }
    if (any_kind(v) == A_OBJ && is_dict_s(v.p)) {
        if (any_kind(key) != A_OBJ || key.p->type != &StrObject::gc_type)
            return throw_key(key);
        dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).pop(as_str(key));
        return;
    }
    if (is_array_w(v))
        return snakehead::dyn::array_delitem(to_any(v), to_any(key), array_host);
    if (is_bytes_w(v)) {
        snakehead::dyn::bytes_delitem(to_any(v), to_any(key), bytes_host);
        return;
    }
    Word out;
    if (dunder(v, "__delitem__", &key, 1, &out))
        return;
    const std::string name = any_tp_name(v);
    return throw_text<TypeError>("'" + name + "' object " + snakehead::dyn::no_item_deletion(name, any_kind(key) == A_INT || any_kind(key) == A_BOOL));
}

void dyn_delslice(Word v, Word lo, Word hi, Word st)
{
    SNAKEHEAD_VM_DEFER(foreign(v), (void)defer(DOp::DelSlice, {}, {v, lo, hi, st}))
    SNAKEHEAD_VM_HOLD(v.p);
    if (any_kind(v) == A_OBJ && is_list_object(v.p)) {
        const Int step = slice_step(st);
        if (raised())
            return;
        snakehead::Bound a(nullptr), b(nullptr);
        if (!slice_bounds(lo, hi, a, b))
            return;
        if (is_field_list(v))
            erase_typed(v, a, b, step);
        else
            visit_list(v.p, [&](auto l) { l.erase_slice(a, b, step); });
        return;
    }
    if ((is_bytes_w(v) && v.p->type != &BytesObject::gc_type) || is_array_w(v)) {
        const Int step = slice_step(st);
        if (raised())
            return;
        if (snakehead::Bound a(nullptr), b(nullptr); slice_bounds(lo, hi, a, b))
            is_array_w(v) ? snakehead::dyn::array_delslice(to_any(v), a, b, step) : snakehead::dyn::bytes_delslice(to_any(v), a, b, step);
        return;
    }
    return snakehead::dyn::no_slice(to_any(v), snakehead::dyn::SliceUse::Del, takes_keys(v, "__delitem__"));
}

std::int64_t dyn_len(Word v)
{
    SNAKEHEAD_VM_DEFER(foreign(v), defer_len(v))
    if (anyw::is_ref(v)) {   // what most values are, by their type alone
        if (v.p->type == &ListObject<Word>::gc_type)
            return static_cast<std::int64_t>(static_cast<ListObject<Word>*>(v.p)->items.size());
        if (v.p->type == &StrObject::gc_type)
            return as_str(v).size().value();
        if (is_a_dict(v.p))
            return static_cast<VDictA*>(v.p)->table.used;
        if (is_typed_ref(v.p))
            return list_size(v.p);
    }
    if (Word members; enum_members(v, &members))
        return list_size(enum_list(members).p);
    snakehead::Any vv = to_any(v), r;
    if (snakehead::dyn::unary(DOp::Len, vv, r))
        return raised() ? 0 : r.int_value().value();
    if (any_kind(v) == A_OBJ && is_list_object(v.p))
        return list_size(v.p);
    v = as_tuple_w(v);
    if (raised())
        return 0;
    if (is_tuple_w(v))
        return tuple_size(v.p);
    if (is_range(v))
        return snakehead::dyn::range_len_of(range_len(static_cast<const DynIter*>(v.p)));
    if (any_kind(v) == A_OBJ && is_dict_s(v.p))
        return dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).size().value();
    if (is_dict_a(v))
        return dict_a(v).size().value();
    if (is_set(v))
        return set_used(v.p);
    if (is_dview(v))
        return dyn_len(fields_of(v.p)[0]);
    Word out;
    if (dunder(v, "__len__", nullptr, 0, &out))
        return raised() ? 0 : len_of(out);
    return throw_text<TypeError>(std::string("object of type '") + any_tp_name(v) + "' has no len()"), 0;
}

std::string_view const_name(const Image* im, std::uint32_t name)
{
    return name == 0 ? std::string_view() : as_str(im->consts[name - 1]).view();
}

// a class attribute of dynamic code (class C: x = 1), of c or a base: the module global
// mod._dyncls_C$_x the compiler made of it, by its place among the globals (which only grow), or -1
// A variable without a value yet (Dynamic.class_attrs) is passed over: the class above is asked. (passed: whether one was,
// so that the answer may be another later. own: c's own alone, with a value or without.)
inline bool not_given(Word w) { return w.u == UNBOUND; }
int class_attr_place(const VClass* c, std::string_view name, bool* passed = nullptr, bool own = false)
{
    while (c != nullptr) {
        const std::size_t dot = module_end(c);
        if (dot != std::string::npos) {
            const std::string g = c->link.substr(0, dot) + "._dyncls_" + c->link.substr(dot + 1) + "$_" + std::string(name);
            for (std::size_t i = linker.globals.size(); i-- > 0;)
                if (linker.globals[i].first == g) {
                    if (own || !not_given(*linker.globals[i].second))
                        return static_cast<int>(i);
                    if (passed != nullptr)
                        *passed = true;
                    break;
                }
        }
        if (own)
            return -1;
        c = base_of(c);
    }
    return -1;
}

// The class c's own class attribute is what its objects see before a base's method of the name, and so is a field
std::string attrs_prefix(const VClass* k)   // of the globals that are k's own class attributes (empty: it has none)
{
    const std::size_t dot = module_end(k);
    return dot == std::string::npos ? std::string() : k->link.substr(0, dot) + "._dyncls_" + k->link.substr(dot + 1) + "$_";
}
// Whether one of them hides a method, for any name: asked once for a class
bool hidden_methods(const VClass* c)
{
    if (const std::int8_t known = snakehead::load(c->covers); known >= 0) [[likely]]
        return known != 0;
    bool any = false;
    for (std::size_t i = 0; i < c->fields.size() && !any; i++)
        any = find_method(c, c->fields[i]) != nullptr;
    for (const VClass* k = c; k != nullptr && !any; k = base_of(k))
        if (const VClass* const b = base_of(k); b != nullptr)
            if (const std::string prefix = attrs_prefix(k); !prefix.empty())
                for (const auto& [g, at] : linker.globals)
                    any = any || (g.starts_with(prefix) && find_method(b, std::string_view(g).substr(prefix.size())) != nullptr);
    snakehead::store(c->covers, static_cast<std::int8_t>(any ? 1 : 0));
    return any;
}
// c's method of the name, but null where a class attribute of a class before the method's hides it
const Func* seen_method(const VClass* c, std::string_view name)
{
    if (!hidden_methods(c)) [[likely]]
        return find_method(c, name);
    for (const VClass* k = c; k != nullptr; k = base_of(k)) {
        for (const auto& [n, f] : k->methods)
            if (n == name)
                return f;
        if (const std::string prefix = attrs_prefix(k); !prefix.empty())
            for (const auto& [g, at] : linker.globals)
                if (g.size() == prefix.size() + name.size() && g.starts_with(prefix) && g.ends_with(name) && !not_given(*at))
                    return nullptr;
    }
    return nullptr;
}

VClass* pickled_class(Word type);
Word* class_attr(const VClass* c, std::string_view name)
{
    const int i = class_attr_place(c, name);
    return i < 0 ? nullptr : linker.globals[static_cast<std::size_t>(i)].second;
}

// Whether a class attribute's value is a function that an object of the class has as its method, as CPython's
// function.__get__ makes it: one that Python code defines, not a built-in (size = len)
bool binds(Word x)
{
    if (any_kind(x) != A_OBJ || x.p == nullptr || x.p->type != &fn_class_gctype())
        return false;
    const auto* f = static_cast<const FnObj*>(x.p);
    return f->self_ == nullptr && !f->fn->name.starts_with("_dyn_builtins.");
}
// what o.name gives of its class's attribute x
Word of_class(Word o, Word x)
{
    if (!binds(x)) [[likely]]
        return x;
    const Word object = o, func = x;
    SNAKEHEAD_VM_HOLD(object.p);
    SNAKEHEAD_VM_HOLD(func.p);
    auto* const f = static_cast<FnObj*>(func.p);
    FnObj* const b = new_fn(f->fn, object.p, f->ncap);
    for (std::uint32_t i = 0; i < f->ncap; i++)
        b->caps()[i] = f->caps()[i];
    b->wraps = f->wraps;
    b->of = f;
    b->loose = f->fn->nparams == 0 || (!f->fn->params.empty() && f->fn->params[0].kind > 1)
               || f->fn->ptypes.size() == 0 || f->fn->ptypes[0] == 0 || !f->fn->image->types[f->fn->ptypes[0] - 1].any_value();
    return wp(b);
}

Object* extra_attrs(Object* o)
{
    const VClass* c = class_of(o);
    const int a = field_of(c, "<attrs>");
    return a < 0 ? nullptr : fields_of(o)[a].p;
}

Word* class_attr_of(Object* o, std::string_view name) { return class_attr(class_of(o), name); }

// the attributes an object of dynamic code was given after __init__ (its "<attrs>" field, a dict
// once one is set): the one named, or null
Word* extra_attr(const VClass* c, Object* o, std::string_view name)
{
    const int a = c->attrs_slot;
    if (a < 0 || fields_of(o)[a].p == nullptr)
        return nullptr;
    return dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(o)[a].p)).find(str(name));
}

// whether a class's member is a property (the members table's kind 5)
bool is_property(const VClass* c, std::string_view name)
{
    for (const auto& [m, k] : c->members)
        if (m == name)
            return k == 5;
    return false;
}

// the method o.name(...) calls: null for a property, whose getter gives what is called
const Func* called_method(const VClass* c, std::string_view name)
{
    const Func* f = hidden_methods(c) && field_of(c, name) >= 0 ? nullptr : seen_method(c, name);
    return f != nullptr && is_property(c, name) ? nullptr : f;
}

// The object's own attribute that a call of its method `name` finds first, or null
Word* own_attr(const VClass* c, Object* o, std::string_view name)
{
    return snakehead::load(c->hides) ? extra_attr(c, o, name) : nullptr;
}

// the hidden class method that gives the class attribute `name` for objects of c (Check.const_getter:
// "$get", a depth, "_" and the name): the nearest class's that binds it, or null
const Func* class_value(const VClass* c, std::string_view name)
{
    while (c != nullptr) {
        for (const auto& [n, f] : c->methods) {
            const std::string_view m(n);
            if (!m.starts_with("$get"))
                continue;
            const std::size_t k = m.find_first_not_of("0123456789", 4);
            if (k != std::string_view::npos && k > 4 && m[k] == '_' && m.substr(k + 1) == name)
                return f;
        }
        c = base_of(c);
    }
    return nullptr;
}

// v.name where it exists (getattr with a default, hasattr): an object's field, method or class
// attribute, or a method of a str, list or dict; true too with an exception pending (try_getattr)
// a type object's attribute (T.__name__ of a type in an Any)
// a NamedTuple class's _fields
Word field_names(const VClass* c)
{
    Object* t = new_tuple(static_cast<std::uint32_t>(c->eq_fields.size()), TREF_ANY);
    for (std::size_t i = 0; i < c->eq_fields.size(); i++)
        shade_word(fields_of(t)[i] = of_str(str(c->fields[c->eq_fields[i]])));
    return wp(t);
}
// What the class of a dataclass itself has of a field or an InitVar: its default, which the image gives as a constant, or
// as the __init__ whose parameter has it
bool class_default(const VClass* c, std::string_view name, Word* out)
{
    if (!c->slots)   // (with __slots__ a class has a descriptor there)
        for (const auto& [m, kind] : c->members)
            if (kind == 3 && m == name) {
                for (const auto& [n, value] : c->member_values)
                    if (n == name && value.second != 0xffffffff) {
                        *out = box_dynamic(value.first, c->image, value.second);
                        return true;
                    }
                    else if (n == name && value.first.p != nullptr)
                        if (const Func* const init = find_named(linker.funcs, as_str_text(value.first)); init != nullptr)
                            for (const Func::Param& p : init->params)
                                if (p.name == name && p.dflt != 0 && p.dflt != 7 && p.dflt != 8) {
                                    *out = default_word(p, init->image);
                                    return true;
                                }
                *out = wp(nullptr);
                return throw_refused<snakehead::NotImplementedError>("reading '" + std::string(name) + "' of the class '" + short_name(c) + "' is not supported by Snakehead yet"), true;
            }
    return false;
}
// Of a typed class with __slots__: that name, and on the class the descriptor of each slot, which CPython has there
bool refused_slot([[maybe_unused]] const VClass* c, [[maybe_unused]] std::string_view name, [[maybe_unused]] bool type)
{
#if SNAKEHEAD_VM_LOADING
    if (type || name == "__slots__")
        for (const auto& [m, k] : c->members)
            if (k == 8 && m == name)
                return throw_refused<TypeError>("'" + std::string(name) + "' of the class '" + short_name(c) + "', which has __slots__, is not supported by Snakehead yet"), true;
#endif
    return false;
}
Word dyn_callmethod_kw(Word* args, std::uint32_t n, std::string_view name, const Names& kws);
#if SNAKEHEAD_VM_BORDER && SNAKEHEAD_VM_LOADING
bool theirs_type_attr(const Derived* k, Word v, std::string_view name, Word* out);   // (derived.inc)
#endif
#if SNAKEHEAD_VM_LOADING
Word* own_form_attr(const Descriptor* d, std::string_view name);   // (derived.inc)
#endif
bool type_getattr(Word v, std::string_view name, Word* out)
{
    const Descriptor* d = reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p);
#if SNAKEHEAD_VM_LOADING
    if (name.starts_with("_snk_")) [[unlikely]]
        if (const Word* const slot = own_form_attr(d, name); slot != nullptr)
            return *out = *slot, true;
#endif
    if (name == "__name__" || name == "__qualname__") {
        *out = of_str(name == "__name__" ? snakehead::type_attr_name(d) : snakehead::type_attr_qualname(d));
        return true;
    }
    if (name == "__module__") {
        *out = of_str(snakehead::type_attr_module(d));
        return true;
    }
    for (auto& [n, c] : linker.classes)   // a class attribute
        if (c->descp == d) {
            if (Word* slot = class_attr(c, name)) {
                *out = *slot;
                return true;
            }
            if (const Func* f = class_value(c, name)) {   // a typed class's (its getter does not look at the object)
                Word self = wp(nullptr);
                const Word r = call_function(f, &self, 1);
                *out = raised() || f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
                return true;
            }
            if (c->namedtuple && field_of(c, name) >= 0) {   // (a descriptor there, whatever its default is)
                *out = wp(nullptr);
                return throw_refused<snakehead::NotImplementedError>("reading '" + std::string(name) + "' of the class '" + short_name(c) + "' is not supported by Snakehead yet"), true;
            }
            if (class_default(c, name, out))
                return true;
            // C.x of a descriptor (compiler/ocaml/src/syntax/descriptors.ml)
            if (Word* slot = is_property(c, name) ? class_attr(c, "_snk_descr_" + std::string(name)) : nullptr) {
                Word asked[3] = {*slot, wp(nullptr), v}, get;
                *out = *slot;
                if (try_getattr(asked[0], "_snk_descr_get", &get))
                    *out = dyn_callmethod_kw(asked, 3, "_snk_descr_get", {});
                return true;
            }
#if SNAKEHEAD_VM_LOADING
            if (refused_slot(c, name, true))
                return *out = wp(nullptr), true;
            if (is_property(c, name))
                snakehead::loading::note_refused("the property object '" + std::string(name) + "' of the class '" + std::string(snakehead::type_attr_name(d).view()) + "'");
#endif
            if (c->namedtuple && (name == "_fields" || name == "_make")) {
                *out = name == "_fields" ? field_names(c) : new_native_bound(v, name);
                return true;
            }
            if (find_method(c, name) != nullptr && !is_property(c, name) && !name.starts_with("$")) {   // C.m: a function of an object of C
                *out = new_native_bound(v, name);
                return true;
            }
#if SNAKEHEAD_VM_BORDER && SNAKEHEAD_VM_LOADING
            if (c->derived != nullptr && theirs_type_attr(c->derived, v, name, out))
                return true;
#endif
        }
    // a built-in type's method (str.upper): called with the value as its first argument
    if (const char* n = snakehead::type_short_name(d); snakehead::dyn::builtin_type(n) == d && snakehead::dyn::has_builtin_method(n, name)) {
        *out = new_native_bound(v, name);
        return true;
    }
    return false;
}

// The method that C.name of a class of the program is; null: C is no such class, or it has none
const Func* method_of_type(Word type, std::string_view name)
{
    if (is_typebox(type))
        for (const auto& [n, c] : linker.classes)
            if (c->descp == reinterpret_cast<const Descriptor*>(fields_of(type.p)[0].p))
                return find_method(c, name);
    return nullptr;
}

// The type of a function's value: a method's bound to its object and a function's have one kind of object, as have len and str.join.
// nullptr: another value
const Descriptor* function_type(Word w)
{
    if (any_kind(w) != A_OBJ)
        return nullptr;
    if (is_bound_method(w.p))
        return snakehead::dyn::builtin_type("method");
    if (w.p->type == &fn_class_gctype() && static_cast<const FnObj*>(w.p)->fn->name.starts_with("_dyn_builtins."))
        return snakehead::dyn::builtin_type("builtin_function_or_method");
    if (!is_native_bound(w))
        return nullptr;
    const Word* const bound = fields_of(static_cast<const DynIter*>(w.p)->src.p);
    if (is_typebox(bound[0]))
        for (const auto& [n, c] : linker.classes)
            if (c->descp == reinterpret_cast<const Descriptor*>(fields_of(bound[0].p)[0].p) && find_method(c, as_str(bound[1]).view()) != nullptr)
                return snakehead::dyn::builtin_type(std::any_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 6 && m.first == as_str(bound[1]).view(); }) ? "method" : "function");
    return snakehead::dyn::builtin_type("builtin_function_or_method");
}

bool native_bound_text(Word w, std::string* out)
{
    if (!is_native_bound(w))
        return false;
    const Word* const bound = fields_of(static_cast<const DynIter*>(w.p)->src.p);
    if (const Func* const f = method_of_type(bound[0], as_str(bound[1]).view()))   // (C.m of a class of the program is a function)
        return *out = "<function " + std::string(f->qualname) + " at " + snakehead::detail::address_text(f) + ">", true;
    *out = snakehead::dyn::native_method_text(to_any(bound[0]), as_str(bound[1]).view());
    return true;
}

// The attributes that the program gave its functions (function_dicts in runtime/src/dynamic.cpp)
Word function_key(Word f)
{
    const auto method = [&](const Descriptor* type, std::string_view name) {
        for (const Descriptor* d = type; d != nullptr; d = d->base)
            for (const auto& [n, c] : linker.classes)
                if (c->descp == d && std::any_of(c->methods.begin(), c->methods.end(), [&](const auto& m) { return m.first == name; }))
                    return new_native_bound(box_type(d), name);
        return wp(nullptr);
    };
    if (is_bound(f)) {
        const FnObj* const b = static_cast<const FnObj*>(f.p);
        if (b->of != nullptr)
            return wp(b->of);
        const std::string_view n = b->fn->qualname;
        return method(script_class(wp(b->self_)) == nullptr ? nullptr : script_class(wp(b->self_))->descp, n.substr(n.rfind('.') + 1));   // (npos + 1: all of it)
    }
    if (is_native_bound(f)) {
        const Word* const bound = fields_of(static_cast<DynIter*>(f.p)->src.p);
        return is_typebox(bound[0]) ? method(reinterpret_cast<const Descriptor*>(fields_of(bound[0].p)[0].p), as_str(bound[1]).view()) : wp(nullptr);
    }
    return any_kind(f) == A_OBJ && f.p->type == &fn_class_gctype() && function_type(f) == nullptr ? f : wp(nullptr);
}
Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n);
Word dyn_builtin(std::string_view name, Word* x, std::uint32_t n);
Word function_dict(Word f, bool make)
{
    if (function_dicts.p == nullptr && !make)
        return wp(nullptr);
    const Word key = function_key(f);
    if (key.p == nullptr)
        return key;
    if (function_dicts.p == nullptr)
        shade_word(function_dicts = dyn_builtin("dict", nullptr, 0));
    if (dyn_contains(function_dicts, key))
        return dyn_getitem(function_dicts, key);
    if (!make)
        return wp(nullptr);
    const Word own = dyn_builtin("dict", nullptr, 0);
    dyn_setitem(function_dicts, key, own);
    return own;
}
// f.name = x: false for what is no function of the program's
bool function_setattr(Word f, std::string_view name, Word x)
{
    if (is_bound(f) || function_key(f).p == nullptr)
        return false;
    if ((name == "__name__" || name == "__qualname__") && !(any_kind(x) == A_OBJ && x.p->type == &StrObject::gc_type))
        return throw_text<TypeError>(std::string(name) + " must be set to a string object"), true;
    // (what a function of CPython's has beside its __dict__, and what the making of a class asks of one; any other name is the program's own)
    static constexpr std::string_view special[] = {"__annotate__", "__annotations__", "__builtins__", "__class__", "__closure__", "__code__", "__defaults__", "__dict__", "__globals__",
                                                   "__isabstractmethod__", "__kwdefaults__", "__set_name__", "__type_params__"};
    if (std::find(std::begin(special), std::end(special), name) != std::end(special))
        return throw_refused<TypeError>("setting the " + std::string(name) + " of a function is not supported in dynamic code yet"), true;
    dyn_setitem(function_dict(f, true), of_str(str(name)), x);
    return true;
}

// a function value's __name__ and __qualname__
Word dyn_getattr(Word v, std::string_view name);
bool function_attr(Word v, std::string_view name, Word* out)
{
    if (function_dicts.p != nullptr && any_kind(v) == A_OBJ && (v.p->type == &fn_class_gctype() || is_native_bound(v)))
        if (const Word own = function_dict(v, false); own.p != nullptr && dyn_contains(own, of_str(str(name))))
            return *out = dyn_getitem(own, of_str(str(name))), true;
    if (any_kind(v) == A_OBJ && v.p->type == &fn_class_gctype() && static_cast<FnObj*>(v.p)->wraps != nullptr
        && (name == "__name__" || name == "__qualname__" || name == "__wrapped__" || name == "__doc__")) {
        const Word of = wp(static_cast<FnObj*>(v.p)->wraps);
        *out = name == "__wrapped__" ? of : dyn_getattr(of, name);
        return true;
    }
    if (is_bound(v) && (name == "__self__" || name == "__func__"))
        return *out = name == "__self__" ? wp(static_cast<const FnObj*>(v.p)->self_) : function_key(v), true;
    if (name != "__name__" && name != "__qualname__")
        return false;
    if (is_native_bound(v)) {
        const Word* const bound = fields_of(static_cast<DynIter*>(v.p)->src.p);
        if (const Func* const f = name == "__qualname__" ? method_of_type(bound[0], as_str(bound[1]).view()) : nullptr)
            return *out = of_str(str(f->qualname)), true;
        *out = name == "__name__" ? bound[1] : of_str(str(snakehead::dyn::native_method_qualname(to_any(bound[0]), as_str(bound[1]).view())));
        return true;
    }
    if (any_kind(v) != A_OBJ || v.p->type != &fn_class_gctype())
        return false;
    std::string_view n(static_cast<FnObj*>(v.p)->fn->qualname);
    if (name == "__name__" && n.rfind('.') != std::string_view::npos)
        n = n.substr(n.rfind('.') + 1);
    *out = of_str(str(n));
    return true;
}

Word gen_throw(GenObj* g, BaseException* e);
Word gen_close(GenObj* g);
// an exception's own attributes (snakehead::dyn::exception_attr)
bool exception_attr(Word v, std::string_view name, Word* out)
{
    snakehead::Any r;
    if (any_kind(v) != A_OBJ || !is_instance(v.p, &BaseException::descriptor))
        return false;
    if (name == "add_note" || name == "with_traceback") {
        *out = new_native_bound(v, name);
        return true;
    }
    if (name == "__notes__") {
        if (static_cast<BaseException*>(v.p)->notes_ == nullptr)
            return false;
        *out = notes_of(static_cast<BaseException*>(v.p));
        return true;
    }
    if (!snakehead::dyn::exception_attr(v.p, name, r))
        return false;
    *out = from_any(r);
    return true;
}

// v.name by the __getattr__ of v's class, asked for what an object does not have
bool asked_getattr(Word v, std::string_view name, Word* out)
{
    if (!has_method(v, "__getattr__") || name.starts_with("_snk_"))   // (a name of ours)
        return false;
    Word asked = of_str(str(name));
    return dunder(v, "__getattr__", &asked, 1, out);
}

bool range_attr(Word v, std::string_view name, Word* out)
{
    if (!is_range(v) || (name != "start" && name != "stop" && name != "step"))
        return false;
    const auto* const r = static_cast<const DynIter*>(v.p);
    *out = box_int(name == "start" ? r->index : name == "stop" ? r->stop : r->step);
    return true;
}

bool try_getattr(Word v, std::string_view name, Word* out)
{
    if (range_attr(v, name, out))
        return true;
#if SNAKEHEAD_VM_LOADING
    if (is_module(v))
        return module_getattr(v, name, out);
#endif
    if (is_typebox(v))
        return type_getattr(v, name, out);
    if (const VClass* c = script_class(v)) {
        const int i = field_of(c, name);
        // (a field not set: the class's attribute of that name, if it has one)
        if (Word w; i >= 0 && read_field(v.p, static_cast<std::uint32_t>(i), &w)) {
            *out = box_field(w, c->image, c->field_types[static_cast<std::size_t>(i)]);
            return true;
        }
        if (const Func* f = class_value(c, name)) {
            Word self = v;
            const Word r = call_function(f, &self, 1);
            if (raised())
                return true;
            *out = f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
            return true;
        }
        if (c->namedtuple && name == "_fields") {
            *out = field_names(c);
            return true;
        }
        if (Word* x = extra_attr(c, v.p, name)) {
            *out = *x;
            return true;
        }
        if (const Func* f = seen_method(c, name)) {
            if (is_property(c, name)) {
                // a property: its getter runs; an AttributeError it raises is pending, "not there" to who has a default
                Word self = v;
                const Word r = call_function(f, &self, 1);
                if (raised()) {
                    if (!snakehead::raised_is<snakehead::AttributeError>() || !has_method(v, "__getattr__"))
                        return true;
                    snakehead::take_raised();
                    return asked_getattr(v, name, out);
                }
                *out = f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
                return true;
            }
            *out = wp(new_fn(f, v.p, 0));
            return true;
        }
        if (Word* slot = class_attr(c, name)) {
            *out = of_class(v, *slot);
            return true;
        }
        if (c->namedtuple && snakehead::dyn::is_namedtuple_method(name)) {
            *out = new_native_bound(v, name);
            return true;
        }
        return exception_attr(v, name, out) || asked_getattr(v, name, out);
    }
    if (exception_attr(v, name, out) || function_attr(v, name, out))
        return true;
    if (snakehead::Any r; snakehead::dyn::number_attr(to_any(v), name, r)) {
        *out = from_any(r);
        return true;
    }
    if (script_class(v) == nullptr && snakehead::dyn::has_builtin_method(any_type_name(v), name)) {
        *out = new_native_bound(v, name);
        return true;
    }
    return false;
}

// An Enum member's _value_, for the runtime (snakehead::dyn::enum_prim)
bool enum_value_read(const snakehead::Any& a, snakehead::Any& out)
{
#if SNAKEHEAD_VM_BORDER
    if (foreign(wp(a.object())))   // (a member of a class compiled to C++)
        return snakehead::dyn::own_member_value(a, out);
#endif
    Word v;
    if (!try_getattr(from_any(a), "_value_", &v))
        return false;
    out = to_any(v);
    return true;
}

bool enum_prim(Word w, bool text, Word* out)
{
    snakehead::Any x;
#if SNAKEHEAD_VM_BORDER
    const bool other = foreign(w);
#else
    const bool other = false;
#endif
    if ((script_class(w) == nullptr && !other) || !snakehead::dyn::enum_prim(to_any(w), text, x))
        return false;
    *out = from_any(x);
    return true;
}

// dir(v): v's attributes by name, sorted, as CPython's dir() has them (what the VM does not build
// yet of a built-in type's too). methods: a method's name with "(" after it, for completion.
std::vector<std::string> attribute_names(Word v, bool methods)
{
#if SNAKEHEAD_VM_LOADING
    if (is_module(v))
        return module_names(v);
#endif
    struct Name {
        std::string text;
        bool method;
    };
    std::vector<Name> names;
    auto add = [&](std::string_view text, bool method) { names.push_back({std::string(text), method}); };
    auto words = [&](std::string_view s, bool method) {
        for (std::size_t i = 0; i < s.size();) {
            const std::size_t j = std::min(s.find(' ', i), s.size());
            if (j > i)
                add(s.substr(i, j - i), method);
            i = j + 1;
        }
    };
    auto of_builtin = [&](std::string_view type) {
        words(snakehead::dyn::builtin_names(type), true);
        for (Name& n : names)   // (its values)
            for (const char* value : {"__doc__", "__class__", "real", "imag", "numerator", "denominator", "start", "stop", "step", "mapping"})
                if (n.text == value)
                    n.method = false;
    };
    auto of_class = [&](const VClass* c) {
        of_builtin("object");
        words("__dict__ __firstlineno__ __module__ __static_attributes__ __weakref__", false);
        const Descriptor* base = c->descp;
        while (c != nullptr) {
            for (const auto& [name, f] : c->methods)
                if (!name.empty() && name[0] != '$' && name.find('@') == std::string_view::npos)
                    add(name, !is_property(c, name));
            for (const auto& [name, kind] : c->members)
                if (!name.empty() && name[0] != '$' && kind != 9)
                    add(name, kind == 1);
            const std::size_t dot = module_end(c);
            const std::string prefix = c->link.substr(0, dot + 1) + "_dyncls_" + c->link.substr(dot + 1) + "$_";
            for (const auto& [name, slot] : linker.globals)
                if (name.starts_with(prefix) && !std::string_view(name).substr(prefix.size()).starts_with("_snk_"))
                    add(std::string_view(name).substr(prefix.size()), false);
            base = c->descp->base;
            c = base != nullptr && base->type != nullptr && base->type->trace == trace_vobj ? reinterpret_cast<const VClass*>(base->type) : nullptr;
        }
        if (base != nullptr && is_subtype(base, &BaseException::descriptor)) {
            words("__setstate__ add_note with_traceback", true);
            words("__cause__ __context__ __dict__ __suppress_context__ __traceback__ args", false);
        }
    };
    if (is_typebox(v)) {
        const Descriptor* d = reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p);
        const VClass* of = nullptr;
        for (const auto& [n, c] : linker.classes)
            if (c->descp == d)
                of = c;
        if (of != nullptr)
            of_class(of);
        else
            of_builtin(snakehead::type_short_name(d));
    } else if (const VClass* c = script_class(v)) {
        of_class(c);
        for (std::size_t i = 0; i < c->fields.size(); i++)
            if (Word w; !c->fields[i].empty() && c->fields[i][0] != '<' && !c->fields[i].starts_with("_snk_") && read_field(v.p, static_cast<std::uint32_t>(i), &w))
                add(c->fields[i], false);
        if (const int a = field_of(c, "<attrs>"); a >= 0 && fields_of(v.p)[a].p != nullptr)
            for (const str& k : dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(v.p)[a].p)).keys())
                add(k.view(), false);
    } else if (any_kind(v) == A_OBJ && v.p->type == &fn_class_gctype()) {
        of_builtin("object");
        words("__call__ __get__", true);
        if (is_bound(v))
            words("__func__ __self__", false);
        else
            words("__annotate__ __annotations__ __builtins__ __closure__ __code__ __defaults__ __dict__ __globals__ "
                  "__kwdefaults__ __module__ __name__ __qualname__ __type_params__", false);
    } else if (any_kind(v) == A_OBJ && v.p->type == &gen_class_gctype()) {
        of_builtin("object");
        words("__class_getitem__ __del__ __iter__ __next__ close send throw", true);
        words("__name__ __qualname__ gi_code gi_frame gi_running gi_suspended gi_yieldfrom", false);
    } else if (any_kind(v) == A_OBJ && is_instance(v.p, &BaseException::descriptor)) {
        of_builtin("object");
        words("__setstate__ add_note with_traceback", true);
        words("__cause__ __context__ __dict__ __suppress_context__ __traceback__ args", false);
    } else {
        of_builtin(any_type_name(v));
    }
    // (a name of both kinds, a field over a method, is a value)
    std::sort(names.begin(), names.end(), [](const Name& x, const Name& y) { return x.text != y.text ? x.text < y.text : x.method < y.method; });
    std::vector<std::string> out;
    for (std::size_t i = 0; i < names.size(); i++)
        if (i == 0 || names[i].text != names[i - 1].text)
            out.push_back(methods && names[i].method ? names[i].text + "(" : names[i].text);
    return out;
}

Word dyn_getattr(Word v, std::string_view name);
// v itself, for a call v.m(...) whose arguments do something: CPython's AttributeError where v has no m, raised before they run
Word method_there(Word v, std::string_view name)
{
    if (const VClass* const c = script_class(v)) {
        if (seen_method(c, name) != nullptr)
            return v;
    } else if (!is_typebox(v)) {
#if SNAKEHEAD_VM_LOADING
        const bool module = is_module(v);
#else
        constexpr bool module = false;
#endif
        if (!module && (name.starts_with("__") || snakehead::dyn::has_builtin_method(any_type_name(v), name) || snakehead::dyn::builtin_attribute(to_any(v), name)))
            return v;
    }
    (void)dyn_getattr(v, name);
    return raised() ? Word() : v;
}
Word dyn_getattr(Word v, std::string_view name)
{
    SNAKEHEAD_VM_DEFER(foreign(v), defer(DOp::GetAttr, name, {v}))
#if SNAKEHEAD_VM_LOADING
    if (is_module(v)) {
        Word out;
        out.u = 0;
        if (!module_getattr(v, name, &out))
            no_module_attribute(v, name);
        return raised() ? Word() : out;
    }
#endif
    if (is_typebox(v)) {
        Word w;
        if (type_getattr(v, name, &w))
            return w;
        snakehead::dyn::note_absent(to_any(v), name);
        return throw_text<AttributeError>("type object '" + std::string(snakehead::type_attr_name(reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p)).view())
                                   + "' has no attribute '" + std::string(name) + "'"), Word();
    }
    if (const VClass* c = script_class(v)) {
        const int i = field_of(c, name);
        if (Word w; i >= 0 && read_field(v.p, static_cast<std::uint32_t>(i), &w))
            return box_field(w, c->image, c->field_types[static_cast<std::size_t>(i)]);
        if (const Func* f = class_value(c, name)) {
            Word self = v;
            const Word r = call_function(f, &self, 1);
            if (raised())
                return Word();
            return f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
        }
        if (c->namedtuple && name == "_fields")
            return field_names(c);
        if (Word* x = extra_attr(c, v.p, name))
            return *x;
        if (const Func* f = seen_method(c, name)) {
            if (is_property(c, name)) {   // a property: its getter's value
                Word self = v;
                const Word r = call_function(f, &self, 1);
                if (raised()) {
                    if (Word w; snakehead::raised_is<snakehead::AttributeError>() && has_method(v, "__getattr__")) {
                        snakehead::take_raised();
                        return asked_getattr(v, name, &w) && !raised() ? w : Word();
                    }
                    return Word();
                }
                return f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
            }
            return wp(new_fn(f, v.p, 0));
        }
        if (Word* slot = class_attr(c, name))
            return of_class(v, *slot);
        if (refused_slot(c, name, false))
            return Word();
#if SNAKEHEAD_VM_LOADING
        if (const Func* f = find_method(c, "_snk_getattr")) {   // (stdlib/snakehead_test/pytest.py, pytest.mark's)
            Word args[2] = {v, of_str(str(name))};
            const Word r = call_function(f, args, 2);
            return raised() || f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
        }
#endif
        if (c->namedtuple && snakehead::dyn::is_namedtuple_method(name))
            return new_native_bound(v, name);
    }
    if (Word w; script_class(v) != nullptr && !exception_attr(v, name, &w) && asked_getattr(v, name, &w))
        return raised() ? Word() : w;
    if (Word w; range_attr(v, name, &w))
        return w;
    if (Word w; exception_attr(v, name, &w) || function_attr(v, name, &w))
        return w;
    if (snakehead::Any r; snakehead::dyn::number_attr(to_any(v), name, r))
        return from_any(r);
    if (snakehead::dyn::has_builtin_method(any_type_name(v), name))
        return new_native_bound(v, name);
    return snakehead::dyn::attribute_error(to_any(v), name), Word();
}

snakehead::Any shared_any(Word w);
// (put: of an object being made, as object.__setattr__: a frozen one's too)
// delattr(v, name): a property's deleter, or an attribute that v holds beside its fields. The compiler gives an attribute
// that its module deletes no field (Semantic.Dynamic.deleted).
void delete_attribute(Word v, const std::string& name)
{
    if (const VClass* c = script_class(v)) {
        if (const Func* f = find_method(c, "_snk_del_" + name); f != nullptr) {
            Word a[1] = {v};
            (void)call_function(f, a, 1);
            return;
        }
        if (const int a = c->attrs_slot; a >= 0 && fields_of(v.p)[a].p != nullptr)
            if (const auto own = dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(v.p)[a].p)); own.contains(str(name)))
                return own.erase(str(name));
        if (c->frozen)
            return throw_text<FrozenInstanceError>("cannot delete field '" + name + "'");
        if (field_of(c, name) >= 0)
            return throw_refused<TypeError>("deleting '" + name + "' of a '" + short_name(c) + "', which is set in another module or has a hint, is not supported in dynamic code yet");
        if (is_property(c, name))
            return throw_text<AttributeError>("property '" + name + "' of '" + short_name(c) + "' object has no deleter");
    } else if (const Word own = any_kind(v) == A_OBJ ? function_dict(v, false) : wp(nullptr); own.p != nullptr) {
        if (Word at[2] = {own, of_str(str(name))}; dyn_contains(own, at[1]))
            return (void)dyn_exec(DOp::DelItem, "", at, 2);
    } else if (snakehead::dyn::of_built_in_type(any_type_name(v)))
        return snakehead::dyn::attribute_store_error(to_any(v), name);   // (CPython's words for both)
    else if (is_typebox(v) || any_kind(v) == A_OBJ)
        return throw_refused<TypeError>("deleting an attribute of a '" + std::string(any_type_name(v)) + "' is not supported in dynamic code yet");
    return throw_text<AttributeError>("'" + std::string(any_type_name(v)) + "' object has no attribute '" + name + "'");
}

void dyn_setattr(Word v, std::string_view name, Word x, bool put = false)
{
    SNAKEHEAD_VM_DEFER(foreign(v), (void)defer(DOp::SetAttr, name, {v, x}))
    if (const VClass* c = script_class(v); any_kind(v) == A_OBJ && is_instance(v.p, &BaseException::descriptor) && (c == nullptr || (field_of(c, name) < 0 && find_method(c, name) == nullptr && class_attr(c, name) == nullptr))) {
        const snakehead::Any items = name == "args" ? shared_any(dyn_aslist(x)) : snakehead::Any();
        if (raised() || snakehead::dyn::set_exception_attr(v.p, name, to_any(x), items))
            return;
    }
#if SNAKEHEAD_VM_LOADING
    if (is_module(v))
        return module_setattr(v, name, x);
#endif
    if (any_kind(v) == A_OBJ && (v.p->type == &fn_class_gctype() || is_native_bound(v)) && function_setattr(v, name, x))
        return;
    if (is_typebox(v)) {   // C.n = x: C's own variable, and that of its copies
        const Descriptor* const own = reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p);
        bool there = false;
        const auto is_member = [&](const VClass* c) {   // (of an Enum: what its __members__ have)
            const int all = name == "__members__" ? -1 : class_attr_place(c, "__members__", nullptr, true);
            const Word made = all < 0 ? wp(nullptr) : *linker.globals[static_cast<std::size_t>(all)].second;
            return any_kind(made) == A_OBJ && made.p != nullptr && dyn_contains(made, of_str(str(name)));
        };
        for (const Descriptor* d = own; d != nullptr; d = snakehead::dyn::next_copy(own, d == own ? nullptr : d))
            for (auto& [n, c] : linker.classes)
                if (c->descp == d)
                    if (const int g = class_attr_place(c, name, nullptr, true); g >= 0) {
                        if (find_method(c, "_snk_compute_" + std::string(name)) != nullptr)
                            return snakehead::dyn::over_cached(d, name);
                        Word* const slot = linker.globals[static_cast<std::size_t>(g)].second;
                        if (std::ranges::find(linker.members, slot) != linker.members.end() || is_member(c))
                            return snakehead::dyn::over_member(name);
                        *slot = x;
                        shade_word(x);
                        there = true;
                    }
        if (there)
            return;
    }
    if (const VClass* c = script_class(v)) {
        if (!put && c->namedtuple)
            return snakehead::dyn::namedtuple_set_error(short_name(c), name, field_of(c, name) >= 0, has_method(v, name));
        if (c->frozen && !put)
            return throw_text<FrozenInstanceError>("cannot assign to field '" + std::string(name) + "'");
        const int i = field_of(c, name);
        if (i >= 0) {
            const std::string where = "field '" + std::string(name) + "' of '" + short_name(c) + "'";
            const std::uint32_t t = c->field_types[static_cast<std::size_t>(i)];
            Word made;
            if (const TypeDesc& d = c->image->types[t]; d.tag == T_ANY && !d.items.empty()) {
                if (!as_member(x, c->image, t, &made) && !raised())
                    throw_text<TypeError>(where + " takes no " + any_type_name(x) + " of these items (typed code holds it, whose hint gives their types)");
            } else {
                made = dyn_convert(x, c->image, t, where.c_str(), Given::Keep);
            }
            if (raised())
                return;
            shade_word(fields_of(v.p)[i] = made);
            record_set(v.p, static_cast<std::uint32_t>(i));
            return;
        }
        if (is_property(c, name) && seen_method(c, name) != nullptr) {   // (not one that a class attribute hides)
            // (its setter: a hidden method, Hir.setter_prefix)
            const Func* f = find_method(c, "$set_" + std::string(name));
            if (f == nullptr)
                return snakehead::dyn::no_setter(to_any(v), name);
            Lent lent(f);
            Word a[2] = {v, f->ptypes[1] == 0 ? x : lent.convert(x, 1)};
            if (!snakehead::raised())
                (void)call_function(f, a, 2);
            return;
        }
        if (const int a = c->attrs_slot; a >= 0) {   // a new attribute (CPython's instance dict)
            if (fields_of(v.p)[a].p == nullptr) {
                dict<str, Word> d;
                d.object()->type = dict_variant<str, v_refs>();   // (its values Anys)
                shade_word(fields_of(v.p)[a] = wp(d.object()));
            }
            dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(v.p)[a].p)).set(str(name), x);
            if (!snakehead::load(c->hides) && called_method(c, name) != nullptr) {
                snakehead::store(c->hides, true);
#if SNAKEHEAD_VM_JIT
                jit::hides(c);
#endif
            }
            return;
        }
    }
    if (const VClass* c = script_class(v); c != nullptr && !put) {
        if (c->namedtuple)
            return throw_text<AttributeError>("'" + short_name(c) + "' object has no attribute '" + std::string(name) + "' and no __dict__ for setting new attributes");
        if (c->frozen)
            return throw_text<snakehead::FrozenInstanceError>("cannot assign to field '" + std::string(name) + "'");
        if (c->slots)
            return snakehead::dyn::namedtuple_set_error(short_name(c), name, false, has_method(v, name) || class_attr(c, name) != nullptr);
    }
#if SNAKEHEAD_VM_LOADING
    if (is_typebox(v))   // a class's own variable, that the program sets too; a base's stays
        for (const auto& [n, c] : linker.classes) {
            const std::size_t dot = c->descp == reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p) ? module_end(c) : std::string::npos;
            if (dot == std::string::npos)
                continue;
            if (std::none_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 7 && m.first == name; }))
                break;
            Word* const slot = find_named(linker.globals, c->link.substr(0, dot) + ".$class_" + c->link.substr(dot + 1) + "$_" + std::string(name));
            const Func* const f = class_value(c, name);
            if (slot == nullptr || f == nullptr || f->rtype == 0)
                break;
            if (const Word made = dyn_convert(x, f->image, f->rtype - 1, nullptr, Given::Keep); !raised())
                shade_word(*slot = made);
            return;
        }
    if (is_typebox(v) || script_class(v) != nullptr || (any_kind(v) == A_OBJ && v.p != nullptr && v.p->type == &fn_class_gctype()))   // (CPython's takes it, but where the class has __slots__)
        snakehead::loading::note_refused("setting the attribute '" + std::string(name) + "' of a '" + any_type_name(v) + "', which keeps its attributes in fixed places");
#endif
    if (is_typebox(v))
        return throw_text<TypeError>("setting the attribute '" + std::string(name) + "' of the class '"
                                     + std::string(snakehead::type_attr_name(reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p)).view()) + "' is not supported by Snakehead yet");
    if (is_bound(v))
        return throw_text<AttributeError>("'method' object has no attribute '" + std::string(name) + "' and no __dict__ for setting new attributes");
    return snakehead::dyn::attribute_store_error(to_any(v), name);
}


// a bool as the int it is
Word raw_int(Word w) { return any_kind(w) == A_BOOL ? box_int(w.u == anyw::true_ ? 1 : 0) : w; }

void no_method(Word v, std::string_view name)
{
    return snakehead::dyn::attribute_error(to_any(v), name);
}

// v.name(args...) of dynamic code; args[0] is v
void dyn_sort(Object* xs, Word key, bool reverse);
Word dyn_unpack(Word v, std::string_view count);

// v.name(args...): spec is the method's name, then "/" and the keyword arguments' names when
// there are any (their values last in args)
// What an instruction that reads a name learnt of the last class it met: the field (FieldEntry)
// or the method and how to call it (MethodEntry, direct_flags). A table of them by instruction
// and class where the VM keeps caches (SNAKEHEAD_VM_CACHES), or one of a quickened
// instruction's own (QSlot, SNAKEHEAD_VM_QUICKEN); else none, and the name is looked up each
// time.
#if SNAKEHEAD_VM_CACHES
template <class E>
struct Keyed {
    const std::uint32_t* at;
    E e;
};
template <class E>
Keyed<E> keyed_entries[256];
template <class E>
inline Keyed<E>& keyed_entry(const std::uint32_t* at, const VClass* c)
{
    return keyed_entries<E>[(reinterpret_cast<std::uintptr_t>(at) / sizeof(std::uint32_t) ^ reinterpret_cast<std::uintptr_t>(c) / 8) % 256];
}
#endif
template <class E>
[[gnu::noinline]] E* entry_at([[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] const VClass* c)
{
#if SNAKEHEAD_VM_CACHES
    Keyed<E>& k = keyed_entry<E>(at, c);
    if (k.at != at) {
        k.at = at;
        k.e = E{};
    }
    return &k.e;
#else
    return nullptr;
#endif
}

// How a field of the type t becomes an Any where that takes no more than its word: an int 1, a bool 2, a float 3, one that is the
// word itself 4 (jit/abi.hpp's Boxes); 0: box_field knows
std::uint8_t field_boxes(const Image* im, std::uint32_t t)
{
    const TypeDesc* d = &im->types[t];
    if (d->tag == T_OPT) {
        d = &im->types[d->a];
        return d->tag == T_STR || d->tag == T_CLASS ? 4 : 0;
    }
    return d->tag == T_INT ? 1 : d->tag == T_BOOL ? 2 : d->tag == T_FLOAT ? 3 : d->tag == T_STR || d->tag == T_CLASS || (d->tag == T_ANY && d->items.empty() && d->a != 5) ? 4 : 0;
}

// The Any v as the word of the type t, where its kind alone says that it is one: what dyn_convert gives for a number of that very kind, a
// str, None for a T | None, and an object of the class or of a subclass. false: dyn_convert's (another number, an error)
bool plain_word(const Image* im, std::uint32_t t, Word v, Word* out)
{
    const TypeDesc* d = &im->types[t];
    *out = v;
    if (d->tag == T_OPT) {
        d = &im->types[d->a];
        if (d->tag != T_STR && d->tag != T_CLASS)
            return false;
        if (v.u == 0)
            return true;
    }
    switch (d->tag) {
    case T_ANY: return d->items.empty() && d->a == 0;
    case T_INT: *out = wi(static_cast<std::int64_t>(v.u << 16) >> 16); return anyw::is_int48(v);
    case T_FLOAT:
        if (!anyw::is_float(v))
            return false;
        *out = wf(any_float(v));
        return true;
    case T_BOOL: *out = wi(v.u == anyw::true_ ? 1 : 0); return (v.u & ~std::uint64_t{1}) == 6;
    case T_STR: return anyw::is_ref(v) && v.p->type == &StrObject::gc_type;
    case T_CLASS: return script_class(v) != nullptr && is_instance(v.p, im->classrefs[d->a].desc);
    default: return false;
    }
}

// o.name and o.name = v of a script class's field from dynamic code, done in the loop (a field
// of type Any stored as it is); false for the general path (dyn_getattr, dyn_setattr). The
// field is found through e (null: by name). A property's function is run here too, whatever it raises then
// pending: *ran says so, as e may be another place's after it. (runs: false where none may be, then the general path's too)
SNAKEHEAD_VM_HOT bool dyn_attr_fast(DOp op, Word* x, std::string_view name, FieldEntry* e, Word* out, bool* ran = nullptr, bool runs = true)
{
    const VClass* c = script_class(x[0]);
    if (c == nullptr)
        return false;
    if (op == DOp::SetAttr && (c->frozen || c->namedtuple))
        return false;   // (dyn_setattr's error)
    int i;
    if (e != nullptr && e->c == c) {
        i = e->i;
    } else {
        i = field_of(c, name);
        // (no field nor method: a class attribute, as -2 less its place)
        if (i < 0 && c->set_slot < 0 && e != nullptr && op == DOp::GetAttr && class_value(c, name) == nullptr && find_method(c, name) == nullptr) {
            bool passed = false;
            const int g = class_attr_place(c, name, &passed);
            if (passed)   // (another answer later: asked each time)
                return false;
            if (g >= 0)
                i = -2 - g;
        }
        if (e != nullptr) {
            *e = FieldEntry{c, i};
            if (i == -1 && !c->namedtuple && (op == DOp::SetAttr || class_value(c, name) == nullptr) && is_property(c, name)) {
                bool passed = false;
                if (class_attr_place(c, name, &passed) < 0 && !passed && seen_method(c, name) != nullptr && !has_method(x[0], "__getattr__"))
                    e->runs = op == DOp::GetAttr ? seen_method(c, name) : find_method(c, "$set_" + std::string(name));
            }
            const auto offset = [&](int k) { return static_cast<std::int32_t>(reinterpret_cast<const char*>(fields_of(x[0].p) + k) - reinterpret_cast<const char*>(x[0].p)); };
            if (i >= 0 && c->image != nullptr && static_cast<std::size_t>(i) < c->field_types.size()) {
                const std::uint32_t t = c->field_types[static_cast<std::size_t>(i)];
                e->how = field_boxes(c->image, t);
                if (c->set_slot < 0 && e->how == 4 && (op == DOp::GetAttr || c->image->types[t].tag == T_ANY))
                    e->at = offset(i);
            } else if (i <= -2 && op == DOp::GetAttr) {
                e->global = linker.globals[static_cast<std::size_t>(-2 - i)].second;
                e->own = c->attrs_slot < 0 ? -1 : offset(c->attrs_slot);
            }
        }
    }
    if (e != nullptr && e->runs != nullptr) {
        if (!runs)
            return false;
        const Func* const f = e->runs;
        if (ran != nullptr)
            *ran = true;
        if (op == DOp::GetAttr) {
            Word self = x[0];
            const Word r = call_function(f, &self, 1);
            if (!raised())   // (what the register holds stays where it raised)
                *out = f->rtype == 0 ? wp(nullptr) : box_dynamic(r, f->image, f->rtype - 1);
            return true;
        }
        Lent lent(f);
        Word a[2] = {x[0], f->ptypes[1] == 0 ? x[1] : lent.convert(x[1], 1)};
        if (!raised())
            (void)call_function(f, a, 2);
        if (!raised())
            out->u = 0;
        return true;
    }
    // (a field that is not set, and where one is written for the first time: read_field, record_set)
    if (c->set_slot >= 0 && (i < 0 || !field_is_set(x[0].p, static_cast<std::uint32_t>(i))))
        return false;
    // (an object given one of its own keeps it among its attributes)
    if (i <= -2 && op == DOp::GetAttr && (c->attrs_slot < 0 || fields_of(x[0].p)[c->attrs_slot].p == nullptr)) {
        *out = of_class(x[0], *linker.globals[static_cast<std::size_t>(-2 - i)].second);
        return true;
    }
    if (i < 0 || c->image == nullptr || static_cast<std::size_t>(i) >= c->field_types.size())
        return false;
    const std::uint32_t t = c->field_types[static_cast<std::size_t>(i)];
    if (op == DOp::GetAttr) {
        const Word w = fields_of(x[0].p)[i];
        const TypeDesc& d = c->image->types[t];
        *out = d.tag == T_INT ? box_int(iv(w)) : d.tag == T_FLOAT ? box_float(w.f)
             : d.tag == T_STR || (d.tag == T_ANY && d.items.empty() && d.a != 5) ? w : box_field(w, c->image, t);
        return true;
    }
    Word w;
    if (!plain_word(c->image, t, x[1], &w))
        return false;
    shade_word(fields_of(x[0].p)[i] = w);
    out->u = 0;
    return true;
}

// x[i] of a list or a tuple by an int of 48 bits within its bounds, and of a dict by such an int or a str, done
// in the loop; false for the general path (dyn_getitem: a negative index past the start, a big int, an error)
// What is done most with a typed list that an Any holds by reference, of ints, floats, strs or objects: an item read or stored, one appended,
// and taken from its end. False: nothing is done, and the general way does it or says what is wrong. (A list with a mark of its own is not one
// here: changing_typed)
inline Object* plain_ref(Object* o)
{
    if (items_locked)
        return nullptr;
    Object* const own = ref_part(o).of;
    return own->type == ref_part(o).own || is_taken(own) ? own : nullptr;
}
template <class T>
inline bool index_in(Object* of, Word key, std::int64_t* at)
{
    if (!anyw::is_int48(key))
        return false;
    const auto n = static_cast<std::int64_t>(static_cast<ListObject<T>*>(of)->items.size());
    std::int64_t i = static_cast<std::int64_t>(key.u << 16) >> 16;
    if (i < 0)
        i += n;
    *at = i;
    return i >= 0 && i < n;
}
// An operation of dynamic code on the typed list that o refers to. A list of Anys that no typed code holds is one again once as many of them
// came as it has items: a loop over it is as fast as of any list then, and the conversion cost no more than they did. (True: it is one now)
inline bool touch_ref(Object* o)
{
    if (!is_gone(o))
        return false;
    RefPart& r = ref_part(o);
    if (!r.loose || ++r.touched <= ref_size(o)) [[likely]]
        return false;
    loosen(o);
    return true;
}
SNAKEHEAD_VM_HOT bool typed_ref_get(Object* o, Word key, Word* out)
{
    if (touch_ref(o)) [[unlikely]]
        return false;
    Object* const own = plain_ref(o);
    std::int64_t i;
    if (own == nullptr)
        return false;
    switch (ref_part(o).plain) {
    case Ints: return index_in<Int>(own, key, &i) && (*out = box_int(static_cast<ListObject<Int>*>(own)->items[static_cast<std::size_t>(i)]), true);
    case Floats: return index_in<double>(own, key, &i) && (*out = box_float(static_cast<ListObject<double>*>(own)->items[static_cast<std::size_t>(i)]), true);
    case Strs: case Objects: return index_in<Object*>(own, key, &i) && (*out = wp(static_cast<ListObject<Object*>*>(own)->items[static_cast<std::size_t>(i)]), true);
    default: return false;
    }
}
SNAKEHEAD_VM_HOT bool typed_ref_set(Object* o, Word key, Word v)
{
    if (touch_ref(o)) [[unlikely]]
        return false;
    Object* const own = plain_ref(o);
    std::int64_t i;
    if (own == nullptr)
        return false;
    switch (ref_part(o).plain) {
    case Ints: return anyw::is_int48(v) && index_in<Int>(own, key, &i) && (list_at<Int>(own).set(Int(i), any_Int(v)), true);
    case Floats: return anyw::is_float(v) && index_in<double>(own, key, &i) && (list_at<double>(own).set(Int(i), any_float(v)), true);
    case Strs: return v.u != anyw::none && is_plain_str(v) && index_in<Object*>(own, key, &i) && (list_at<Object*>(own).set(Int(i), v.p), true);
    default: return false;
    }
}
SNAKEHEAD_VM_HOT bool typed_ref_append(Object* o, Word v)
{
    if (touch_ref(o)) [[unlikely]]
        return false;
    Object* const own = plain_ref(o);
    if (own == nullptr)
        return false;
    switch (ref_part(o).plain) {
    case Ints: return anyw::is_int48(v) && (list_at<Int>(own).append(any_Int(v)), true);
    case Floats: return anyw::is_float(v) && (list_at<double>(own).append(any_float(v)), true);
    case Strs: return v.u != anyw::none && is_plain_str(v) && (list_at<Object*>(own).append(v.p), true);
    default: return false;
    }
}
SNAKEHEAD_VM_HOT bool typed_ref_pop(Object* o, Word* out)
{
    Object* const own = plain_ref(o);
    if (own == nullptr || ref_part(o).plain == Other || ref_part(o).plain == Bools)
        return false;
    return by_plain(ref_part(o).plain, [&]<class T>(std::type_identity<T>) {
        const list<T> l = list_at<T>(own);
        if (l.size() == 0)
            return false;
        if (l.size().value() == 1 || ref_part(o).plain == Objects)
            note_out(o, l.size().value() - 1, 1);
        const T x = l.pop();
        if constexpr (std::is_same_v<T, Int>)
            *out = box_int(x);
        else if constexpr (std::is_same_v<T, double>)
            *out = box_float(x);
        else if constexpr (std::is_same_v<T, Object*>)
            *out = wp(x);
        return true;
    });
}
SNAKEHEAD_VM_HOT bool dyn_item_fast(const Word* x, Word* out)
{
    if (any_kind(x[0]) != A_OBJ)
        return false;
    Object* o = x[0].p;
    if (o->type != &ListObject<Word>::gc_type && o->type == &VDictA::gc_type) {
        const auto& table = static_cast<VDictA*>(o)->table;
        const Place p = place_of(table, x[1]);
        if (p.at < 0)
            return false;
        *out = table.entries[static_cast<std::size_t>(p.at)].value;
        return true;
    }
    if (!anyw::is_int48(x[1]))
        return false;
    if (is_typed_ref(o) && typed_ref_get(o, x[1], out))
        return true;
    std::int64_t i = static_cast<std::int64_t>(x[1].u << 16) >> 16;
    if (o->type == &ListObject<Word>::gc_type) {   // (a list of Anys, the common case)
        const auto& items = static_cast<ListObject<Word>*>(o)->items;
        const auto n = static_cast<std::int64_t>(items.size());
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return false;
        *out = items[static_cast<std::size_t>(i)];
        return true;
    }
    if (is_list_object(o)) {
        const std::int64_t n = list_size(o);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return false;
        *out = any_of_element(o, i);
        return true;
    }
    if (is_tuple_w(x[0])) {
        const std::int64_t n = tuple_size(o);
        if (i < 0)
            i += n;
        if (i < 0 || i >= n)
            return false;
        *out = fields_of(o)[i];
        return true;
    }
    return false;
}

// x in s, of a set or a dict of Anys and a plain value or a tuple of them; false for the rest, dyn_contains'
bool dyn_contains_fast(Word x, Word s, Word* out)
{
    if (any_kind(s) != A_OBJ)
        return false;
    if (s.p->type == &VDictA::gc_type) {
        const Place p = place_of(static_cast<VDictA*>(s.p)->table, x);
        *out = wi(p.at >= 0 ? 1 : 0);
        return p.at != AnyTable::ask;
    }
    std::int64_t h;
    if (!is_set_object(s.p) || !plain_hash(x, &h))
        return false;
    const Word* const t = st(s.p);
    const std::uint64_t mask = sf(s.p)[SF_MASK].u;
    std::uint64_t perturb = static_cast<std::uint64_t>(h);
    for (std::uint64_t i = perturb & mask;; perturb >>= 5, i = (i * 5 + 1 + perturb) & mask) {   // (set_lookkey's probes)
        const std::uint64_t end = i + LINEAR_PROBES <= mask ? i + LINEAR_PROBES : i;
        for (std::uint64_t j = i; j <= end; ++j) {
            const Word k = t[2 * j];
            if (k.u == SLOT_EMPTY) {
                *out = wi(0);
                return true;
            }
            if (t[2 * j + 1].i != h || k.u == SLOT_DUMMY)
                continue;
            const int same = same_key_plain(k, x);
            if (same < 0)
                return false;
            if (same != 0) {
                *out = wi(1);
                return true;
            }
        }
    }
}

// v[i] = x of a list of Anys and an int within it, or of a dict and such an int or a str; false for the rest, dyn_setitem's
SNAKEHEAD_VM_HOT bool dyn_setitem_fast(const Word* x)
{
    if (any_kind(x[0]) != A_OBJ)
        return false;
    if (x[0].p->type != &ListObject<Word>::gc_type) {
        if (is_typed_ref(x[0].p))
            return typed_ref_set(x[0].p, x[1], x[2]);
        if (x[0].p->type != &VDictA::gc_type)
            return false;
        auto& table = static_cast<VDictA*>(x[0].p)->table;
        const Place p = place_of(table, x[1]);
        if (p.at == AnyTable::ask)
            return false;
        put_at(table, p, x[1], x[2]);
        return true;
    }
    if (!anyw::is_int48(x[1]))
        return false;
    auto l = list_at<Word>(x[0].p);
    std::int64_t i = static_cast<std::int64_t>(x[1].u << 16) >> 16;
    const std::int64_t n = l.size().value();
    if (i < 0)
        i += n;
    if (i < 0 || i >= n)
        return false;
    l.set(Int(i), x[2]);
    return true;
}
// x[i] as a value of the type t, an int or a float (LGETV of an Any), and x[i] = v of one (LSETV). False: an exception is pending
bool item_of_any(Word x, Int i, const Image* im, std::uint32_t t, Word* out)
{
    Word of[2] = {x, box_int(i)}, v;
    if (!dyn_item_fast(of, &v)) {
        v = dyn_exec(DOp::GetItem, "", of, 2);
        if (raised())
            return false;
    }
    v = dyn_convert(v, im, t, nullptr, Given::Keep);
    if (raised())
        return false;
    *out = v;
    return true;
}
bool set_item_of_any(Word x, Int i, Word v, const Image* im, std::uint32_t t)
{
    Word of[3] = {x, box_int(i), im->types[t].tag == T_INT ? box_int(iv(v)) : box_float(v.f)};
    if (!dyn_setitem_fast(of))
        (void)dyn_exec(DOp::SetItem, "", of, 3);
    return !raised();
}

// A tuple of typed code's as the key of a dict of Anys, looked for without making the tuple of Anys that the dict would
// have (the natives dict.tuple_get and the like): its items as Anys. `known`: it is one of so few
struct TupleKey {
    static constexpr std::uint32_t most = 8;   // (vmgen.ml, tuple_key)
    Word items[most];
    std::uint32_t n = 0;
    bool known = false;
    TupleKey(Word k, const Image* im, std::uint32_t t)
    {
        const TypeDesc& d = im->types[t];
        const Word* const from = fields_of(k.p);
        const auto size = static_cast<std::uint32_t>(d.items.size());
        if (d.tag != T_TUPLE || size > most)
            return;
        for (; n < size; ++n) {
            const std::uint32_t it = d.items[n];
            const TypeTag tag = im->types[it].tag;
            items[n] = tag == T_INT ? box_int(iv(from[n])) : tag == T_STR ? from[n] : box_as(from[n], im, it);
        }
        known = true;
    }
    Place in(const AnyTable& table) const { return known ? place_of_items(table, items, n) : Place{AnyTable::ask, 0}; }
    // the tuple of Anys
    Word made() const
    {
        Object* const o = new_tuple(n, TREF_ANY);
        for (std::uint32_t i = 0; i < n; ++i)
            shade_word(fields_of(o)[i] = items[i]);
        return wp(o);
    }
};
// the table of a dict of Anys that takes any key, or null
inline AnyTable* any_table(Word d) { return any_kind(d) == A_OBJ && d.p->type == &VDictA::gc_type ? &static_cast<VDictA*>(d.p)->table : nullptr; }
// d[k] (`other` null), or d.get(k, other)
Word tuple_get(Word d, Word k, const Word* other, const Image* im, std::uint32_t t)
{
    if (const AnyTable* const table = any_table(d)) {
        const TupleKey key(k, im, t);
        if (const Place p = key.in(*table); p.at >= 0)
            return table->entries[static_cast<std::size_t>(p.at)].value;
        else if (p.at != AnyTable::ask && other != nullptr)
            return *other;
    }
    const Word boxed = box_as(k, im, t);
    if (other == nullptr)
        return dyn_getitem(d, boxed);
    Word x[3] = {d, boxed, *other};
    return dyn_callmethod(x, 3, "get");
}
void tuple_set(Word d, Word k, Word x, const Image* im, std::uint32_t t)
{
    if (AnyTable* const table = any_table(d)) {
        const TupleKey key(k, im, t);
        if (const Place p = key.in(*table); p.at != AnyTable::ask)
            return put_at(*table, p, p.at >= 0 ? wp(nullptr) : key.made(), x);
    }
    dyn_setitem(d, box_as(k, im, t), x);
}
bool tuple_in(Word d, Word k, const Image* im, std::uint32_t t)
{
    if (const AnyTable* const table = any_table(d)) {
        const TupleKey key(k, im, t);
        if (const Place p = key.in(*table); p.at != AnyTable::ask)
            return p.at >= 0;
    }
    return dyn_contains(d, box_as(k, im, t));
}
void tuple_del(Word d, Word k, const Image* im, std::uint32_t t)
{
    if (AnyTable* const table = any_table(d)) {
        const TupleKey key(k, im, t);
        if (const Place p = key.in(*table); p.at >= 0)
            return table->remove_at(p.at);
    }
    dyn_delitem(d, box_as(k, im, t));
}

// What a dynamic call in the loop needs of its callee: whether it can be called so with n
// arguments (D_DIRECT: each from `skip` on of a typed parameter, passed by position, the
// parameters after them with a constant default), whether an argument is converted
// (D_CONVERT: a parameter not of type Any), whether the result is boxed (D_BOX: a return type
// not Any) and whether defaults are filled in (D_FILL: fewer arguments than parameters)
enum : std::uint8_t { D_DIRECT = 1, D_CONVERT = 2, D_BOX = 4, D_FILL = 8 };
std::uint8_t direct_flags(const Func* f, std::uint32_t n, std::uint32_t skip)
{
    if (skip == 1 && may_decline(f))   // (its answer is looked at: asked_by_name)
        return 0;
    if (n > f->nparams || f->ptypes.size() < f->nparams || f->varied || f->lends)
        return 0;
    std::uint8_t flags = D_DIRECT;
    for (std::uint32_t i = skip; i < f->nparams; i++) {
        const Func::Param* p = i < f->params.size() ? &f->params[i] : nullptr;
        if (f->ptypes[i] == 0)
            return 0;
        if (i < n ? p != nullptr && p->kind > 1 : p == nullptr || p->kind > 2 || p->dflt == 0 || p->dflt == 7)
            return 0;
        if (!f->image->types[f->ptypes[i] - 1].any_value())
            flags |= D_CONVERT;
    }
    if (n < f->nparams)
        flags |= D_FILL;
    if (f->rtype != 0 && (f->image->types[f->rtype - 1].tag != T_ANY || !f->image->types[f->rtype - 1].items.empty() || f->image->types[f->rtype - 1].shared_dict()))
        flags |= D_BOX;
    return flags;
}

#if SNAKEHEAD_VM_JIT
// The method that a op b (op up to IXor) of an object calls first, for compiled code to push its frame (h_oper, jit/jit.inc) rather than
// run it in a loop of its own as dunder() does: a's own, or for a number a, b's reflected one (`self` then b). Null where that
// is not all there is to it: b may be first, the class is an enum's, a dict's or of a module whose methods decline by an exception,
// the method is a generator or needs more than its two arguments converted. `flags`: direct_flags', D_BOX and D_CONVERT
const Func* operator_method(DOp op, Word a, Word b, std::uint8_t* flags, bool* own_inplace)
{
    SNAKEHEAD_VM_DEFER(foreign(a) || foreign(b), nullptr)
    const bool in = op >= DOp::IAdd, reflected = script_class(a) == nullptr;
    const DOp plain = in ? static_cast<DOp>(static_cast<int>(op) - static_cast<int>(DOp::IAdd)) : op;
    const Word self = reflected ? b : a;
    const VClass* const c = script_class(self);
    if (c == nullptr || (reflected && any_kind(a) != A_INT && any_kind(a) != A_FLOAT) || c->image == nullptr || snakehead::dyn::of_declining_module(c->descp))
        return nullptr;
    if (Word x; enum_prim(self, false, &x) || enum_prim(self, true, &x) || is_dict_w(self) || is_set(self))
        return nullptr;
    const Func* f = in && !reflected ? seen_method(c, inplace_dunders[static_cast<int>(plain)]) : nullptr;
    *own_inplace = f != nullptr;
    if (f == nullptr)
        f = seen_method(c, binary_dunder(plain, reflected));
    if (f == nullptr)
        return nullptr;
    *flags = direct_flags(f, 2, 1);
    if ((*flags & ~(D_BOX | D_CONVERT)) != D_DIRECT)
        return nullptr;
    for (std::uint32_t pc = 0; pc < f->ncode; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff)))
        if ((f->code[pc] & 0xff) == GEN)
            return nullptr;
    return f;
}
// What a op b is where the method f that was called so (mode: the frame's) has returned v: v as an Any, or, that being
// NotImplemented, what the operation comes to without it
Word operator_result(const Func* f, ResumeMode mode, Word v, DOp op, Word a, Word b)
{
    if (f->rtype != 0) {
        v = box_dynamic(v, f->image, f->rtype - 1);
        if (raised())
            return Word();
    }
    if (!is_typebox(v) || reinterpret_cast<const Descriptor*>(fields_of(v.p)[0].p) != &snakehead::dyn::not_implemented)
        return v;
    const bool in = op >= DOp::IAdd;
    const DOp plain = in ? static_cast<DOp>(static_cast<int>(op) - static_cast<int>(DOp::IAdd)) : op;
    return dyn_binary(plain, a, b, in, mode == M_OPERIN ? 0 : script_class(a) != nullptr ? 1 : 2);
}
#endif

// A parameter's constant default as an Any (bind_args's)
Word default_word(const Func::Param& p, const Image* im)
{
    switch (p.dflt) {
    case 2: return box_bool(false);
    case 3: return box_bool(true);
    case 4: return box_int(p.i());
    case 5: return box_float(p.f());
    case 6: return of_str(str(p.s()));
    case 8: return from_any(snakehead::Any::of_type(&snakehead::dyn::omitted));   // (the function reads its variable)
    case 9: return box_dynamic(*im->globals[p.u(0)], im, p.u(1));
    default: return wp(nullptr);
    }
}

// A dynamic call the dispatch loop makes itself, pushing the callee's frame as a typed call
// does (docs/design/microcontroller.md, 9.8, "Calls in the loop"): a method of a script class's
// object, or a function value (a closure, a bound method), called with every argument by
// position, each parameter typed and those left out with a constant default. The callee, or
// null for the general path (dyn_exec), and its direct_flags in *flags; *skip the arguments
// passed as they are (a method's self), *fn_value whether x[0] is the function (its arguments
// then from x[1], or from x[0] with a bound method's object put there) and *fn its value. A
// method is found, and its flags worked out, through e (null: each time).
SNAKEHEAD_VM_HOT const Func* dyn_direct(DOp op, const Word* x, std::uint32_t n, const Image* im, std::uint32_t w,
                                        MethodEntry* e, std::uint32_t* skip, bool* fn_value, std::uint8_t* flags)
{
    if (op == DOp::CallMethod) {
        const VClass* c = script_class(x[0]);
        if (c == nullptr)
            return nullptr;
        *skip = 1;
        *fn_value = false;
        if (snakehead::load(c->hides) && extra_attr(c, x[0].p, const_name(im, w >> 8)) != nullptr) [[unlikely]]
            return nullptr;
        if (e != nullptr && e->c == c) {
            *flags = e->flags;
            return e->f;
        }
        const std::string_view name = const_name(im, w >> 8);
        const Func* f = name.find('/') == std::string_view::npos ? called_method(c, name) : nullptr;   // (keywords: bound by name)
        std::uint8_t fl = f != nullptr ? direct_flags(f, n, 1) : 0;
        if ((fl & D_DIRECT) == 0)
            f = nullptr;
        if (e != nullptr)
            *e = MethodEntry{c, f, fl};
        *flags = fl;
        return f;
    }
    if ((w >> 8) != 0 || any_kind(x[0]) != A_OBJ || x[0].p->type != &fn_class_gctype())   // (keywords: bound by name)
        return nullptr;
    const auto* o = static_cast<const FnObj*>(x[0].p);
    if (o->loose) [[unlikely]]
        return nullptr;
    *fn_value = true;
    *skip = o->self_ != nullptr ? 1 : 0;
    *flags = direct_flags(o->fn, n - 1 + *skip, *skip);
    return (*flags & D_DIRECT) != 0 ? o->fn : nullptr;
}

#if SNAKEHEAD_VM_LOADING
// The functions that calls by a module's name (m.f(x)) found, by the module and the place of the name's text, which stays: a constant's of
// an image, or a Site's. Nothing replaces a function of a module, nor what stays the same of one that dynamic code gives (module_setattr). None of a
// module is held here while its code runs, whose names are there one after another
struct Callee {
    const Object* module = nullptr;
    const char* name = nullptr;
    Word f{};
    bool keywords = false;
    // Where a call with n - 1 arguments needs no more than its frame, that of `direct` (h_fill, jit.inc); boxes: its result is made an Any
    std::uint32_t n = 0;
    const Func* direct = nullptr;
    bool boxes = false;
#if SNAKEHEAD_VM_BORDER
    snakehead::Any over;   // (as the program's code calls it; `overs` keeps it)
#endif
};
#endif
// A call of a module's function by the module's name, m.f(...), as one of the function, which goes in the place of m, among the arguments x (*w: the
// instruction's word): dyn_direct and dyn_bind_kw then push its frame. Any other operation as it is
inline DOp by_module(DOp op, [[maybe_unused]] Word* x, [[maybe_unused]] const Image* im, [[maybe_unused]] std::uint32_t* w)
{
#if SNAKEHEAD_VM_LOADING
    if (op == DOp::CallMethod && is_module(x[0])) {
        if (const Callee* const c = module_callee(x[0], const_name(im, *w >> 8)); c != nullptr) {
            x[0] = c->f;
            *w = static_cast<std::uint32_t>(DOp::Call) | (c->keywords ? *w & ~0xffu : 0);   // (dyn_exec reads the keywords there)
            return DOp::Call;
        }
    }
#endif
    return op;
}

// "f/*": a call with spread arguments (f(*xs, **kw)), given as the list of the positional ones and
// the dict of those by keyword
bool spreads(std::string_view spec) { return spec.ends_with("/*"); }

Word spread_display(std::string_view name, const Word* x, std::uint32_t n);

// The arguments of a spread call after `first` (its callee or object, first[0], when nfirst is 1) in
// one list, positional then by keyword (their names into kws, which the dict, an argument, holds)
Object* spread_args(const Word* first, std::uint32_t nfirst, const Word* x, Names& kws)
{
    list<Word> all;
    if (nfirst != 0)
        all.append(first[0]);
    // (f(*xs, k=v)'s xs, any iterable)
    const Word given = any_kind(x[0]) == A_OBJ && x[0].p != nullptr && x[0].p->type == &ListObject<Word>::gc_type ? x[0] : spread_display("args*1", x, 1);
    if (raised())
        return all.object();
    SNAKEHEAD_VM_HOLD(given.p);
    const std::int64_t n = list_size(given.p);
    for (std::int64_t i = 0; i < n; i++)
        all.append(any_of_element(given.p, i));
    Word named = x[1];
    SNAKEHEAD_VM_OWN(own_mapping, named);
    SNAKEHEAD_VM_HOLD(named.p);
    for (auto [k, v] : dict_a(named).items()) {
        kws.push_back(as_str(k.w).view());
        all.append(v);
    }
    return all.object();
}
Word* items_of(Object* l) { return static_cast<ListObject<Word>*>(l)->items.begin(); }

// (as snakehead::dyn::called_text: a function of the VM's by its own attributes)
std::string called_text(Word f, std::string_view method)
{
    bool known_all = true;
    const auto read = [&](Word o, std::string_view name) {
        const Word r = dyn_getattr(o, name);
        if (raised()) {
            snakehead::take_raised();
            known_all = false;
            return wp(nullptr);
        }
        return r;
    };
    const auto text = [](Word w) { return any_kind(w) == A_OBJ && w.p != nullptr && w.p->type == &StrObject::gc_type; };
    Word m = method.empty() ? f : read(f, method);
    SNAKEHEAD_VM_HOLD(m.p);
    const Word name = read(m, "__qualname__");
    if (!text(name))
        return {};
    const std::string own(as_str(name).view());
    const Word module = read(m, "__module__");
    if (!known_all)
        return {};
    return (text(module) && as_str(module).view() != "builtins" ? std::string(as_str(module).view()) + "." : std::string()) + own + "() ";
}

// "list*01", "tuple*...", "set*...": a display, or a call's positional arguments, whose items
// marked 1 are spread; "dict*01", "kwargs*...": a dict's, an item a key and a value (0) or a
// mapping (1), in a call's keyword arguments a name given twice CPython's TypeError
Word spread_display(std::string_view name, const Word* x, std::uint32_t n)
{
    const auto star = name.find('*');
    const std::string_view what = name.substr(0, star), mask = name.substr(star + 1);
    const bool named = what.starts_with("kwargsof");
    if (what == "dict" || what == "kwargs" || named) {
        const bool call = what != "dict";
        const auto callee = [&] { return named ? called_text(x[0], what.size() > 9 ? what.substr(9) : std::string_view()) : std::string(); };
        dict<AnyKey, Word> d;
        auto add = [&](Word k, Word v) {
            if (call && (any_kind(k) != A_OBJ || k.p->type != &StrObject::gc_type))
                return throw_text<TypeError>("keywords must be strings");
            if (call && d.find(AnyKey{k}) != nullptr && !raised())
                return throw_text<TypeError>(callee() + "got multiple values for keyword argument '" + std::string(as_str(k).view()) + "'");
            if (!raised())
                d.set(AnyKey{k}, v);
        };
        std::uint32_t at = named ? 1 : 0;
        for (const char c : mask) {
            if (c == '0') {
                add(x[at], x[at + 1]);
                if (raised())
                    return Word();
                at += 2;
                continue;
            }
            Word m = plain_dict(x[at++]);
            if (raised())
                return Word();
            SNAKEHEAD_VM_OWN(own_mapping, m);
            if (raised())
                return Word();
            if (is_dict_a(m) && !call) {   // (by the hashes it keeps)
                d.update(dict_a(m));
                if (raised())
                    return Word();
            } else if (is_dict_a(m)) {
                SNAKEHEAD_VM_HOLD(m.p);
                for (auto [k, v] : dict_a(m).items()) {
                    add(k.w, v);
                    if (raised())
                        break;
                }
                if (raised())
                    return Word();
            } else if (any_kind(m) == A_OBJ && is_dict_s(m.p)) {
                const Word keys = dyn_aslist(m);
                if (raised())
                    return Word();
                for (std::int64_t i = 0; i < list_size(keys.p); i++) {
                    const Word k = any_of_element(keys.p, i);
                    const Word v = dyn_getitem(m, k);
                    if (!raised())
                        add(k, v);
                    if (raised())
                        return Word();
                }
            } else if (Word ks; dunder(m, "keys", nullptr, 0, &ks)) {   // an object with keys(), a mapping
                Object* keys = raised() ? nullptr : dyn_aslist(ks).p;
                if (raised())
                    return Word();
                for (std::int64_t i = 0; i < list_size(keys); i++) {
                    const Word k = any_of_element(keys, i);
                    const Word v = dyn_getitem(m, k);
                    if (!raised())
                        add(k, v);
                    if (raised())
                        return Word();
                }
            } else
                return throw_text<TypeError>(call ? callee() + "argument after ** must be a mapping, not " + any_tp_name(m)
                                           : std::string("'") + any_tp_name(m) + "' object is not a mapping"), Word();
        }
        return wp(d.object());
    }
    list<Word> items;
    for (std::uint32_t i = 0; i < n; i++) {
        if (mask[i] == '0') {
            items.append(x[i]);
            continue;
        }
        Object* src = dyn_aslist(x[i], what == "set" ? nullptr : what == "args" ? snakehead::dyn::no_spread_args : snakehead::dyn::no_spread).p;
        if (raised())
            return Word();
        for (std::int64_t k = 0; k < list_size(src); k++)
            items.append(any_of_element(src, k));
    }
    if (what == "set")
        return wp(set_of(wp(items.object())));
    return what == "tuple" ? tuple_of_list(items.object()) : wp(items.object());
}

// A dynamic call with keywords ("f/k1,k2": the last arguments by those names) of a script
// class's method or of a function value, bound by bind_args and converted here, so that the
// dispatch loop pushes the callee's frame as dyn_direct's (no C++ recursion: open point 13).
// The callee, or null for the general path; its arguments written from *base on (a bound
// method's object first), *fn the function value whose captures follow (or null), *box whether
// RET boxes its result. A TypeError of the binding or of a conversion is left pending.
const Func* dyn_bind_kw(DOp op, Word* x, std::uint32_t n, const Image* im, std::uint32_t w, Word** base, FnObj** fn,
                        bool* box)
{
    const std::string_view spec = const_name(im, w >> 8);
    const auto slash = spec.find('/');
    if (slash == std::string_view::npos || spreads(spec))
        return nullptr;
    const Func* f = nullptr;
    std::uint32_t skip = 1;
    *fn = nullptr;
    if (op == DOp::CallMethod) {
        const VClass* c = script_class(x[0]);
        if (c == nullptr || (f = called_method(c, spec.substr(0, slash))) == nullptr || may_decline(f) || own_attr(c, x[0].p, spec.substr(0, slash)) != nullptr)
            return nullptr;
        *base = x;
    } else {
        if (any_kind(x[0]) != A_OBJ || x[0].p->type != &fn_class_gctype())
            return nullptr;
        if (static_cast<FnObj*>(x[0].p)->loose) [[unlikely]]
            return nullptr;
        *fn = static_cast<FnObj*>(x[0].p);
        f = (*fn)->fn;
        skip = (*fn)->self_ != nullptr ? 1 : 0;
        *base = skip != 0 ? x : x + 1;
    }
    if (f->varied || f->lends || f->ptypes.size() < f->nparams || *base + f->nparams > regs + SNAKEHEAD_VM_REGISTERS)
        return nullptr;
    for (std::uint32_t i = skip; i < f->nparams; i++)
        if (f->ptypes[i] == 0 || (i < f->params.size() && f->params[i].kind > 2))
            return nullptr;
    Names kws;
    for (std::string_view rest = spec.substr(slash + 1); !rest.empty();) {
        const auto comma = rest.find(',');
        kws.push_back(rest.substr(0, comma));
        rest = comma == std::string_view::npos ? std::string_view{} : rest.substr(comma + 1);
    }
    // the arguments after the callee (a method's after its object)
    const std::uint32_t nargs = n - 1;
    if (kws.size() > nargs)
        return nullptr;
    Few<Word> bound = bind_args(f, skip, x + 1, nargs - static_cast<std::uint32_t>(kws.size()), kws);
    if (raised())
        return nullptr;
    for (std::uint32_t i = 0; i < bound.size(); i++) {
        if (f->image->types[f->ptypes[skip + i] - 1].any_value())
            continue;
        bound[i] = dyn_convert(bound[i], f->image, f->ptypes[skip + i] - 1, nullptr, lent_to(f, skip + i));
        if (raised())
            return nullptr;
    }
    if (*base + f->nparams > regs_used)
        regs_used = *base + f->nparams;
    if (*fn != nullptr && (*fn)->self_ != nullptr)
        (*base)[0] = wp((*fn)->self_);
    for (std::uint32_t i = 0; i < bound.size(); i++)
        (*base)[skip + i] = bound[i];
    *box = f->rtype != 0 && (f->image->types[f->rtype - 1].tag != T_ANY || f->image->types[f->rtype - 1].shared_dict());
    return f;
}

// Quickening (SNAKEHEAD_VM_QUICKEN, an image in RAM): a DYN that reads a name (a method call,
// an attribute) rewritten in place, at its first run, into a QDYN whose word is a slot of its
// image's own, with its operation and what it learnt; null for the others.
inline bool quickens(DOp op) { return op == DOp::CallMethod || op == DOp::GetAttr || op == DOp::SetAttr; }
[[gnu::noinline]] QSlot* quicken([[maybe_unused]] Image* im, [[maybe_unused]] const std::uint32_t* at, [[maybe_unused]] std::uint32_t w)
{
#if SNAKEHEAD_VM_QUICKEN
    auto* q = new QSlot{w, {}, {}};
    const auto slot = static_cast<std::uint32_t>(im->qslots.size());
    im->qslots.push_back(q);
    auto* code = const_cast<std::uint32_t*>(at);   // (in RAM: SNAKEHEAD_VM_IMAGE_RAM)
    code[1] = slot;
    code[0] = (code[0] & ~0xffu) | QDYN;
    return q;
#else
    return nullptr;
#endif
}

Word dyn_callmethod_kw(Word* args, std::uint32_t n, std::string_view name, const Names& kws);
std::int64_t need_int(Word w)
{
    const Word k = indexed(w);
    if (raised())
        return 0;
    if (any_kind(k) != A_INT && any_kind(k) != A_BOOL)
        return throw_text<TypeError>(std::string("'") + any_tp_name(k) + "' object cannot be interpreted as an integer"), 0;
    if (any_kind(k) == A_BOOL)
        return k.u == anyw::true_ ? 1 : 0;
    std::int64_t n = 0;
    (void)snakehead::detail::value_fits(any_Int(k), n);   // (past 64 bits: OverflowError)
    return n;
}

// v.name(args...) of a str: dyn::str_call, and here what reads the VM's containers
Word str_method(Word v, std::string_view name, const Word* x, std::uint32_t npos, const Names& kws)
{
    const std::size_t n = npos + kws.size();
    snakehead::Any args[4];
    if (n > 4)
        return snakehead::dyn::no_str_method(to_any(v), name), Word();
    if (name == "join") {
        const Word it = x[0];
        if (any_kind(it) != A_OBJ || (script_class(it) != nullptr && !has_method(it, "__iter__") && !has_method(it, "__getitem__")))
            return throw_text<TypeError>("can only join an iterable"), Word();
        Object* items = dyn_aslist(it).p;
        if (raised())
            return Word();
        list<str> parts;
        for (std::int64_t i = 0; i < list_size(items); i++) {
            const Word given = any_of_element(items, i);
            const Word p = is_plain_str(given) ? given : indexed(given);
            if (raised())
                return Word();
            if (any_kind(p) != A_OBJ || p.p->type != &StrObject::gc_type)
                return throw_text<TypeError>("sequence item " + std::to_string(i) + ": expected str instance, " + any_tp_name(given) + " found"), Word();
            parts.append(as_str(p));
        }
        return of_str(as_str(v).join(parts));
    }
    for (std::size_t i = 0; i < n; i++)
        if (const Word a = indexed(x[i]); raised())
            return Word();
        else
            args[i] = to_any(a);
    snakehead::dyn::StrResult r;
    if ((name == "startswith" || name == "endswith") && is_tuple_w(x[0])) {   // any of them
        for (std::int64_t i = 0; i < tuple_size(x[0].p); i++) {
            const Word p = fields_of(x[0].p)[i];
            if (any_kind(p) != A_OBJ || p.p->type != &StrObject::gc_type)
                return throw_text<TypeError>("tuple for " + std::string(name) + " must only contain str, not " + any_tp_name(p)), Word();
            args[0] = to_any(p);
            (void)snakehead::dyn::str_call(as_str(v), name, args, npos, kws.data(), kws.size(), r);
            if (raised())
                return wp(nullptr);
            if (r.value.bool_value())
                return box_bool(true);
        }
        return box_bool(false);
    }
    if (!snakehead::dyn::str_call(as_str(v), name, args, npos, kws.data(), kws.size(), r))
        return snakehead::dyn::no_str_method(to_any(v), name), Word();
    if (raised())
        return wp(nullptr);
    if (r.shape == snakehead::dyn::StrResult::Value)
        return from_any(r.value);
    list<Word> parts;
    for (const str& p : r.parts)
        parts.append(of_str(p));
    return r.shape == snakehead::dyn::StrResult::List ? wp(parts.object()) : tuple_of_list(parts.object());
}

// v.index(x, start, stop) of a list or a tuple: where x is, from start to before stop
Word index_of_value(const Word* args, std::uint32_t n)
{
    const Word v = args[0];
    const bool tup = is_tuple_w(v);   // (a NamedTuple's is one already: namedtuple_method)
    auto size = [&] { return tup ? tuple_size(v.p) : list_size(v.p); };   // (read each time: an __eq__ may change it)
    const snakehead::Bound lo = n > 2 ? slice_bound(args[2]) : snakehead::Bound(nullptr);
    if (raised())
        return Word();
    const snakehead::Bound hi = n > 3 ? slice_bound(args[3]) : snakehead::Bound(nullptr);
    if (raised())
        return Word();
    std::int64_t i = lo.given ? lo.value : 0;
    if (i < 0)
        i = std::max<std::int64_t>(i + size(), 0);
    const std::int64_t end = !hi.given ? INT64_MAX : hi.value < 0 ? hi.value + size() : hi.value;
    for (i = first_like(v.p, i, args[1]); i < size() && i < end; i = first_like(v.p, i + 1, args[1]))
        if (item_equal(tup ? fields_of(v.p)[i] : any_of_element(v.p, i), args[1]) || raised())
            return raised() ? Word() : box_int(i);
    return throw_text<ValueError>(tup ? "tuple.index(x): x not in tuple" : "list.index(x): x not in list"), Word();
}

// d.update(other): another dict, or (key, value) pairs
void dict_update(Word d, Word other)
{
    other = plain_dict(other);
    if (raised())
        return;
    SNAKEHEAD_VM_OWN(own_mapping, other);
    if (raised())
        return;
    if (is_dict_w(other)) {
        if (is_dict_a(other) && is_dict_a(d) && noted_dict(d.p) == nullptr
            && (d.p->type == &VDictA::gc_type || (is_dict_a_strs(d.p) ? is_dict_a_strs(other.p) : d.p->type == other.p->type || held_all(d, other)))) {
            dict_a(d).update(dict_a(other));   // (by the hashes it keeps)
        } else if (is_dict_a(other)) {
            Object* pairs = dict_a_list(other, 2).p;
            for (std::int64_t i = 0; i < list_size(pairs); i++) {
                const Word kv = any_of_element(pairs, i);
                dyn_setitem(d, fields_of(kv.p)[0], fields_of(kv.p)[1]);
                if (raised())
                    return;
            }
        } else
            for (auto [k, x] : dict<str, Word>::of_object(static_cast<VDictS*>(other.p)).items()) {
                dyn_setitem(d, of_str(k), x);
                if (raised())
                    return;
            }
        return;
    }
    if (Word ks; dunder(other, "keys", nullptr, 0, &ks)) {   // an object with keys(): its other[k] of each
        Object* keys = raised() ? nullptr : dyn_aslist(ks).p;
        if (raised())
            return;
        for (std::int64_t i = 0; i < list_size(keys); i++) {
            const Word x = dyn_getitem(other, any_of_element(keys, i));
            if (!raised())
                dyn_setitem(d, any_of_element(keys, i), x);
            if (raised())
                return;
        }
        return;
    }
    each_value(other, [&, i = std::int64_t{0}](Word kv) mutable {
        if (any_kind(kv) != A_OBJ)
            return throw_text<TypeError>("object is not iterable"), false;
        Object* p = dyn_aslist(kv).p;
        if (raised())
            return false;
        if (list_size(p) != 2)
            return throw_text<ValueError>("dictionary update sequence element #" + std::to_string(i) + " has length " + std::to_string(list_size(p))
                                   + "; 2 is required"), false;
        dyn_setitem(d, any_of_element(p, 0), any_of_element(p, 1));
        i++;
        return true;
    });
}

Word dyn_callmethod(Word* args, std::uint32_t n, std::string_view spec)
{
    if (spreads(spec)) {
        Names names;
        Object* all = spread_args(args, 1, args + 1, names);
        if (raised())
            return Word();
        return dyn_callmethod_kw(items_of(all), static_cast<std::uint32_t>(list_size(all)), spec.substr(0, spec.size() - 2), names);
    }
    std::string_view name = spec, kwtext;
    if (const auto slash = spec.find('/'); slash != std::string_view::npos) {
        name = spec.substr(0, slash);
        kwtext = spec.substr(slash + 1);
    }
    Names kws;
    while (!kwtext.empty()) {
        const auto comma = kwtext.find(',');
        kws.push_back(kwtext.substr(0, comma));
        kwtext = comma == std::string_view::npos ? std::string_view() : kwtext.substr(comma + 1);
    }
    return dyn_callmethod_kw(args, n, name, kws);
}

// An Any word as the shared runtime reads it: a list or a tuple of Anys as a list or a tuple of its
// (a copy)
snakehead::Any shared_any(Word w)
{
    if (is_tuple_w(w)) {
        list<snakehead::Any> t;
        for (std::int64_t i = 0; i < tuple_size(w.p); i++)
            t.append(shared_any(fields_of(w.p)[i]));
        return snakehead::Any::of_object(&snakehead::tuple_type, t.object());
    }
    if (any_kind(w) == A_OBJ && is_list_object(w.p)) {
        list<snakehead::Any> t;
        for (std::int64_t i = 0; i < list_size(w.p); i++)
            t.append(shared_any(any_of_element(w.p, i)));
        return snakehead::Any::of_object(&ListObject<snakehead::Any>::descriptor, t.object());
    }
    return to_any(w);
}

// A dict's keys and values by turns, for str.maketrans; None for another value
snakehead::Any flat_dict(Word w)
{
    SNAKEHEAD_VM_OWN(own_mapping, w);
    if (any_kind(w) != A_OBJ || (!is_dict_a(w) && !is_dict_s(w.p)))
        return snakehead::Any();
    list<snakehead::Any> flat;
    const Word keys = dyn_aslist(w);   // (of a dict: it raises nothing)
    for (std::int64_t i = 0; i < list_size(keys.p); i++) {
        const Word k = any_of_element(keys.p, i);
        flat.append(to_any(k));
        flat.append(to_any(dyn_getitem(w, k)));
    }
    return snakehead::Any::of_object(&ListObject<snakehead::Any>::descriptor, flat.object());
}

Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n);
Word dyn_getitem(Word v, Word key);

// What FieldFormatter asks of this engine
struct FormatArgs {
    const Word* args;   // the positional ones, then those by keyword
    std::uint32_t npos;
    const Names& kws;
    const Word* mapping;   // format_map's, or null
    Word positional(std::int64_t i)
    {
        if (mapping != nullptr)
            return throw_text<ValueError>("Format string contains positional fields"), Word();
        if (i >= static_cast<std::int64_t>(npos))
            return throw_text<IndexError>("Replacement index " + std::to_string(i) + " out of range for positional args tuple"), Word();
        return args[i];
    }
    Word named(std::string_view name)
    {
        if (mapping != nullptr)
            return dyn_getitem(*mapping, of_str(str(name)));
        for (std::size_t i = 0; i < kws.size(); i++)
            if (kws[i] == name)
                return args[npos + i];
        return throw_key(of_str(str(name))), Word();
    }
    Word attr(Word v, std::string_view name) { return dyn_getattr(v, name); }
    Word item(Word v, std::string_view key) { return dyn_getitem(v, of_str(str(key))); }
    Word item(Word v, std::int64_t index) { return dyn_getitem(v, box_int(index)); }
    std::string text(Word v, char conversion, const std::string& spec)
    {
        Word x = conversion == 0 ? v : of_str(str(conversion == 'a' ? snakehead::dyn::ascii_of(any_text(v, false)) : any_text(v, conversion == 's')));
        if (raised())
            return std::string();
        const Word shown = dyn_exec(DOp::Format, spec, &x, 1);
        return raised() ? std::string() : std::string(as_str(shown).view());
    }
};

// args[0].name(args[1]...) of a str: those that read the VM's containers, then str_method's
Word str_call(Word self, Word* args, std::uint32_t n, std::string_view name, const Names& kws)
{
    const str s = as_str(self);
    if (name == "translate" && n == 2 && kws.empty()) {
        Word table = args[1];
        SNAKEHEAD_VM_OWN(own_mapping, table);
        if (raised())
            return Word();
        return of_str(str(snakehead::dyn::translate(s, [&](const snakehead::Any& code, snakehead::Any& to) {
            const Word k = from_any(code);
            if (is_dict_a(table)) {
                const Word* x = dict_a(table).find(AnyKey{k});
                if (x != nullptr)
                    to = to_any(*x);
                return x != nullptr;
            }
            const Word x = dyn_getitem(table, k);
            if (!raised())
                to = to_any(x);
            return !raised();
        })));
    }
    if (name == "format" || (name == "format_map" && n == 2 && kws.empty())) {
        FormatArgs of{args + 1, n - 1 - static_cast<std::uint32_t>(kws.size()), kws, name == "format" ? nullptr : &args[1]};
        return of_str(str(snakehead::dyn::FieldFormatter<Word, FormatArgs>{of}.run(s.view())));
    }
    if (name == "maketrans" && kws.empty()) {
        list<snakehead::Any> given;
        for (std::uint32_t i = 1; i < n; i++)
            given.append(n == 2 ? flat_dict(args[1]) : to_any(args[i]));
        const list<snakehead::Any> pairs = snakehead::dyn::maketrans(static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin(), n - 1);
        if (raised())
            return Word();
        dict<AnyKey, Word> d;
        for (std::int64_t i = 0; i < pairs.size().value(); i += 2)
            d.set(AnyKey{from_any(pairs[Int(i)])}, from_any(pairs[Int(i + 1)]));
        return wp(d.object());
    }
    return str_method(self, name, args + 1, n - 1 - static_cast<std::uint32_t>(kws.size()), kws);
}

Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n);
Word dyn_call_any(Word* x, std::uint32_t n, const Names& kws);

// n._replace(k=v...), n._asdict() and tuple's methods of a NamedTuple; false for another name
bool namedtuple_method(const VClass* c, Word* args, std::uint32_t n, std::string_view name, const Names& kws, Word* out)
{
    const Word v = args[0];
    if (name == "_asdict" && n == 1) {
        dict<AnyKey, Word> d;
        const Word t = as_tuple_w(v);
        if (raised())
            return true;
        for (std::size_t i = 0; i < c->eq_fields.size(); i++)
            d.set(AnyKey{of_str(str(c->fields[c->eq_fields[i]]))}, fields_of(t.p)[i]);
        *out = wp(d.object());
        return true;
    }
    if (name == "_replace") {
        if (n - 1 != kws.size())
            return throw_text<TypeError>(std::string(c->name) + "._replace() takes 1 positional argument but " + std::to_string(n - kws.size()) + " were given"), true;
        list<Word> unknown;
        for (const std::string_view k : kws)
            if (field_of(c, k) < 0)
                unknown.append(of_str(str(k)));
        if (unknown.size() != 0)
            return throw_text<TypeError>("Got unexpected field names: " + any_text(wp(unknown.object()), false)), true;
        Object* o = new_object(const_cast<VClass*>(c));
        std::copy_n(fields_of(v.p), c->fields.size(), fields_of(o));
        for (std::size_t k = 0; k < kws.size(); k++) {
            const auto i = static_cast<std::uint32_t>(field_of(c, kws[k]));
            const std::string where = "field '" + std::string(kws[k]) + "' of '" + short_name(c) + "'";
            const Word made = dyn_convert(args[1 + k], c->image, c->field_types[i], where.c_str(), Given::Keep);
            if (raised())
                return true;
            shade_word(fields_of(o)[i] = made);
        }
        *out = wp(o);
        return true;
    }
    if (name == "index" || name == "count" || name.starts_with("__")) {
        list<Word> call;
        call.append(as_tuple_w(v));
        for (std::uint32_t k = 1; k < n; k++)
            call.append(args[k]);
        if (raised())
            return true;
        *out = dyn_callmethod_kw(items_of(call.object()), n, name, kws);
        return true;
    }
    return false;
}

// args[0].name(args[1]...), the last arguments by the keywords kws
Word add_note_of(Word e, Word note)
{
    if (any_kind(note) != A_OBJ || note.p->type != &StrObject::gc_type)
        return throw_text<TypeError>("add_note() argument must be str, not " + std::string(any_tp_name(note))), Word();
    return snakehead::exception_add_note(static_cast<BaseException*>(e.p), as_str(note)), wp(nullptr);
}

Word dyn_call_any(Word* x, std::uint32_t n, const Names& kws);
Word dyn_callmethod_kw(Word* args, std::uint32_t n, std::string_view name, const Names& kws)
{
    SNAKEHEAD_VM_DEFER(foreign(args[0]), defer(DOp::CallMethod, with_names(name, kws), args, n))
    const Word v = args[0];
    // the commonest calls, the number of their arguments right, before the checks of the others
    if (any_kind(v) == A_OBJ && kws.empty()) {
        if (v.p->type == &ListObject<Word>::gc_type) {
            auto l = list_at<Word>(v.p);
            if (n == 2 && name == "append") {
                l.append(args[1]);
                return wp(nullptr);
            }
            if (name == "pop" && l.size() != 0 && (n == 1 || (n == 2 && anyw::is_int48(args[1]))))
                return n == 1 ? l.pop() : l.pop(any_Int(args[1]));
            if (n == 3 && name == "insert" && anyw::is_int48(args[1])) {
                l.insert(any_Int(args[1]), args[2]);
                return wp(nullptr);
            }
        } else if (is_typed_ref(v.p)) {
            if (n == 2 && name == "append" && typed_ref_append(v.p, args[1]))
                return wp(nullptr);
            if (Word out; n == 1 && name == "pop" && typed_ref_pop(v.p, &out))
                return out;
        } else if (is_a_dict(v.p) && (n == 2 || n == 3) && name == "get") {
            const auto& table = static_cast<VDictA*>(v.p)->table;
            if (const Place p = place_of(table, args[1]); p.at != AnyTable::ask)
                return p.at >= 0 ? table.entries[static_cast<std::size_t>(p.at)].value : n == 3 ? args[2] : wp(nullptr);
            const Word* x = dict_a(v).find(AnyKey{args[1]});
            return x != nullptr ? *x : n == 3 ? args[2] : wp(nullptr);
        } else if (n == 2 && name == "add" && v.p->type == &set_class.gctype) {   // (a set made of a generator adds so)
            set_add(v.p, args[1]);
            return wp(nullptr);
        }
    }
    if (Word f; function_dicts.p != nullptr && any_kind(v) == A_OBJ && (v.p->type == &fn_class_gctype() || is_native_bound(v)) && function_attr(v, name, &f)) {
        shade_word(args[0] = f);
        return dyn_call_any(args, n, kws);
    }
    if (const VClass* c = script_class(v)) {
        if (const Func* f = called_method(c, name); f != nullptr && own_attr(c, v.p, name) == nullptr)
            return asked_by_name(f, [&] { return dyn_call(f, args, n, 1, kws); });
        Word fn = wp(nullptr);
        bool method = false;   // (a function given as a class attribute: the object is its first argument)
        const int i = field_of(c, name);
        if (is_property(c, name))   // o.p(x): what the getter gives, called
            fn = dyn_getattr(v, name);
        else if (Word w; i >= 0 && read_field(v.p, static_cast<std::uint32_t>(i), &w))   // a field holding a function
            fn = box_dynamic(w, c->image, c->field_types[static_cast<std::size_t>(i)]);
        else if (Word* x = extra_attr(c, v.p, name))
            fn = *x;
        else if (Word* slot = class_attr(c, name)) {
            fn = *slot;
            method = binds(fn);
        }
        else if (const Func* f = find_method(c, name))   // (hidden by a field that is not set)
            return dyn_call(f, args, n, 1, kws);
        else if (Word out; c->namedtuple && namedtuple_method(c, args, n, name, kws, &out))
            return out;
        else if (name == "add_note" && n == 2 && is_instance(v.p, &BaseException::descriptor))
            return add_note_of(v, args[1]);
        else if (name == "with_traceback" && n == 2 && is_instance(v.p, &BaseException::descriptor))
            return snakehead::dyn::with_traceback_of(to_any(v), to_any(args[1])), raised() ? Word() : v;
#if SNAKEHEAD_VM_LOADING
        else if (find_method(c, "_snk_getattr") != nullptr)   // (pytest.mark.skip(...))
            fn = dyn_getattr(v, name);
#endif
        else if (!asked_getattr(v, name, &fn))
            return no_method(v, name), Word();
        if (raised())
            return Word();
        list<Word> call;   // the callee, then the arguments
        call.append(fn);
        for (std::uint32_t k = method ? 0 : 1; k < n; k++)
            call.append(args[k]);
        return dyn_call_any(items_of(call.object()), method ? n + 1 : n, kws);
    }
    if (is_field_list(v)) {
        if (name == "append" && n == 2 && kws.empty()) {
            put_item(v, -1, args[1]);
            return wp(nullptr);
        }
        const std::int64_t size = list_size(v.p);
        if (name == "extend" && n == 2 && kws.empty() && any_kind(args[1]) == A_OBJ && is_list_object(args[1].p)) {
            splice_typed(v, snakehead::Bound(Int(size)), nullptr, Int(1), list_at<Word>(any_list_of(args[1].p)));
            return wp(nullptr);
        }
        if (name == "extend" && n == 2 && kws.empty() && (is_dyniter(args[1]) || is_gen(args[1]) || script_class(args[1]) != nullptr)) {
            auto* it = static_cast<DynIter*>(dyn_iter(args[1], true).p);   // each value appended as it comes
            if (raised() || !left_fits(it))
                return Word();
            for (Word x; !raised() && dyn_step(it, &x);)
                put_item(v, -1, x);
            return wp(nullptr);
        }
        if (name == "insert" && n == 3 && kws.empty() && any_kind(args[1]) == A_INT) {
            const snakehead::Bound at = slice_bound(args[1]);
            list<Word> one;
            one.append(args[2]);
            splice_typed(v, at, at, Int(1), one);
            return wp(nullptr);
        }
        if (name == "pop" && kws.empty() && (n == 1 || (n == 2 && anyw::is_int48(args[1])))) {
            const std::int64_t i = n == 1 ? -1 : position_of(args[1]), at = i < 0 ? i + size : i;
            if (at >= 0 && at < size) {
                const Word x = typed_ref_item(v.p, at);
                erase_typed(v, snakehead::Bound(Int(at)), snakehead::Bound(Int(at + 1)), Int(1));
                return x;
            }
        }
        if (name == "clear" && n == 1 && kws.empty()) {
            erase_typed(v, nullptr, nullptr, Int(1));
            return wp(nullptr);
        }
        if (DOp op; kws.empty() && snakehead::dyn::dunder_operation(name, n - 1, op) && (op == DOp::SetItem || op == DOp::DelItem)) {
            Word x[3] = {v, args[1], n > 2 ? args[2] : wp(nullptr)};   // on the list itself, not on its copy
            return dyn_exec(op, "", x, n);
        }
        if (snakehead::dyn::changes_list(name))
            return change_typed(v, [&](Word l) {
                list<Word> call;   // the list, then the arguments
                call.append(l);
                for (std::uint32_t k = 1; k < n; k++)
                    call.append(args[k]);
                return dyn_callmethod_kw(items_of(call.object()), n, name, kws);
            });
        args[0] = wp(any_list_of(v.p));
        return dyn_callmethod_kw(args, n, name, kws);
    }
    bool has_attributes = is_typebox(v);   // dict.fromkeys(xs), str.upper(s)
#if SNAKEHEAD_VM_LOADING
    has_attributes = has_attributes || is_module(v);   // (a module's function)
#endif
    if (Word x; function_dicts.p != nullptr && any_kind(v) == A_OBJ && v.p->type == &fn_class_gctype())
        has_attributes = function_attr(v, name, &x);
    if (has_attributes) {
        list<Word> call;
        call.append(dyn_getattr(v, name));
        if (raised())
            return Word();
        for (std::uint32_t k = 1; k < n; k++)
            call.append(args[k]);
        return dyn_call_any(items_of(call.object()), n, kws);
    }
    if (DOp op; kws.empty() && snakehead::dyn::dunder_operation(name, n - 1, op)
                && snakehead::dyn::has_builtin_method(any_type_name(v), name)) {
        Word x[3] = {v, n > 1 ? args[1] : wp(nullptr), n > 2 ? args[2] : wp(nullptr)};
        if (op == DOp::Contains)   // `x in xs` takes its operands the other way round
            std::swap(x[0], x[1]);
        const Word r = dyn_exec(op, "", x, n);
        if (raised())
            return Word();
        return op == DOp::Len ? box_int(iv(r)) : op == DOp::Contains || op == DOp::Eq || op == DOp::Ne ? box_bool(r.i != 0) : r;
    }
    const std::uint32_t npos = n - 1 - static_cast<std::uint32_t>(kws.size());
    if (const bool number = name == "to_bytes" && (any_kind(v) == A_INT || any_kind(v) == A_BOOL); number || is_bytes_w(v) || is_array_w(v)) {
        const snakehead::Any self = to_any(v);
        list<snakehead::Any> given;
        for (std::uint32_t i = 1; i < n; i++)
            given.append(to_any(args[i]));
        if (number)
            return from_any(snakehead::dyn::int_to_bytes(self, static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin(), npos,
                                                         kws.data(), kws.size(), bytes_host));
        (void)snakehead::dyn::check_method_args(self, name, npos, kws.size());
        if (raised())
            return Word();
        if (is_array_w(v)) {
            snakehead::Any out;
            if (!kws.empty())
                return throw_text<TypeError>("array." + std::string(name) + "() takes no keyword arguments"), Word();
            if (!snakehead::dyn::array_call(self, name, static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin(), npos, array_host, out))
                return no_method(v, name), Word();
            return raised() ? Word() : from_any(out);
        }
        snakehead::dyn::BytesResult r;
        if (!snakehead::dyn::bytes_call(self, name, static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin(), npos, kws.data(),
                                        kws.size(), bytes_host, r))
            return no_method(v, name), Word();
        if (raised())
            return Word();
        if (r.shape == snakehead::dyn::BytesResult::Value)
            return from_any(r.value);
        list<Word> parts;
        for (const snakehead::Any& p : r.parts)
            parts.append(from_any(p));
        return r.shape == snakehead::dyn::BytesResult::List ? wp(parts.object()) : tuple_of_list(parts.object());
    }
    SNAKEHEAD_VM_HOLD(v.p);   // (a method of a container's own)
    if (name == "update" && is_dict_w(v)) {   // d.update(other, k=v, ...)
        if (npos > 1)
            return throw_text<TypeError>("update expected at most 1 argument, got " + std::to_string(npos)), Word();
        if (npos == 1)
            dict_update(v, args[1]);
        for (std::size_t i = 0; i < kws.size() && !raised(); i++)
            dyn_setitem(v, of_str(str(kws[i])), args[1 + npos + i]);
        return wp(nullptr);
    }
    (void)snakehead::dyn::check_method_args(to_any(v), name, npos, kws.size());
    if (raised())
        return Word();
    if (any_kind(v) == A_OBJ && v.p->type == &StrObject::gc_type)
        return str_call(v, args, n, name, kws);
    if (!kws.empty()) {
        // list.sort(key=, reverse=), the one method with keyword arguments here yet
        if (name == "sort" && any_kind(v) == A_OBJ && is_any_list(v.p)
            && n == 1 + kws.size()) {
            Word key = wp(nullptr), reverse = box_bool(false);
            for (std::size_t i = 0; i < kws.size(); i++) {
                if (kws[i] == "key")
                    key = args[1 + i];
                else if (kws[i] == "reverse")
                    reverse = args[1 + i];
                else
                    return throw_text<TypeError>("sort() got an unexpected keyword argument '" + std::string(kws[i]) + "'"), Word();
            }
            const bool down = any_truth(reverse);
            if (!raised())
                dyn_sort(v.p, key, down);
            return wp(nullptr);
        }
        return throw_refused<TypeError>(std::string(any_tp_name(v)) + "." + std::string(name)
                              + "() with keyword arguments is not supported by Snakehead's dynamic code yet"), Word();
    }
    if (snakehead::dyn::NumberResult r; n == 1 && snakehead::dyn::number_method(to_any(v), name, r)) {
        if (!r.pair || raised())
            return from_any(r.value);
        Object* t = new_tuple(2, TREF_ANY);
        shade_word(fields_of(t)[0] = from_any(r.value));
        shade_word(fields_of(t)[1] = from_any(r.second));
        return wp(t);
    }
    if (any_kind(v) != A_OBJ)
        return no_method(v, name), Word();
    if (is_tuple_object(v.p)) {   // count and index
        if (name == "index")
            return index_of_value(args, n);
        if (name != "count")
            return no_method(v, name), Word();
        std::int64_t count = 0;
        for (std::int64_t i = first_like(v.p, 0, args[1]); i < tuple_size(v.p); i = first_like(v.p, i + 1, args[1]))
            if (item_equal(fields_of(v.p)[i], args[1]))
                count++;
            else if (raised())
                return Word();
        return box_int(count);
    }
    if (is_range(v) && (name == "index" || name == "count") && any_kind(args[1]) == A_OBJ) {   // (by ==, one after another)
        Word items[2] = {dyn_aslist(v), args[1]};
        if (raised())
            return Word();
        if (name == "index" && !dyn_contains(items[0], args[1]) && !raised())
            return throw_text<ValueError>("sequence.index(x): x not in sequence"), Word();
        return raised() ? Word() : dyn_callmethod(items, 2, name);
    }
    if (is_range(v) && (name == "index" || name == "count")) {
        const bool in = dyn_contains(v, args[1]);
        if (raised())
            return Word();
        if (name == "count")
            return box_int(in ? 1 : 0);
        if (!in)
            return throw_text<ValueError>(any_kind(args[1]) != A_INT && any_kind(args[1]) != A_BOOL ? "sequence.index(x): x not in sequence" : "range.index(x): x not in range"), Word();
        const auto* r = static_cast<const DynIter*>(v.p);
        const std::int64_t at = any_kind(args[1]) == A_FLOAT ? static_cast<std::int64_t>(any_float(args[1])) : index_of(args[1]);
        return box_int((at - r->index) / r->step);
    }
    if (set_view(v) && name == "isdisjoint")
        return box_bool(set_used(view_and(v, args[1])) == 0);   // (or pending)
    Word out;
    out.u = 0;
    if (is_any_list(v.p)) {
        auto l = list_at<Word>(v.p);
        if (name == "append" && n == 2) {
            l.append(args[1]);
            return out;
        }
        if (name == "index")
            return index_of_value(args, n);
        if (name == "count" || name == "remove") {
            std::int64_t count = 0;
            for (std::int64_t i = first_like(v.p, 0, args[1]); i < l.size().value(); i = first_like(v.p, i + 1, args[1])) {
                if (item_equal(l.unchecked(i), args[1])) {
                    if (name == "remove") {
                        if (i < l.size().value())   // (an __eq__ may have shortened it)
                            (void)l.pop(Int(i));
                        return out;
                    }
                    count++;
                } else if (raised())
                    return out;
            }
            if (name == "count")
                return box_int(count);
            return throw_text<ValueError>("list.remove(x): x not in list"), Word();
        }
        if (name == "sort") {   // a stable merge sort by <, CPython's order
            if (n != 1)
                return throw_text<TypeError>("sort() takes no positional arguments"), Word();
            dyn_sort(v.p, wp(nullptr), false);
            return out;
        }
        if (name == "insert" && n == 3) {
            const Word at = wi(need_int(args[1]));
            if (raised())
                return Word();
            l.insert(iv(at), args[2]);
            return wp(nullptr);
        }
        if (name == "extend" && n == 2) {
            if (is_dyniter(args[1]) || is_gen(args[1]) || script_class(args[1]) != nullptr) {   // each value appended as it comes
                auto* it = static_cast<DynIter*>(dyn_iter(args[1], true).p);
                if (raised() || !left_fits(it))
                    return Word();
                for (Word x; dyn_step(it, &x);)
                    l.append(x);
                return out;
            }
            Object* src = dyn_aslist(args[1]).p;   // any iterable
            if (raised())
                return Word();
            const std::int64_t m = list_size(src);
            for (std::int64_t i = 0; i < m; i++)
                l.append(list_get(src, i));
            return out;
        }
        if (name == "pop" || name == "reverse" || name == "clear" || name == "copy") {
            const Word at = wi(n > 1 ? need_int(args[1]) : 0);
            if (raised())
                return Word();
            if (name == "pop")
                return n > 1 ? l.pop(iv(at)) : l.pop();
            if (name == "copy")
                return wp(list_copy(v.p));
            name == "reverse" ? l.reverse() : l.clear();
            return wp(nullptr);
        }
        return no_method(v, name), Word();
    }
    if (is_set(v)) {   // CPython's set methods (setobject.c), their orders its
        Object* so = v.p;
        if (is_frozenset_object(so) && !snakehead::dyn::has_builtin_method("frozenset", name))
            return no_method(v, name), Word();
        if (name == "add" && n == 2) {
            set_add(so, args[1]);
            return wp(nullptr);
        }
        if (name == "discard" && n == 2) {
            set_discard(so, args[1]);
            return wp(nullptr);
        }
        if (name == "remove" && n == 2) {
            if (!set_discard(so, args[1]) && !raised())
                return throw_key(args[1]), Word();
            return wp(nullptr);
        }
        if (name == "pop" && n == 1)
            return set_pop(so);
        if (name == "clear" && n == 1) {
            set_clear(so);
            return wp(nullptr);
        }
        if (name == "copy" && n == 1)
            return is_frozenset_object(so) ? v : wp(set_copy(so));
        if (name == "update") {
            for (std::uint32_t i = 1; i < n && !raised(); i++)
                set_update(so, args[i]);
            return wp(nullptr);
        }
        if (name == "union") {
            const bool first = n > 1 && is_set(args[1]);
            Object* r = first ? set_union(so, args[1].p) : set_copy(so);
            if (raised())
                return Word();
            for (std::uint32_t i = first ? 2 : 1; i < n && !raised(); i++)
                if (!(is_set(args[i]) && args[i].p == so))
                    set_update(r, args[i]);
            return wp(like(so, r));
        }
        if (name == "intersection") {
            Object* r = so;
            for (std::uint32_t i = 1; i < n && !raised(); i++)
                r = set_intersection(r, args[i]);
            return wp(like(so, n == 1 ? set_copy(so) : r));
        }
        if (name == "difference") {
            if (n == 1)
                return wp(like(so, set_copy(so)));
            Object* r = set_difference(so, args[1]);
            if (raised())
                return Word();
            for (std::uint32_t i = 2; i < n && !raised(); i++)
                set_difference_update(r, args[i]);
            return wp(like(so, r));
        }
        if (name == "symmetric_difference" && n == 2) {
            const Word other = is_set(args[1]) ? args[1] : wp(set_of(args[1]));
            if (raised())
                return Word();
            return wp(like(so, set_symmetric_difference(so, other)));
        }
        if (name == "intersection_update") {
            Object* r = so;
            for (std::uint32_t i = 1; i < n; i++) {
                r = set_intersection(r, args[i]);
                if (raised())
                    return Word();
            }
            if (r != so)   // its table becomes the result's (set_swap_bodies)
                for (int f : {SF_TABLE, SF_FILL, SF_USED, SF_MASK})
                    shade_word(sf(so)[f] = sf(r)[f]);
            return wp(nullptr);
        }
        if (name == "difference_update") {
            for (std::uint32_t i = 1; i < n && !raised(); i++)
                set_difference_update(so, args[i]);
            return wp(nullptr);
        }
        if (name == "symmetric_difference_update" && n == 2) {
            set_symmetric_difference_update(so, args[1]);
            return wp(nullptr);
        }
        if (name == "issubset" && n == 2)
            return box_bool(set_issubset(so, args[1]));
        if (name == "issuperset" && n == 2)
            return box_bool(set_issuperset(so, args[1]));
        if (name == "isdisjoint" && n == 2)
            return box_bool(set_isdisjoint(so, args[1]));
        return no_method(v, name), Word();
    }
    if (is_dict_a(v)) {
        auto d = dict_a(v);
        if (name == "get" && (n == 2 || n == 3)) {
            Word* x = d.find(AnyKey{args[1]});
            return x != nullptr ? *x : (n == 3 ? args[2] : wp(nullptr));
        }
        if (name == "pop" && (n == 2 || n == 3)) {
            auto& table = static_cast<VDictA*>(v.p)->table;
            if (const Place p = place_of(table, args[1]); p.at >= 0) {
                const Word was = table.entries[static_cast<std::size_t>(p.at)].value;
                table.remove_at(p.at);
                return was;
            }
            return n == 3 ? d.pop(AnyKey{args[1]}, args[2]) : d.pop(AnyKey{args[1]});
        }
        if (name == "setdefault" && (n == 2 || n == 3))
        {
            if (v.p->type == &VDictA::gc_type)
                return d.setdefault(AnyKey{args[1]}, n == 3 ? args[2] : wp(nullptr));
            if (Word* const there = d.find(AnyKey{args[1]}); there != nullptr || raised())   // (what is given is not kept then)
                return raised() ? Word() : *there;
            if (Word x = n == 3 ? args[2] : wp(nullptr); held_as_is(v.p, args[1], &x))
                return d.setdefault(AnyKey{args[1]}, x);
            if (raised())
                return Word();
            Word x = n == 3 ? args[2] : wp(nullptr);
            if (!check_dict_a_key(v.p, args[1], &x))
                return Word();
            x = value_for_dict(v.p, x);
            return raised() ? Word() : d.setdefault(AnyKey{args[1]}, x);
        }
        if (name == "keys" && n == 1)
            return new_dview(v, 0);
        if (name == "values" && n == 1)
            return new_dview(v, 1);
        if (name == "items" && n == 1)
            return new_dview(v, 2);
        if (name == "clear" && n == 1) {
            d.clear();
            return wp(nullptr);
        }
        if (name == "copy" && n == 1)
            return wp(d.copy().object());
        if (name == "drop_first" && n == 1) {   // functools.lru_cache's lookup
            d.drop_first();
            return wp(nullptr);
        }
        if (name == "to_end" && n == 2) {   // ... in a program with threads
            d.to_end(AnyKey{args[1]});
            return wp(nullptr);
        }
        if (name == "popitem" && n == 1) {
            if (d.size().value() == 0)
                return throw_text<KeyError>("popitem(): dictionary is empty"), Word();
            Object* t = new_tuple(2, TREF_ANY);   // (first: it may collect)
            const auto e = d.popitem();
            shade_word(fields_of(t)[0] = e.first.w);
            shade_word(fields_of(t)[1] = e.second);
            return wp(t);
        }
        return no_method(v, name), Word();
    }
    if (is_dict_s(v.p)) {
        auto d = dict<str, Word>::of_object(static_cast<VDictS*>(v.p));
        auto key_of = [&](Word k) {
            if (any_kind(k) != A_OBJ || k.p->type != &StrObject::gc_type)
                return throw_refused<TypeError>(std::string("a dict of dynamic code takes str keys (Snakehead), not ") + any_tp_name(k)), str();
            return as_str(k);
        };
        if (name == "get" && (n == 2 || n == 3)) {
            if (any_kind(args[1]) != A_OBJ || args[1].p->type != &StrObject::gc_type)
                return n == 3 ? args[2] : wp(nullptr);
            Word* x = d.find(as_str(args[1]));
            return x != nullptr ? value_of_dict(v.p, *x) : (n == 3 ? args[2] : wp(nullptr));
        }
        if ((name == "pop" || name == "setdefault") && (n == 2 || n == 3)) {
            if (name == "pop" && (any_kind(args[1]) != A_OBJ || args[1].p->type != &StrObject::gc_type))   // (no key of it)
                return n == 3 ? args[2] : (throw_key(args[1]), Word());
            const str key = key_of(args[1]);
            if (raised())
                return Word();
            if (const Word* const x = d.find(key); x != nullptr)
                (void)value_of_dict(v.p, *x);
            else if (name == "setdefault") {
                const Word made = value_for_dict(v.p, n == 3 ? args[2] : wp(nullptr));
                return raised() ? Word() : d.setdefault(key, made);
            }
            if (name == "setdefault")
                return d.setdefault(key, wp(nullptr));
            return n == 3 ? d.pop(key, args[2]) : d.pop(key);
        }
        if (name == "keys" || name == "values" || name == "items") {
            return new_dview(v, name == "keys" ? 0 : name == "values" ? 1 : 2);
        }
        if (name == "clear" && n == 1) {
            d.clear();
            return out;
        }
        if (name == "copy" && n == 1)
            return wp(d.copy().object());
        if (name == "popitem" && n == 1) {
            if (d.size().value() == 0)
                return throw_text<KeyError>("popitem(): dictionary is empty"), Word();
            Object* t = new_tuple(2, TREF_ANY);   // (first: it may collect)
            const auto e = d.popitem();
            shade_word(fields_of(t)[0] = of_str(e.first));
            shade_word(fields_of(t)[1] = value_of_dict(v.p, e.second));
            return wp(t);
        }
        return no_method(v, name), Word();
    }
    if (is_gen(v) && (name == "send" || name == "throw" || name == "close")) {
        if (name == "send" && n == 2)
            return gen_send(static_cast<GenObj*>(static_cast<Object*>(v.p)), args[1]);
        auto* const g = static_cast<GenObj*>(static_cast<Object*>(v.p));
        if (name == "close" && n == 1)
            return gen_close(g);
        if (name == "throw" && (n == 1 || n > 4))
            return throw_text<TypeError>(n == 1 ? "throw expected at least 1 argument, got 0" : "throw expected at most 3 arguments, got " + std::to_string(n - 1)), Word();
        if (name == "throw") {
            const Word e = args[1];
            // (the signature of old, throw(type, value, traceback): the exception made is a call's of the class)
            if (n == 4 && any_kind(args[3]) != A_NONE)
                return throw_refused<TypeError>("throw() with a traceback is not supported in dynamic code yet"), Word();
            if (n > 2 && any_kind(args[2]) != A_NONE) {
                if (any_kind(e) != A_OBJ || is_typebox(e) || !is_instance(e.p, &BaseException::descriptor))
                    return throw_refused<TypeError>("throw() of a class and a value is not supported in dynamic code yet: give it an exception"), Word();
                return throw_text<TypeError>("instance exception may not have a separate value"), Word();
            }
            if (is_typebox(e))   // (a class written in the call is made an exception by the compiler)
                return throw_refused<TypeError>("throw() of a class that is a value is not supported in dynamic code yet: give it an exception"), Word();
            if (any_kind(e) != A_OBJ || !is_instance(e.p, &BaseException::descriptor))
                return throw_text<TypeError>("exceptions must be classes or instances deriving from BaseException, not " + std::string(any_tp_name(e))), Word();
            return gen_throw(g, static_cast<BaseException*>(e.p));
        }
        return throw_refused<TypeError>(std::string(name) + "() of a generator with these arguments by dynamic code is not supported yet"), Word();
    }
    if (name == "add_note" && n == 2 && any_kind(v) == A_OBJ && is_instance(v.p, &BaseException::descriptor))
        return add_note_of(v, args[1]);
    if (name == "with_traceback" && n == 2 && any_kind(v) == A_OBJ && is_instance(v.p, &BaseException::descriptor))
        return snakehead::dyn::with_traceback_of(to_any(v), to_any(args[1])), raised() ? Word() : v;
    return no_method(v, name), Word();
}

// The next value of generator g, boxed by what it yields: false when it finished or raised (pending). It runs in a
// nested dispatch loop, as call_function runs a function.
Word execute(int stop);
bool unwind(int stop);
// g's next value; false at its end, *out then what it returned, an Any (None once it had ended before)
// (`sent`: what g.send() passes; `thrown`: raised where it is suspended, by g.throw() and g.close())
// (`raw`: the value as g's own registers have it, for typed code)
#if SNAKEHEAD_VM_JIT
}  // namespace
namespace jit {
int gen_run(void* gen, Word* base, const Word* sent, Word* v);   // (mir.inc)
}
namespace {
#endif
bool gen_next(GenObj* g, Word* out, const Word* sent = nullptr, BaseException* thrown = nullptr, bool raw = false)
{
    if (g->state == G_FINISHED) {
        out->u = 0;
        return false;
    }
    if (g->state == G_RUNNING) {
        snakehead::detail::already_executing();
        return false;
    }
    Word* base = nframes > 0 ? frames[nframes - 1].base + frames[nframes - 1].fn->nregs : regs;
    if (too_deep(g->fn) || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS) {
        raise_recursion();
        return false;
    }
    const int stop = nframes;
    Word v;
    v.u = 0;
#if SNAKEHEAD_VM_JIT
    const int ran = thrown == nullptr && g->exc == nullptr && (g->state == G_SUSPENDED || sent == nullptr) ? jit::gen_run(g, base, sent, &v) : 0;
#else
    constexpr int ran = 0;
#endif
    if (ran != 0) {   // (1: to its next yield or its end; 2: left on the way; 3: ... as it raised)
        if (ran == 3 && !unwind(stop))
            return false;
        if (ran != 1)
            v = execute(stop);
    } else {
    std::memcpy(static_cast<void*>(base), g->regs(), g->nregs * sizeof(Word));
    if (g->state == G_SUSPENDED && g->send_reg != 0xffff)
        base[g->send_reg].u = sent != nullptr ? sent->u : 0;   // x = yield v: None, as next() sends
    g->resumed_none = sent == nullptr;
    if (base + g->nregs > regs_used)
        regs_used = base + g->nregs;
    g->state = G_RUNNING;
    gen_resumed(g);
    frames[nframes++] = Frame{g->fn, g->fn->code + g->pc, base, 0, M_NEXT, g};
    if (thrown != nullptr) {   // (as RESUME does: at its YIELD, with what it handles there as the context)
        frames[nframes - 1].ip--;
        BaseException* const h = ctx().handling;
        ctx().handling = g->exc;
        snakehead::raise(thrown);
        ctx().handling = h;
        if (!unwind(stop))
            return false;
    }
    v = execute(stop);
    }
    if (raised())
        return false;
    if (raw) {
        *out = v;
        return g->state != G_FINISHED;
    }
    if (g->state == G_FINISHED) {
        const std::uint32_t t = g->fn->gtype;
        if (t == 0 || g->fn->image->types[t - 1].tag == T_NONE)
            out->u = 0;
        else
            *out = box_dynamic(v, g->fn->image, t - 1);
        return false;
    }
    *out = g->fn->ytype == 0 ? v : box_dynamic(v, g->fn->image, g->fn->ytype - 1);
    return !raised();
}

bool is_gen(Word w) { return any_kind(w) == A_OBJ && w.p->type == &gen_class_gctype(); }

// The StopIteration of a generator that ended, with what it returned (gen_next)
void gen_ended(Word returned)
{
    auto* const stop = make<StopIteration>();
    if (any_kind(returned) != A_NONE) {
        tuple_of<snakehead::Any> args;
        args.append(argument_over(returned));
        stop->set_args(args.object());
    }
    snakehead::raise(stop);
}

// Whether what an Any sends g is of another type there (a YIELD whose value is an Any has 2 in C)
bool converts_sent(const GenObj* g) { return g->state == G_SUSPENDED && g->send_reg != 0xffff && opC(g->fn->code[g->pc - 1]) != 2; }

// ... and the Any v as that: the type of the variable the yield is assigned to
Word sent_as(const GenObj* g, Word v)
{
    std::size_t k = 0;
    while (k < g->fn->rtypes.size() && g->fn->rtypes[k].reg != g->send_reg)
        k++;
    if (k == g->fn->rtypes.size())
        return throw_refused<TypeError>("send() to this generator by dynamic code is not supported yet (assign the yield's value to a variable of its own)"), Word();
    return dyn_convert(v, g->fn->image, g->fn->rtypes[k].type(), "send()", Given::Keep);
}

// g.send(v): v becomes what the yield gives, a value of the variable's type
Word gen_send(GenObj* g, Word v)
{
    if (g->state == G_CREATED && any_kind(v) != A_NONE)
        return throw_text<TypeError>("can't send non-None value to a just-started generator"), Word();
    if (converts_sent(g)) {
        v = sent_as(g, v);
        if (raised())
            return Word();
    }
    Word out;
    if (gen_next(g, &out, &v))
        return out;
    return raised() ? Word() : (gen_ended(out), Word());
}

// g.throw(e)
Word gen_throw(GenObj* g, BaseException* e)
{
    if (g->state == G_CREATED || g->state == G_FINISHED) {   // e with no context of the caller's
        finish_gen(g);
        BaseException* const h = ctx().handling;
        ctx().handling = nullptr;
        snakehead::raise(e);
        ctx().handling = h;
        return Word();
    }
    Word out;
    if (gen_next(g, &out, nullptr, e))
        return out;
    return raised() ? Word() : (gen_ended(out), Word());
}
// g.close(): what the generator returned, where it caught the GeneratorExit
Word gen_close(GenObj* g)
{
    if (g->state == G_CREATED || g->state == G_FINISHED)
        return finish_gen(g), Word();
    Word out;
    if (gen_next(g, &out, nullptr, make<GeneratorExit>()))
        return throw_text<RuntimeError>("generator ignored GeneratorExit"), Word();
    if (!raised())
        return out;
    if (snakehead::raised_is<GeneratorExit>())
        snakehead::take_raised();
    return Word();
}

// callable(v)
bool callable_w(Word v)
{
    const VClass* c = script_class(v);
    return (any_kind(v) == A_OBJ && v.p->type == &fn_class_gctype()) || is_native_bound(v) || is_typebox(v)
           || (c != nullptr && find_method(c, "__call__") != nullptr);
}

// for x in v of dynamic code: a DynIter, which RESUME steps (vm.cpp): a list walked by index
// as it is now (as CPython walks it), a snapshot of a str's characters or a dict's keys, or a
// generator, resumed one value at a time
Word new_dyniter(Word src, DynIterKind kind, std::int64_t index)
{
    const DynIterName n = dyniter_name(kind);
    return wp(new_dyniter_of(dyniter_classes[n.at], n.name, src, kind, index));
}

// iter(v): an iterator is itself, and so is an object with a __next__, or `stepped` a DynIter
// over it
Word dyn_iter(Word v, bool stepped)
{
    if (is_field_list(v) && is_gone(v.p) && ref_part(v.p).loose)   // (the loop costs more than that: touch_ref)
        loosen(v.p);
    SNAKEHEAD_VM_DEFER(foreign(v), iter_foreign(v))
    if (is_dyniter(v))
        return v;
    if (Word members; enum_members(v, &members))
        return dyn_iter(enum_list(members), stepped);   // (or pending)
    if (script_class(v) != nullptr) {
        Word it;
        if (dunder(v, "__iter__", nullptr, 0, &it)) {
            if (raised())
                return Word();
            if (is_dyniter(it))
                return it;
            if (is_gen(it))
                return stepped ? new_dyniter(it, DI_GEN, 0) : it;
            if (!has_method(it, "__next__"))
                return throw_text<TypeError>(std::string("iter() returned non-iterator of type '") + any_tp_name(it) + "'"), Word();
            return stepped ? new_dyniter(it, DI_NEXT, 0) : it;
        }
        if (has_method(v, "__getitem__"))
            return new_dyniter(v, DI_GETITEM, 0);
    }
    if (is_range(v)) {
        const auto* r = static_cast<const DynIter*>(v.p);
        DynIter* it = new_dyniter_of(dyniter_classes[6], "range_iterator", wp(nullptr), DI_RANGE, r->index);
        it->stop = r->stop;
        it->step = r->step;
        return wp(it);
    }
    if (is_gen(v))
        return stepped ? new_dyniter(v, DI_GEN, 0) : v;
    if (is_set(v) || is_dict_w(v) || is_dview(v)) {
        const Word over = is_dview(v) ? fields_of(v.p)[0] : v;
        auto* it = new_dyniter_of(dyniter_classes[0], "iterator", over, is_set(v) ? DI_SET : DI_DICT, 0);
        it->mode = is_dview(v) ? dview_kind(v.p) : 0;
        it->stop = it->step = is_set(v) ? set_used(v.p) : is_dict_a(over) ? static_cast<VDictA*>(over.p)->table.used : static_cast<VDictS*>(over.p)->table.used;
        return wp(it);
    }
    const Word items = (any_kind(v) == A_OBJ && is_list_object(v.p)) || is_bytes_w(v) || is_array_w(v) ? v : dyn_aslist(v);
    return raised() ? Word() : new_dyniter(items, DI_SEQ, 0);
}

// a step over a dict by position in its entries (CPython's dictiter)
template <class D, class KeyWord>
bool dict_step(DynIter* it, D* d, KeyWord key_word, Word* out)
{
    const auto& t = d->table;
    if (it->stop != t.used) {
        it->stop = -1;   // (it raises again at a later step)
        return throw_text<RuntimeError>("dictionary changed size during iteration"), false;
    }
    std::int64_t i = std::max(it->index, static_cast<std::int64_t>(t.front));
    const auto size = static_cast<std::int64_t>(t.entries.size());
    if (it->back) {   // (CPython's dictreviter: no "keys changed")
        i = std::min(it->index, size - 1);
        while (i >= 0 && !t.entries[static_cast<std::size_t>(i)].live)
            --i;
    } else {
        while (i < size && !t.entries[static_cast<std::size_t>(i)].live)
            ++i;
    }
    const bool more = i >= 0 && i < size;
    if (!more || (it->step == 0 && !it->back)) {
        it->src = wp(nullptr);   // ended
        if (more)
            return throw_text<RuntimeError>("dictionary keys changed during iteration"), false;
        return false;
    }
    it->index = i + (it->back ? -1 : 1);
    it->step--;
    const auto e = t.entries[static_cast<std::size_t>(i)];
    if (it->mode == 2) {
        Object* const p = it->apart && it->count.p != nullptr ? it->count.p : new_tuple(2, TREF_ANY);
        shade_word(fields_of(p)[0] = key_word(e.key));
        shade_word(fields_of(p)[1] = to_w(e.value));
        *out = wp(p);
        if (it->apart)
            shade_word(it->count = *out);
    } else
        *out = it->mode == 0 ? key_word(e.key) : to_w(e.value);
    return true;
}

// The function of a map() or a filter() called for a step: false where it raised, a StopIteration
// taken: the end of a loop over the iterator (which may go on after it, as CPython's)
bool step_call(DynIter* it, Word* x, std::uint32_t n, Word* out)
{
    *out = dyn_call_any(x, n, {});
    if (!raised())
        return true;
    if (!snakehead::raised_is<StopIteration>())
        return false;
    shade_word(it->count = wp(snakehead::take_raised()->args()));   // (for a next(): its StopIteration has them)
    return false;
}

bool dyn_step(DynIter* it, Word* out);

// zip() and map() with strict=True, whose iterators are the tuple's items from `from` on: number `ended` was the first
// at its end; ValueError unless all are
void ends_together(Object* its, std::int64_t from, std::int64_t ended, const char* name)
{
    std::int64_t other = ended;
    if (ended == 0) {
        const std::int64_t n = tuple_size(its) - from;
        for (other = 1; other < n; other++) {
            Word more;
            if (dyn_step(static_cast<DynIter*>(fields_of(its)[from + other].p), &more))
                break;
            if (raised())
                return;
        }
        if (other == n)
            return;
    }
    throw_text<ValueError>(snakehead::dyn::uneven_text(name, static_cast<std::size_t>(other), ended != 0));
}

// the next value of an iterator: false at its end, or with an exception pending
// dyn_step for a loop that takes each value apart at once and does nothing else with it (RESUME's bit 0x200): the pairs of a
// dict's items are one tuple, again and again
bool step_apart(DynIter* it, Word* out)
{
    it->apart = true;
    const bool more = dyn_step(it, out);
    it->apart = false;
    return more;
}
bool dyn_step(DynIter* it, Word* out)
{
    switch (it->kind) {
    case DI_DICT:
        if (it->src.p == nullptr)
            return false;
        SNAKEHEAD_VM_DEFER(foreign(it->src), step_foreign_dict(it, out))
        return is_dict_a(it->src) ? dict_step(it, static_cast<VDictA*>(it->src.p), [](const AnyKey& k) { return k.w; }, out)
                                  : dict_step(it, static_cast<VDictS*>(it->src.p), [](const str& k) { return of_str(k); }, out);
    case DI_SET: {   // (CPython's setiter)
        Object* s = it->src.p;
        if (s == nullptr)
            return false;
        SNAKEHEAD_VM_DEFER(foreign(it->src), step_foreign_set(it, out))
        if (it->stop != set_used(s)) {
            it->stop = -1;
            return throw_text<RuntimeError>("Set changed size during iteration"), false;
        }
        const auto mask = static_cast<std::int64_t>(sf(s)[SF_MASK].u);
        std::int64_t i = it->index;
        while (i <= mask && (st(s)[2 * i].u == SLOT_EMPTY || st(s)[2 * i].u == SLOT_DUMMY))
            ++i;
        it->index = i + 1;
        if (i > mask) {
            it->src = wp(nullptr);
            return false;
        }
        *out = st(s)[2 * i];
        return true;
    }
    case DI_SEQ:
        if (it->index < 0)   // (it ended: a list appended to stays ended)
            return false;
        if (is_typed_ref(it->src.p))
            if (Word at; (at.u = anyw::int_tag | (static_cast<std::uint64_t>(it->index) & anyw::payload), typed_ref_get(it->src.p, at, out))) {
                it->index += it->back ? -1 : 1;
                return true;
            }
        if (is_array(it->src.p)) {   // (read as it is now)
            snakehead::Any x;
            if (!snakehead::dyn::array_read(to_any(it->src), it->index, x)) {
                it->index = -1;
                return false;
            }
            *out = from_any(x);
            it->index += it->back ? -1 : 1;
            return true;
        }
        if (is_bytes_like(it->src.p)) {   // (a bytearray read as it is now)
            const std::string_view b = bview(it->src).view();
            if (it->index >= static_cast<std::int64_t>(b.size())) {
                it->index = -1;
                return false;
            }
            *out = box_int(static_cast<std::int64_t>(static_cast<unsigned char>(b[static_cast<std::size_t>(it->index)])));
            it->index += it->back ? -1 : 1;
            return true;
        }
        if (it->index >= list_size(it->src.p)) {
            it->index = -1;
            if (snakehead::dyn::is_lent(it->src.p))
                snakehead::dyn::check_kept(it->src.p);
            return false;
        }
        *out = any_of_element(it->src.p, it->index);
        it->index += it->back ? -1 : 1;
        return true;
    case DI_GETITEM:
    case DI_NEXT: {
        SNAKEHEAD_VM_DEFER(foreign(it->src), next_foreign(it->src, out))
        if (it->index < 0)
            return false;
        const Func* f = find_method(script_class(it->src), it->kind == DI_NEXT ? "__next__" : "__getitem__");
        Word args[2] = {it->src, wp(nullptr)};
        Word r;
        if (it->kind == DI_GETITEM && (f->nparams != 2 || f->ptypes.size() < 2 || f->ptypes[1] == 0 || (f->params.size() > 1 && f->params[1].kind > 1))) {
            args[1] = box_int(it->index);
            r = dyn_call(f, args, 2, 1);   // (__getitem__(self, *i), one with defaults: bound as any call)
        } else {
            if (it->kind == DI_GETITEM)
                args[1] = dyn_convert(box_int(it->index), f->image, f->ptypes[1] - 1, nullptr, Given::Read);
            if (raised())
                return false;
            r = call_function(f, args, it->kind == DI_NEXT ? 1 : 2);
            if (!raised() && f->rtype != 0)
                r = box_dynamic(r, f->image, f->rtype - 1);
        }
        if (!raised()) {
            it->index += it->kind != DI_GETITEM ? 0 : it->back ? -1 : 1;
            *out = r;
            return true;
        }
        if (!snakehead::raised_is<StopIteration>() && !(it->kind == DI_GETITEM && snakehead::raised_is<IndexError>()))
            return false;
        BaseException* const stop = snakehead::take_raised();
        if (it->kind == DI_GETITEM)
            it->index = -1;
        else
            shade_word(it->count = wp(stop->args()));   // (as step_call's)
        return false;
    }
    case DI_CALL: {
        if (it->index < 0)
            return false;
        const Word f = fields_of(it->src.p)[0];
        if (any_kind(f) == A_OBJ && f.p->type == &fn_class_gctype())
            *out = dyn_call_value(f, nullptr, 0);
        else {   // (a type, a method, an object with a __call__)
            Word call[1] = {f};
            *out = dyn_call_any(call, 1, no_names);
        }
        if (raised()) {   // (f's StopIteration ends the iterator)
            if (!snakehead::raised_is<StopIteration>())
                return false;
            snakehead::take_raised();
            it->index = -1;
            return false;
        }
        if (dyn_compare(DOp::Eq, *out, fields_of(it->src.p)[1]))
            it->index = -1;
        return it->index >= 0 && !raised();
    }
    case DI_GEN: return gen_next(static_cast<GenObj*>(static_cast<Object*>(it->src.p)), out);
    case DI_RANGE:
        if (it->step > 0 ? it->index >= it->stop : it->index <= it->stop)
            return false;
        *out = box_int(it->index);
        // (after the last one, which may be near the end of 64 bits, stop itself)
        if (it->step > 0)
            it->index = static_cast<std::uint64_t>(it->stop) - static_cast<std::uint64_t>(it->index) > static_cast<std::uint64_t>(it->step) ? it->index + it->step : it->stop;
        else
            it->index = static_cast<std::uint64_t>(it->index) - static_cast<std::uint64_t>(it->stop) > 0 - static_cast<std::uint64_t>(it->step) ? it->index + it->step : it->stop;
        return true;
    case DI_ENUM: {
        Word x;
        if (!dyn_step(static_cast<DynIter*>(it->src.p), &x))
            return false;
        Object* t = new_tuple(2, TREF_ANY);
        shade_word(fields_of(t)[0] = it->count);
        it->count = snakehead::shaded(box_int(any_Int(it->count) + Int(1)));
        shade_word(fields_of(t)[1] = x);
        *out = wp(t);
        return true;
    }
    case DI_ZIP: {
        const std::int64_t n = tuple_size(it->src.p);
        if (n == 0)
            return false;
        Object* t = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
        for (std::int64_t i = 0; i < n; i++)
            if (!dyn_step(static_cast<DynIter*>(fields_of(it->src.p)[i].p), &fields_of(t)[i])) {
                if (it->mode == strict_mode && !raised())
                    ends_together(it->src.p, 0, i, "zip");
                return false;
            }
        *out = wp(t);
        return true;
    }
    case DI_MAP: {   // the function, then the iterators
        it->count = wp(nullptr);
        const std::int64_t n = tuple_size(it->src.p);
        list<Word> call;
        call.append(fields_of(it->src.p)[0]);
        for (std::int64_t i = 1; i < n; i++) {
            Word v;
            if (!dyn_step(static_cast<DynIter*>(fields_of(it->src.p)[i].p), &v)) {
                if (it->mode == strict_mode && !raised())
                    ends_together(it->src.p, 1, i - 1, "map");
                return false;
            }
            call.append(v);
        }
        return step_call(it, items_of(call.object()), static_cast<std::uint32_t>(n), out);
    }
    case DI_FILTER: {
        it->count = wp(nullptr);
        const Word f = fields_of(it->src.p)[0];
        while (dyn_step(static_cast<DynIter*>(fields_of(it->src.p)[1].p), out)) {
            Word call[2] = {f, *out}, kept = *out;
            if (any_kind(f) != A_NONE && !step_call(it, call, 2, &kept))
                return false;
            if (any_truth(kept) || raised())
                return !raised();
        }
        return false;
    }
    }
    return false;
}

// the list a for loop of dynamic code walked before DynIter, and list(x)
Word dyn_aslist(Word v, const char* no_items)   // (no_items: not_iterable's text)
{
    SNAKEHEAD_VM_DEFER(foreign(v), list_of_foreign(v))
    const AnyKind k = any_kind(v);
    if (k == A_OBJ && is_list_object(v.p))
        return wp(any_list_of(v.p));
    v = as_tuple_w(v);
    if (raised())
        return Word();
    if (is_tuple_w(v))
        return wp(list_of_tuple(v.p));
    if (Word members; enum_members(v, &members))
        return enum_list(members);
    if (k == A_OBJ && v.p->type == &StrObject::gc_type) {
        list<Word> out;
        const str s = as_str(v);
        const std::int64_t n = s.size().value();
        for (std::int64_t i = 0; i < n; i++)
            out.append(of_str(s[Int(i)]));
        return wp(out.object());
    }
    if (is_array_w(v)) {
        list<Word> out;
        for (const snakehead::Any& x : snakehead::dyn::array_items(to_any(v)))
            out.append(from_any(x));
        return wp(out.object());
    }
    if (is_bytes_w(v)) {
        list<Word> out;
        for (const char c : bview(v).view())
            out.append(box_int(static_cast<std::int64_t>(static_cast<unsigned char>(c))));
        return wp(out.object());
    }
    if (is_dict_a(v))
        return dict_a_list(v, 0);
    if (is_set(v))
        return set_list(v.p);
    if (is_dview(v))
        return dview_list(v.p);
    if (k == A_OBJ && is_dict_s(v.p)) {
        list<Word> out;
        for (const str& key : dict<str, Word>::of_object(static_cast<VDictS*>(v.p)).keys())
            out.append(of_str(key));
        return wp(out.object());
    }
    if (is_gen(v) || is_dyniter(v) || is_range(v) || has_method(v, "__iter__") || has_method(v, "__getitem__")) {   // drained
        auto* it = static_cast<DynIter*>(dyn_iter(v, true).p);
        if (raised() || !left_fits(it))
            return Word();
        list<Word> out;
        Word x;
        while (dyn_step(it, &x))
            out.append(x);
        return raised() ? Word() : wp(out.object());
    }
    return snakehead::dyn::not_iterable(to_any(v), no_items), Word();
}

// a, b = v: v's values as a tuple of Anys, as many as the targets (CPython's ValueErrors).
// "1*2" is a, *b, c, d = v: the values before and after the starred target, whose values are a
// list between them.
Word dyn_unpack(Word v, std::string_view count)
{
    SNAKEHEAD_VM_DEFER(foreign(v), dyn_unpack(list_of_foreign(v), count))
    if (count.size() == 1 && is_tuple_w(v) && tuple_size(v.p) == count[0] - '0')   // (as many values as targets, under ten)
        return v;
    const std::size_t star = count.find('*');
    const bool starred = star != std::string_view::npos;
    const std::int64_t before = starred ? std::stoll(std::string(count.substr(0, star))) : 0;
    const std::int64_t n = starred ? before + std::stoll(std::string(count.substr(star + 1))) : std::stoll(std::string(count));
    v = as_tuple_w(v);
    if (raised())
        return Word();
    if (!starred && is_tuple_w(v) && tuple_size(v.p) == n)
        return v;
    if (Word members; enum_members(v, &members)) {
        const Word all = enum_list(members);
        return raised() ? Word() : dyn_unpack(all, count);
    }
    const AnyKind k = any_kind(v);
    const bool iterable = k == A_OBJ && (is_list_object(v.p) || is_tuple_object(v.p) || is_gen(v) || is_dyniter(v) || is_range(v)
                                         || v.p->type == &StrObject::gc_type || is_bytes_like(v.p) || is_array(v.p) || is_dict_s(v.p) || is_dict_a(v) || is_set(v) || is_dview(v)
                                         || has_method(v, "__iter__") || has_method(v, "__getitem__"));
    if (!iterable)
        return throw_text<TypeError>(std::string("cannot unpack non-iterable ") + any_tp_name(v) + " object"), Word();
    if (starred) {   // every value is taken
        Object* l = dyn_aslist(v).p;
        if (raised())
            return Word();
        const std::int64_t m = list_size(l);
        if (m < n)
            return throw_text<ValueError>("not enough values to unpack (expected at least " + std::to_string(n) + ", got " + std::to_string(m) + ")"), Word();
        list<Word> rest;
        for (std::int64_t i = before; i < m - (n - before); i++)
            rest.append(any_of_element(l, i));
        Object* o = new_tuple(static_cast<std::uint32_t>(n + 1), TREF_ANY);
        for (std::int64_t i = 0; i <= n; i++)
            shade_word(fields_of(o)[i] = i < before ? any_of_element(l, i) : i == before ? wp(rest.object()) : any_of_element(l, m - n - 1 + i));
        return wp(o);
    }
    Object* o = new_tuple(static_cast<std::uint32_t>(n), TREF_ANY);
    if (is_gen(v) || is_dyniter(v) || is_range(v) || script_class(v) != nullptr) {   // n values, and one more is too many (not drained)
        auto* g = static_cast<DynIter*>(dyn_iter(v, true).p);
        if (raised())
            return Word();
        Word x;
        for (std::int64_t i = 0; i < n; i++) {
            if (!dyn_step(g, &x) && !raised())
                return throw_text<ValueError>("not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(i) + ")"), Word();
            if (raised())
                return Word();
            shade_word(fields_of(o)[i] = x);
        }
        if (dyn_step(g, &x))
            return throw_text<ValueError>("too many values to unpack (expected " + std::to_string(n) + ")"), Word();
        return wp(o);
    }
    Object* l = dyn_aslist(v).p;
    if (raised())
        return Word();
    const std::int64_t m = list_size(l);
    if (m < n)
        return throw_text<ValueError>("not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(m) + ")"), Word();
    if (m > n)
        return throw_text<ValueError>("too many values to unpack (expected " + std::to_string(n)
                                      + (is_list_object(v.p) || is_tuple_object(v.p) || is_dict_s(v.p) || is_dict_a(v) ? ", got " + std::to_string(m) : "") + ")"), Word();   // (only these tell their size)
    for (std::int64_t i = 0; i < n; i++)
        shade_word(fields_of(o)[i] = any_of_element(l, i));
    return wp(o);
}

// -- built-ins called with Anys (sorted, sum, min, max, enumerate, zip, list, tuple, ...) ----
// spec is the built-in's name, then "/" and the keyword arguments' names when there are any:
// their values come after the positional ones, in x.

Word copy_list_of(Word v)
{
    const Word l = dyn_aslist(v);
    if (raised())
        return Word();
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
    Word call[2] = {key, x};
    return dyn_call_any(call, 2, {});
}

// xs sorted by keys (both GC lists, so that the collector sees them): CPython's sort (listsort.hpp), so its comparisons
// in its order, and its result where < is no total order (a nan)
void sort_by_keys(Object* xs, Object* keys, bool reverse)
{
    const std::int64_t n = list_size(xs);
    std::vector<std::int64_t> places(static_cast<std::size_t>(n));   // (CPython reverses, sorts, and reverses back)
    for (std::int64_t i = 0; i < n; i++)
        places[static_cast<std::size_t>(i)] = reverse ? n - 1 - i : i;
    const auto key = [&](std::int64_t i) { return any_of_element(keys, i); };
    if (n > 1 && !snakehead::detail::sort_plain<std::int64_t>(places, key, [](Word w, std::int64_t& k) { return anyw::is_int48(w) && (k = static_cast<std::int64_t>(w.u << 16) >> 16, true); })
        && !snakehead::detail::sort_plain<snakehead::detail::TextKey>(places, key, [](Word w, snakehead::detail::TextKey& k) { return is_plain_str(w) && (k = snakehead::detail::TextKey(as_str(w).view()), true); })
        && !snakehead::detail::sort_plain<double>(places, key, [](Word w, double& k) { return anyw::is_float(w) && (k = any_float(w), true); }))
        snakehead::detail::listsort(places.data(), static_cast<std::ptrdiff_t>(n), [&](std::int64_t a, std::int64_t b) {
            return !raised() && dyn_compare(DOp::Lt, any_of_element(keys, a), any_of_element(keys, b));
        });
    if (raised())
        return;
    if (list_size(xs) != n)
        return throw_text<ValueError>("list modified during sort");
    list<Word> sorted_l;
    for (std::int64_t i = 0; i < n; i++)
        sorted_l.append(any_of_element(xs, places[static_cast<std::size_t>(reverse ? n - 1 - i : i)]));
    auto out = list_at<Word>(xs);
    for (std::int64_t i = 0; i < n; i++)
        out.set(Int(i), sorted_l.unchecked(i));
}

// xs sorted in place by key (None: the values) and reverse: list.sort and sorted()
void dyn_sort(Object* xs, Word key, bool reverse)
{
    // As CPython's: the list is empty while its keys are computed and compared, and gets its items
    // back in their order where one raises; one that changed the list is a ValueError after the sort.
    auto l = list_at<Word>(xs);
    if (!snakehead::dyn::check_change(xs))
        return;
    const list<Word> items = l.copy(), sorted_l = l.copy();
    const std::int64_t n = items.size().value();
    set_empty(l);
    Object* keys = items.object();
    if (any_kind(key) != A_NONE) {
        list<Word> k;
        for (std::int64_t i = 0; i < n && !raised(); i++)
            k.append(call_key(key, items.unchecked(i)));
        keys = k.object();
    }
    if (!raised())
        sort_by_keys(sorted_l.object(), keys, reverse);
    const bool done = !raised(), modified = changed_meanwhile(l);
    set_empty(l);
    for (std::int64_t i = 0; i < n; i++)
        l.append((done ? sorted_l : items).unchecked(i));
    if (!done)
        return;
    if (modified)
        return throw_text<ValueError>("list modified during sort");
}

// The bytes of what holds bytes, as they are now: itself of a bytes, a TypeError for another value
Word bytes_taken(Word w)
{
    if (any_kind(w) == A_OBJ && w.p->type == &BytesObject::gc_type)
        return w;
    if (any_kind(w) == A_OBJ && w.p->type == &ByteArrayObject::gc_type)
        return wbytes(bytes(std::string(bview(w).view())));
    if (is_array_w(w))
        return wbytes(snakehead::dyn::array_bytes(to_any(w)));
    return throw_text<TypeError>("a bytes-like object is required, not '" + std::string(any_tp_name(w)) + "'"), Word();
}

Word dyn_builtin_kw(std::string_view name, Word* x, std::uint32_t n, const Names& kws);
Word dyn_builtin(std::string_view spec, Word* x, std::uint32_t n)
{
    // (a long display is made here: a dict or a set of the VM's holds the program's values too)
    SNAKEHEAD_VM_DEFER(any_foreign(x, n) && !(n > 15 && (spec == "dict_of" || spec == "set_of")) && spec != "give_back", builtin_foreign(spec, x, n))
    if (n == 2 && (spec == "min" || spec == "max")) {   // of two ints or two floats
        const bool less = spec == "min";
        if (anyw::is_int48(x[0]) && anyw::is_int48(x[1])) {
            const std::int64_t i = static_cast<std::int64_t>(x[0].u << 16), j = static_cast<std::int64_t>(x[1].u << 16);
            return (less ? j < i : j > i) ? x[1] : x[0];
        }
        if (anyw::is_float(x[0]) && anyw::is_float(x[1])) {
            const double u = any_float(x[0]), v = any_float(x[1]);
            return (less ? v < u : v > u) ? x[1] : x[0];
        }
    }
    if (spreads(spec)) {
        Names names;
        Object* all = spread_args(nullptr, 0, x, names);
        if (raised())
            return Word();
        return dyn_builtin_kw(spec.substr(0, spec.size() - 2), items_of(all), static_cast<std::uint32_t>(list_size(all)), names);
    }
    std::string_view name = spec, kwtext;
    if (const auto slash = spec.find('/'); slash != std::string_view::npos) {
        name = spec.substr(0, slash);
        kwtext = spec.substr(slash + 1);
    }
    Names kws;
    while (!kwtext.empty()) {
        const auto comma = kwtext.find(',');
        kws.push_back(kwtext.substr(0, comma));
        kwtext = comma == std::string_view::npos ? std::string_view() : kwtext.substr(comma + 1);
    }
    return dyn_builtin_kw(name, x, n, kws);
}

// range(...) of its n arguments
Word dyn_range(const Word* x, std::uint32_t npos)
{
    if (npos == 0)
        return throw_text<TypeError>("range expected at least 1 argument, got 0"), Word();
    if (npos > 3)
        return throw_text<TypeError>("range expected at most 3 arguments, got " + std::to_string(npos)), Word();
    std::int64_t v[3] = {0, 0, 1};
    for (std::uint32_t i = 0; i < npos; i++) {
        const Word at = indexed(x[i]);
        if (raised())
            return Word();
        if (any_kind(at) != A_INT && any_kind(at) != A_BOOL)
            return throw_text<TypeError>(std::string("'") + any_tp_name(at) + "' object cannot be interpreted as an integer"), Word();
        const Int n = any_kind(at) == A_INT ? any_Int(at) : Int(index_of(at));
        if (n != Int(n.clamped()))
            return throw_text<OverflowError>(snakehead::dyn::range_past_64), Word();
        v[npos == 1 ? 1 : i] = n.value();
    }
    if (v[2] == 0)
        return throw_text<ValueError>("range() arg 3 must not be zero"), Word();
    DynIter* r = new_dyniter_of(range_class, "range", wp(nullptr), DI_RANGE, v[0]);
    r->stop = v[1];
    r->step = v[2];
    return wp(r);
}
// isinstance(x[0], x[1]): a bool of typed code, 1 or 0
Word dyn_isinstance(const Word* x)
{
    if (is_tuple_w(x[1])) {
        for (std::int64_t i = 0; i < tuple_size(x[1].p); i++) {
            Word both[2] = {x[0], fields_of(x[1].p)[i]};
            const bool is = dyn_isinstance(both).i != 0;
            if (raised())
                return Word();
            if (is)
                return wi(1);
        }
        return wi(0);
    }
    if (!is_typebox(x[1]))
        return throw_text<TypeError>("isinstance() arg 2 must be a type, a tuple of types, or a union"), Word();
    if (is_namedtuple_w(x[0]) && reinterpret_cast<const Descriptor*>(fields_of(x[1].p)[0].p) == snakehead::dyn::builtin_type("tuple"))
        return wi(1);
    const auto* const t = reinterpret_cast<const Descriptor*>(fields_of(x[1].p)[0].p);
    if (t == snakehead::dyn::builtin_type("function") || t == snakehead::dyn::builtin_type("method") || t == snakehead::dyn::builtin_type("builtin_function_or_method")) {
        const Descriptor* const f = function_type(x[0]);
        return wi(f != nullptr ? f == t : snakehead::dyn::instance_of(to_any(x[0]), t));
    }
    return wi(snakehead::dyn::instance_of(to_any(x[0]), t) ? 1 : 0);
}

Word dyn_builtin_kw(std::string_view name, Word* x, std::uint32_t n, const Names& kws)
{
    if (name.find('*') != std::string_view::npos)
        return spread_display(name, x, n);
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
    // (both false: a TypeError is pending)
    auto only = [&](std::initializer_list<std::string_view> allowed) {
        for (std::string_view k : kws)
            if (std::find(allowed.begin(), allowed.end(), k) == allowed.end())
                return throw_text<TypeError>("'" + std::string(k) + "' is an invalid keyword argument for " + std::string(name) + "()"), false;
        return true;
    };
    auto arity = [&](std::uint32_t lo, std::uint32_t hi) {
        if (npos < lo || npos > hi)
            return throw_text<TypeError>(std::string(name) + "() takes " + (lo == hi ? std::to_string(lo) : "from " + std::to_string(lo) + " to " + std::to_string(hi))
                                  + " positional argument" + (hi == 1 ? "" : "s") + " but " + std::to_string(npos) + (npos == 1 ? " was" : " were") + " given"), false;
        return true;
    };
    // (dynamic.cpp's `named` and `lengths`)
    auto named = [&](std::initializer_list<std::string_view> names, std::size_t least, Word* into) {
        if (!only(names))
            return false;
        if (npos > names.size())
            return arity(static_cast<std::uint32_t>(least), static_cast<std::uint32_t>(names.size()));
        std::copy(x, x + npos, into);
        std::uint32_t there = (1u << npos) - 1;
        for (std::size_t i = 0; i < kws.size(); i++) {
            const auto at = static_cast<std::size_t>(std::find(names.begin(), names.end(), kws[i]) - names.begin());
            if ((there >> at & 1) != 0)
                return throw_text<TypeError>("argument for " + std::string(name) + "() given by name ('" + std::string(kws[i]) + "') and position (" + std::to_string(at + 1) + ")"), false;
            there |= 1u << at;
            into[at] = x[npos + i];
        }
        for (std::size_t i = 0; i < least; i++)
            if ((there >> i & 1) == 0)
                return throw_text<TypeError>(std::string(name) + "() missing required argument '" + std::string(names.begin()[i]) + "' (pos " + std::to_string(i + 1) + ")"), false;
        return true;
    };
    std::int32_t strict = 0;
    auto lengths = [&] {
        if (!only({"strict"}))
            return false;
        strict = !kws.empty() && any_truth(x[npos]) ? strict_mode : 0;
        return !raised();
    };
    // (the names are tried one after the other: these two first, which loops ask most)
    if (name == "range")
        return only({}) ? dyn_range(x, npos) : Word();
    if (name == "isinstance")
        return dyn_isinstance(x);
    if (name == "method_held") {   // o.m of a call o.m(...), before its arguments: any other value than a class's has it looked up at the call
        const std::string_view m = as_str(x[1]).view();
        bool has_attributes = script_class(x[0]) != nullptr || is_typebox(x[0]);
#if SNAKEHEAD_VM_LOADING
        has_attributes = has_attributes || is_module(x[0]);
#endif
        if (has_attributes)
            return dyn_getattr(x[0], m);
        return method_there(x[0], m), raised() ? Word() : new_native_bound(x[0], m);
    }
    if (name == "method_there")
        return method_there(x[0], as_str(x[1]).view());
    if (name == "tuple_of")   // a list that nothing else has, made a tuple
        name = "tuple";
    if (name == "list" || name == "tuple") {
        if (!kws.empty())
            return throw_text<TypeError>(std::string(name) + "() takes no keyword arguments"), Word();
        if (npos > 1)
            return throw_text<TypeError>(std::string(name) + " expected at most 1 argument, got " + std::to_string(npos)), Word();
        if (npos == 0) {
            if (name == "tuple")
                return wp(new_tuple(0, TREF_ANY));
            list<Word> l;
            return wp(l.object());
        }
        if (name == "tuple") {
            const Word items = is_tuple_w(x[0]) ? x[0] : dyn_aslist(x[0]);
            return raised() ? Word() : is_tuple_w(items) ? items : tuple_of_list(items.p);
        }
        return copy_list_of(x[0]);
    }
    if (name == "sorted") {
        if (!only({"key", "reverse"}))
            return Word();
        if (npos != 1)
            return throw_text<TypeError>("sorted expected 1 argument, got " + std::to_string(npos)), Word();
        const Word l = copy_list_of(x[0]);
        if (raised())
            return Word();
        const bool down = any_truth(kw("reverse", box_bool(false)));
        if (!raised())
            dyn_sort(l.p, kw("key", wp(nullptr)), down);
        return l;
    }
    if (name == "sum") {
        if (!only({"start"}) || !arity(1, 2))
            return Word();
        Word acc = npos == 2 ? x[1] : kw("start", box_int(0));
        if (any_kind(acc) == A_OBJ && acc.p->type == &StrObject::gc_type)
            return throw_text<TypeError>("sum() can't sum strings [use ''.join(seq) instead]"), Word();
        if (is_bytes_w(acc))
            return throw_text<TypeError>(std::string("sum() can't sum ") + any_tp_name(acc) + " [use b''.join(seq) instead]"), Word();
        if (Word r; sum_plain(x[0], acc, r))
            return r;
        auto* it = static_cast<DynIter*>(dyn_iter(x[0], true).p);
        if (raised())
            return Word();
        using snakehead::dyn::SumStage;
        SumStage stage = any_kind(acc) == A_INT && fits_word(acc) ? SumStage::Ints : any_kind(acc) == A_FLOAT ? SumStage::Floats : SumStage::Others;
        snakehead::dyn::FloatSum floats;   // at Floats: the sum
        if (stage == SumStage::Floats)
            floats.high = any_float(acc);
        for (Word v; dyn_step(it, &v);) {
            const AnyKind k = any_kind(v);
            if (stage == SumStage::Floats) {
                if (k == A_FLOAT) {
                    floats.add(any_float(v));
                    continue;
                }
                Word whole = v;
                if (k == A_OBJ && !enum_prim(v, false, &whole))
                    whole = v;
                if (const AnyKind w = any_kind(whole); w == A_INT || w == A_BOOL) {
                    floats.add(dyn_exec(DOp::Float, "", &whole, 1).f);
                    if (raised())
                        return Word();
                    continue;
                }
                acc = box_float(floats.value());
            }
            acc = dyn_binary(DOp::Add, acc, v);
            if (raised())
                return Word();
            if (stage == SumStage::Ints && (k == A_INT || k == A_BOOL) && fits_word(v) && fits_word(acc))
                continue;
            stage = stage == SumStage::Ints && any_kind(acc) == A_FLOAT ? SumStage::Floats : SumStage::Others;
            if (stage == SumStage::Floats)
                floats = {any_float(acc), 0};
        }
        if (raised())
            return Word();
        return stage == SumStage::Floats ? box_float(floats.value()) : acc;
    }
    if (name == "min" || name == "max") {
        if (!only({"key", "default"}))
            return Word();
        if (npos == 0)
            return throw_text<TypeError>(std::string(name) + " expected at least 1 argument, got 0"), Word();
        bool has_default = false;
        const Word dflt = kw("default", wp(nullptr), &has_default);
        if (npos > 1 && has_default)
            return throw_text<TypeError>("Cannot specify a default for " + std::string(name) + "() with multiple positional arguments"), Word();
        list<Word> args;
        for (std::uint32_t i = 0; i < npos; i++)
            args.append(x[i]);
        if (Word r; npos == 1 && any_kind(kw("key", wp(nullptr))) == A_NONE && most_plain(x[0], name == "min", r))
            return r;
        auto* it = static_cast<DynIter*>(dyn_iter(npos == 1 ? x[0] : wp(args.object()), true).p);
        if (raised())
            return Word();
        const Word key = kw("key", wp(nullptr));
        Word best = wp(nullptr), best_key = best;
        bool any = false;
        for (Word v; dyn_step(it, &v);) {   // (a step at a time: key may change what is walked)
            const Word k = call_key(key, v);
            if (raised())
                return Word();
            if (!any || dyn_compare(name == "min" ? DOp::Lt : DOp::Gt, k, best_key)) {
                best = v;
                best_key = k;
            }
            any = true;
            if (raised())
                break;
        }
        if (raised())
            return Word();
        if (!any && !has_default)
            return throw_text<ValueError>(std::string(name) + "() iterable argument is empty"), Word();
        return any ? best : dflt;
    }
    if (name == "enumerate") {
        if (n > 2)
            return throw_text<TypeError>("enumerate() takes at most 2 arguments (" + std::to_string(n) + " given)"), Word();
        Word given[2] = {wp(nullptr), box_int(0)};
        if (!named({"iterable", "start"}, 1, given))
            return Word();
        const Word start = indexed(given[1]);
        if (raised())
            return Word();
        if (any_kind(start) != A_INT && any_kind(start) != A_BOOL)
            return throw_text<TypeError>(std::string("'") + any_tp_name(start) + "' object cannot be interpreted as an integer"), Word();
        const Word from = dyn_iter(given[0], true);
        if (raised())
            return Word();
        const Word e = new_dyniter(from, DI_ENUM, 0);
        static_cast<DynIter*>(e.p)->count = snakehead::shaded(any_kind(start) == A_INT ? start : box_int(index_of(start)));
        return e;
    }
    if (name == "zip") {
        if (!lengths())
            return Word();
        Object* t = new_tuple(npos, TREF_ANY);
        for (std::uint32_t i = 0; i < npos; i++)
            if (shade_word(fields_of(t)[i] = dyn_iter(x[i], true)); raised())
                return Word();
        const Word z = new_dyniter(wp(t), DI_ZIP, 0);
        static_cast<DynIter*>(z.p)->mode = strict;
        return z;
    }
    if (name == "iter") {
        if (!only({}))
            return Word();
        if (npos == 0 || npos > 2)
            return throw_text<TypeError>("iter expected at " + std::string(npos == 0 ? "least 1 argument, got 0" : "most 2 arguments, got " + std::to_string(npos))), Word();
        if (npos == 2) {
            if (!callable_w(x[0]))
                return throw_text<TypeError>("iter(v, w): v must be callable"), Word();
            Object* t = new_tuple(2, TREF_ANY);
            shade_word(fields_of(t)[0] = x[0]);
            shade_word(fields_of(t)[1] = x[1]);
            return new_dyniter(wp(t), DI_CALL, 0);
        }
        return dyn_iter(x[0], false);
    }
    if (name == "any" || name == "all") {
        if (!only({}) || !arity(1, 1))
            return Word();
        auto* it = static_cast<DynIter*>(dyn_iter(x[0], true).p);
        if (raised())
            return Word();
        Word v;
        while (dyn_step(it, &v)) {
            const bool t = any_truth(v);
            if (raised())
                return Word();
            if (t == (name == "any"))
                return box_bool(name == "any");
        }
        return box_bool(name == "all");
    }
    if (name == "reversed") {
        if (!kws.empty())
            return throw_text<TypeError>("reversed() takes no keyword arguments"), Word();
        if (npos != 1)
            return throw_text<TypeError>("reversed expected 1 argument, got " + std::to_string(npos)), Word();
        if (Word members; enum_members(x[0], &members))
            shade_word(x[0] = enum_list(members));
        if (raised())
            return Word();
        if (Word out; dunder(x[0], "__reversed__", nullptr, 0, &out))
            return out;
        shade_word(x[0] = as_tuple_w(x[0]));
        if (raised())
            return Word();
        const bool seq = has_method(x[0], "__getitem__") && has_method(x[0], "__len__");
        if (!seq && (any_kind(x[0]) != A_OBJ || !(is_list_object(x[0].p) || is_tuple_object(x[0].p) || x[0].p->type == &StrObject::gc_type || is_bytes_like(x[0].p) || is_array(x[0].p)
                                                  || is_range(x[0]) || is_dict_w(x[0]) || is_dview(x[0]))))
            return throw_text<TypeError>(std::string("'") + any_tp_name(x[0]) + "' object is not reversible"), Word();
        if (seq || is_dict_w(x[0]) || is_dview(x[0]) || is_list_object(x[0].p) || is_bytes_like(x[0].p) || is_array(x[0].p)) {
            DynIter* it;
            if (seq) {
                const std::int64_t m = dyn_len(x[0]);
                if (raised())
                    return Word();
                it = new_dyniter_of(dyniter_classes[0], "iterator", x[0], DI_GETITEM, m - 1);
            } else {
                it = static_cast<DynIter*>(dyn_iter(x[0], true).p);
                if (raised())
                    return Word();
                const Word of = it->src;
                it->index = it->kind == DI_SEQ ? (is_array(of.p) ? snakehead::dyn::array_size(to_any(of)) : is_bytes_like(of.p) ? static_cast<std::int64_t>(bview(of).size) : list_size(of.p)) - 1
                                               : static_cast<std::int64_t>(is_dict_a(of) ? static_cast<VDictA*>(of.p)->table.entries.size()
                                                                                         : static_cast<VDictS*>(of.p)->table.entries.size()) - 1;
            }
            it->back = true;
            return wp(it);
        }
        if (is_range(x[0])) {
            const auto* r = static_cast<const DynIter*>(x[0].p);
            constexpr std::int64_t least = std::numeric_limits<std::int64_t>::min(), most = std::numeric_limits<std::int64_t>::max();
            if (r->step != least && (r->step > 0 ? r->index >= least + r->step : r->index <= most + r->step)) {   // (the end is an int64 too)
                const std::uint64_t n = range_len(r);
                const std::int64_t before = r->index - r->step, back = -r->step;
                const std::int64_t last = n == 0 ? before : snakehead::dyn::range_at(r->index, r->step, n - 1);
                DynIter* it = new_dyniter_of(dyniter_classes[6], "range_iterator", wp(nullptr), DI_RANGE, last);
                it->stop = before;
                it->step = back;
                return wp(it);
            }
        }
        Object* l = dyn_aslist(x[0]).p;
        if (raised())
            return Word();
        list<Word> r;
        for (std::int64_t i = list_size(l) - 1; i >= 0; i--)
            r.append(any_of_element(l, i));
        return new_dyniter(wp(r.object()), DI_SEQ, 0);
    }
    if (name == "round") {
        Word both[2] = {wp(nullptr), wp(nullptr)};
        if (!named({"number", "ndigits"}, 1, both))
            return Word();
        const bool given = n == 2;
        const Word number = both[0], nd = both[1];
        const Word digits = given ? indexed(nd) : wp(nullptr);
        if (raised())
            return Word();
        if (snakehead::Any r; snakehead::dyn::round_any(to_any(number), to_any(digits), r))
            return from_any(r);
        if (Word out, d = nd; dunder(number, "__round__", &d, given ? 1 : 0, &out))
            return out;
        return throw_text<TypeError>(std::string("type ") + any_tp_name(number) + " doesn't define __round__ method"), Word();
    }
    if (name == "format") {
        if (!only({}) || !arity(1, 2))
            return Word();
        if (npos == 2 && (any_kind(x[1]) != A_OBJ || x[1].p->type != &StrObject::gc_type))
            return throw_text<TypeError>(std::string("format() argument 2 must be str, not ") + any_tp_name(x[1])), Word();
        const std::string spec = npos == 2 ? std::string(as_str(x[1]).view()) : std::string();
        return dyn_exec(DOp::Format, spec, x, 1);
    }
    if (name == "floor" || name == "ceil" || name == "trunc") {   // math's
        snakehead::Any r;
        if (snakehead::dyn::number_whole(to_any(x[0]), name, r))
            return from_any(r);
        if (Word w; dunder(x[0], ("__" + std::string(name) + "__").c_str(), nullptr, 0, &w))
            return w;
        if (name == "trunc")
            return throw_text<TypeError>(std::string("type ") + any_tp_name(x[0]) + " doesn't define __trunc__ method"), Word();
        // (float() reads a str too)
        if (const VClass* c = script_class(x[0]); c == nullptr || (find_method(c, "__float__") == nullptr && find_method(c, "__index__") == nullptr))
            return throw_text<TypeError>(std::string("must be real number, not ") + any_tp_name(x[0])), Word();
        Word f = box_float(dyn_exec(DOp::Float, "", x, 1).f);
        if (raised())
            return Word();
        return dyn_builtin(name, &f, 1);
    }
    if (name == "divmod") {
        if (!only({}) || !arity(2, 2))
            return Word();
        if (Word r; either_dunder("__divmod__", "__rdivmod__", x[0], x[1], &r))
            return r;
        if (!snakehead::dyn::divmod_takes(to_any(x[0]), to_any(x[1])))
            return Word();
        Object* t = new_tuple(2, TREF_ANY);
        shade_word(fields_of(t)[0] = dyn_binary(DOp::FloorDiv, x[0], x[1]));
        if (raised())
            return Word();
        shade_word(fields_of(t)[1] = dyn_binary(DOp::Mod, x[0], x[1]));
        return wp(t);
    }
    if (name == "pow") {
        Word given[3] = {wp(nullptr), wp(nullptr), wp(nullptr)};
        if (!named({"base", "exp", "mod"}, 2, given))
            return Word();
        if (any_kind(given[2]) == A_NONE)
            return dyn_binary(DOp::Pow, given[0], given[1]);
        if (Word r; dunder(given[0], "__pow__", given + 1, 2, &r))
            return r;
        return from_any(snakehead::dyn::pow_mod_any(to_any(given[0]), to_any(given[1]), to_any(given[2])));
    }
    if (name == "getslice" || name == "setslice" || name == "delslice") {   // x[0][x[1]:x[2]:x[3]] (= x[4]), where a class of the program takes a slice, which the last one makes
        const bool get = name == "getslice", set = name == "setslice";
        const char* const method = get ? "__getitem__" : set ? "__setitem__" : "__delitem__";
        if (!has_method(x[0], method)) {
            if (get)
                return dyn_getslice(x[0], x[1], x[2], x[3]);
            if (set)
                dyn_setslice(x[0], x[1], x[2], x[3], x[4]);
            else
                dyn_delslice(x[0], x[1], x[2], x[3]);
            return wp(nullptr);
        }
        Word bounds[4] = {x[n - 1], x[1], x[2], x[3]};
        Word given[2] = {dyn_call_any(bounds, 4, no_names), set ? x[4] : Word()}, out = Word();
        if (!raised())
            dunder(x[0], method, given, set ? 2 : 1, &out);
        return raised() || !get ? wp(nullptr) : out;
    }
    if (name == "seq_index") {   // the index of a typed list, tuple or str: (x, "list", "tuple" or "string")
        const Word a = indexed(x[0]);
        if (raised())
            return Word();
        if (any_kind(a) != A_INT && any_kind(a) != A_BOOL) {
            const std::string what(as_str(x[1]).view()), type(any_tp_name(a));
            return throw_text<TypeError>(what + (what == "string" ? " indices must be integers, not '" + type + "'" : " indices must be integers or slices, not " + type)), Word();
        }
        return any_kind(a) == A_BOOL ? box_int(index_of(a)) : a;
    }
    if (name == "slice_bound") {   // a bound of a slice of a typed value: (x, the bound where x is None)
        if (any_kind(x[0]) == A_NONE)
            return x[1];
        const Word a = indexed(x[0]);
        if (raised())
            return Word();
        if (any_kind(a) != A_INT && any_kind(a) != A_BOOL)
            return throw_text<TypeError>("slice indices must be integers or None or have an __index__ method"), Word();
        return any_kind(a) == A_BOOL ? box_int(index_of(a)) : a;
    }
    if (name == "in_left") {   // x of `x in s`, s a str
        Word a = x[0];
        if (!(any_kind(a) == A_OBJ && a.p->type == &StrObject::gc_type) && !enum_prim(a, true, &a))
            return throw_text<TypeError>(std::string("'in <string>' requires string as left operand, not ") + any_tp_name(x[0])), Word();
        return a;
    }
    if (name == "real") {   // a standard module's float parameter: the number x is, or what its __float__ or __index__ gives
        if (any_kind(x[0]) == A_FLOAT)
            return x[0];
        if (any_kind(x[0]) != A_INT && any_kind(x[0]) != A_BOOL && !has_method(x[0], "__float__") && !has_method(x[0], "__index__"))
            return throw_text<TypeError>("must be real number, not " + std::string(any_tp_name(x[0]))), Word();
        const Word n = dyn_exec(DOp::Float, "", x, 1);
        return raised() ? Word() : box_float(n.f);
    }
    if (name == "reals" || name == "indexes") {   // ... each of an iterable's items, a list of them; for an int parameter
        list<Word> out;
        const Word made = wp(out.object());
        auto* const it = static_cast<DynIter*>(dyn_iter(x[0], true).p);
        if (raised())
            return Word();
        for (Word v; dyn_step(it, &v);) {
            const Word n = dyn_builtin_kw(name == "reals" ? "real" : "index_of", &v, 1, {});
            if (raised())
                return Word();
            out.append(n);
        }
        return raised() ? Word() : made;
    }
    if (name == "index_of") {   // a bound of range(), a start of enumerate(): the int x is, or its __index__'s
        const Word a = indexed(x[0]);
        if (raised())
            return Word();
        if (any_kind(a) != A_INT && any_kind(a) != A_BOOL)
            return throw_text<TypeError>(std::string("'") + any_tp_name(a) + "' object cannot be interpreted as an integer"), Word();
        return any_kind(a) == A_BOOL ? box_int(index_of(a)) : a;
    }
    if (name == "hex" || name == "oct" || name == "bin") {
        if (!only({}) || !arity(1, 1))
            return Word();
        const Word v = indexed(x[0]);
        return raised() ? Word() : from_any(snakehead::dyn::base_text(to_any(v), name == "hex" ? 'x' : name == "oct" ? 'o' : 'b'));
    }
    if (name == "chr") {
        if (!only({}) || !arity(1, 1))
            return Word();
        const Word code = indexed(x[0]);
        return raised() ? Word() : from_any(snakehead::dyn::chr_any(to_any(code)));
    }
    if (name == "ord") {
        if (!only({}) || !arity(1, 1))
            return Word();
        if (Word text; enum_prim(x[0], true, &text))
            shade_word(x[0] = text);
        if (is_bytes_w(x[0])) {
            const std::string_view b = bview(x[0]).view();
            if (b.size() != 1)
                return throw_text<TypeError>("ord() expected a character, but string of length " + std::to_string(b.size()) + " found"), Word();
            return box_int(static_cast<std::int64_t>(static_cast<unsigned char>(b[0])));
        }
        if (any_kind(x[0]) != A_OBJ || x[0].p->type != &StrObject::gc_type)
            return throw_text<TypeError>(std::string("ord() expected string of length 1, but ") + any_tp_name(x[0]) + " found"), Word();
        return box_int(snakehead::ord(as_str(x[0])).value());
    }
    if (name == "__put__") {   // (y, name, x): setattr() of a copy being made; and True: x, and what is in it, is to be y's alone (pickle)
        if (npos == 4)
            snakehead::dyn::hand_list(nullptr, -100, nframes);
        if (any_kind(x[1]) != A_OBJ || x[1].p->type != &StrObject::gc_type)
            return throw_text<TypeError>(std::string("attribute name must be string, not '") + any_tp_name(x[1]) + "'"), Word();
        dyn_setattr(x[0], as_str(x[1]).view(), x[2], true);
        snakehead::handed_now = 0;
        return wp(nullptr);
    }
    if (name == "delattr") {
        if (!only({}) || !arity(2, 2))
            return Word();
        if (any_kind(x[1]) != A_OBJ || x[1].p->type != &StrObject::gc_type)
            return throw_text<TypeError>(std::string("attribute name must be string, not '") + any_tp_name(x[1]) + "'"), Word();
        return delete_attribute(x[0], std::string(as_str(x[1]).view())), wp(nullptr);
    }
    if (name == "getattr" || name == "hasattr" || name == "setattr") {
        if (!only({}) || !arity(name == "getattr" ? 2 : name == "hasattr" ? 2 : 3, name == "getattr" ? 3 : name == "hasattr" ? 2 : 3))
            return Word();
        if (any_kind(x[1]) != A_OBJ || x[1].p->type != &StrObject::gc_type)
            return throw_text<TypeError>(std::string("attribute name must be string, not '") + any_tp_name(x[1]) + "'"), Word();
        const std::string attr(as_str(x[1]).view());
        if (name == "setattr") {
            dyn_setattr(x[0], attr, x[2]);
            return wp(nullptr);
        }
        Word out;
        if (name == "hasattr")   // (a NamedTuple class has a property there, and a dataclass may have a default, which type_getattr refuses)
            if (const VClass* const c = pickled_class(x[0]); c != nullptr && ((c->namedtuple && field_of(c, attr) >= 0) || (!c->slots && std::any_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 3 && m.first == attr; }))))
                return box_bool(true);
        if (try_getattr(x[0], attr, &out)) {
            if (raised()) {   // an AttributeError of its __getattr__ is "not there"
                if ((name == "getattr" && npos == 2) || !snakehead::raised_is<snakehead::AttributeError>())
                    return Word();
                snakehead::take_raised();
                return name == "hasattr" ? box_bool(false) : x[2];
            }
            return name == "hasattr" ? box_bool(true) : out;
        }
        if (script_class(x[0]) == nullptr && snakehead::dyn::builtin_attribute(to_any(x[0]), attr)) {
            if (name == "hasattr")
                return box_bool(true);
            return snakehead::dyn::attribute_error(to_any(x[0]), attr), Word();
        }
        if (name == "hasattr") {
            const VClass* const of = is_typebox(x[0]) ? nullptr : script_class(x[0]);
            const std::string type(any_type_name(x[0]));
            const std::string class_name(is_typebox(x[0]) ? snakehead::type_attr_name(reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p)).view() : "");
            const bool exception = any_kind(x[0]) == A_OBJ && is_instance(x[0].p, &BaseException::descriptor);
            if (snakehead::dyn::special_attribute({type, class_name, of != nullptr, of != nullptr && !of->slots, exception}, attr))
                return box_bool(true);
        }
        if (const VClass* const c = script_class(x[0]); c != nullptr && refused_slot(c, attr, false))
            return Word();
        snakehead::dyn::note_absent(to_any(x[0]), attr);
        if (name == "hasattr")
            return box_bool(false);
        if (npos == 3)
            return x[2];
#if SNAKEHEAD_VM_LOADING
        if (is_module(x[0]))
            return no_module_attribute(x[0], attr), Word();
#endif
        return snakehead::dyn::attribute_error(to_any(x[0]), attr), Word();
    }
    if (name == "map" || name == "filter") {
        if (name == "map" ? !lengths() : !only({}))
            return Word();
        if (name == "filter" && !arity(2, 2))
            return Word();
        if (npos < 2)
            return throw_text<TypeError>("map() must have at least two arguments."), Word();
        Object* t = new_tuple(npos, TREF_ANY);
        shade_word(fields_of(t)[0] = x[0]);
        for (std::uint32_t i = 1; i < npos; i++)
            if (shade_word(fields_of(t)[i] = dyn_iter(x[i], true)); raised())
                return Word();
        const Word m = new_dyniter(wp(t), name == "map" ? DI_MAP : DI_FILTER, 0);
        static_cast<DynIter*>(m.p)->mode = strict;
        return m;
    }
    if (name == "object") {
        if (!only({}) || !arity(0, 0))
            return Word();
        return wp(static_cast<Object*>(make<snakehead::dyn::PlainObject>()));
    }
    if (name == "array") {   // array.array(typecode, items)
        if (!kws.empty())
            return throw_text<TypeError>("array.array() takes no keyword arguments"), Word();
        if (npos == 0 || npos > 2)
            return throw_text<TypeError>(npos == 0 ? "array() takes at least 1 argument (0 given)" : "array() takes at most 2 arguments (" + std::to_string(npos) + " given)"), Word();
        const snakehead::Any items = npos == 2 ? to_any(x[1]) : snakehead::Any();
        const snakehead::Any made = snakehead::dyn::array_new(to_any(x[0]), npos == 2 ? &items : nullptr, array_host);
        return raised() ? Word() : from_any(made);
    }
    if (name == "bytes" || name == "bytearray" || (name == "str" && n > 1)) {
        list<snakehead::Any> given;
        for (std::uint32_t i = 0; i < n; i++)
            given.append(to_any(x[i]));
        const snakehead::Any* a = static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin();
        return from_any(name == "str" ? snakehead::dyn::str_decoded(a, npos, kws.data(), kws.size())
                                      : snakehead::dyn::bytes_new(name == "bytearray", a, npos, kws.data(), kws.size(), bytes_host));
    }
    if (name == "int" && ((npos == 1 && kws.size() == 1 && kws[0] == "base") || (npos == 2 && kws.empty())))
        return from_any(snakehead::dyn::int_of_base(to_any(x[0]), to_any(x[1])));
    if (name == "int" || name == "float" || name == "str" || name == "bool") {   // the type called as a value
        if (!only({}) || !arity(0, 1))
            return Word();
        if (npos == 0)
            return name == "int" ? box_int(0) : name == "float" ? box_float(0.0) : name == "str" ? of_str(str("")) : box_bool(false);
        const DOp op = name == "int" ? DOp::Int : name == "float" ? DOp::Float : name == "str" ? DOp::Str : DOp::Truth;
        const Word r = dyn_exec(op, "", x, 1);
        if (raised())
            return Word();
        return op == DOp::Int ? box_int(iv(r)) : op == DOp::Float ? box_float(r.f) : op == DOp::Str ? r : box_bool(r.i != 0);
    }
    if (name == "typeobj")   // a built-in type by its name
        return box_type(snakehead::dyn::builtin_type(as_str(x[0]).view()));
    if (name == "type") {
        if (!only({}) || !arity(1, 1))
            return Word();
        // (a function's object holds a method's too)
        const Descriptor* const f = function_type(x[0]);
        return box_type(f != nullptr ? f : snakehead::dyn::type_of_value(to_any(x[0])));
    }
    if (name == "union") {   // x where a union is expected: its text, and its members' types
        const snakehead::Any a = to_any(x[0]);
        bool is_float = false;
        for (std::uint32_t i = 2; i < n; i++) {
            const auto* t = reinterpret_cast<const Descriptor*>(fields_of(x[i].p)[0].p);
            if (snakehead::dyn::instance_of(a, t))
                return x[0];
            is_float = is_float || t == &snakehead::float_type;
        }
        // an int as a float only where no member is an int, which may come after float (float | int);
        // a bool there is the TypeError, as on the C++ path
        if (is_float && any_kind(x[0]) == A_INT)
            return box_float(dyn_exec(DOp::Float, "", x, 1).f);
        const std::string expected(as_str(x[1]).view());
#if SNAKEHEAD_VM_LOADING
        snakehead::loading::note_hint(expected, any_type_name(x[0]));
#endif
        snakehead::detail::raise_narrowed_type(snakehead::detail::NarrowForm::narrowed, nullptr, expected.c_str(), nullptr, 0,
                                               any_type_name(x[0]));
        return Word();
    }
    if (name == "abstract") {   // (a class, the text of the TypeError)
        if (!is_typebox(x[0]))   // (a loaded module's image may say anything)
            return throw_text<TypeError>("an abstract class must be a class"), Word();
        return snakehead::dyn::note_abstract(reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p), as_str(x[1]).view()), Word();
    }
    if (name == "copied") {   // (a class, a copy of it)
        if (!is_typebox(x[0]) || !is_typebox(x[1]))   // (a loaded module's image may say anything)
            return throw_text<TypeError>("a copied class must be a class"), Word();
        return snakehead::dyn::note_copy(reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p), reinterpret_cast<const Descriptor*>(fields_of(x[1].p)[0].p)), Word();
    }
    if (name == "protocol") {   // (P, its methods, its other members, whether it is @runtime_checkable)
        if (!is_typebox(x[0]))   // (a loaded module's image may say anything)
            return throw_text<TypeError>("a protocol must be a class"), Word();
        return snakehead::dyn::note_protocol(reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p), as_str(x[1]).view(), as_str(x[2]).view(),
                                             any_truth(x[3]), [](const snakehead::Any& a, std::string_view attr) {
            Word out;
            const Word v = from_any(a);
            if (!try_getattr(v, std::string(attr), &out))
                return script_class(v) == nullptr && snakehead::dyn::builtin_attribute(a, attr) ? 1 : 0;
            if (raised()) {   // (a property's getter: an AttributeError is "not there")
                if (snakehead::raised_is<snakehead::AttributeError>())
                    snakehead::take_raised();
                return 0;
            }
            return any_kind(out) == A_NONE ? 2 : 1;
        }), Word();
    }
    if (name == "issubclass") {   // (a bool of typed code too)
        if (!is_typebox(x[0]))
            return throw_text<TypeError>("issubclass() arg 1 must be a class"), Word();
        if (is_tuple_w(x[1])) {
            for (std::int64_t i = 0; i < tuple_size(x[1].p); i++) {
                Word both[2] = {x[0], fields_of(x[1].p)[i]};
                const bool is = dyn_builtin_kw(name, both, 2, {}).i != 0;
                if (raised())
                    return Word();
                if (is)
                    return wi(1);
            }
            return wi(0);
        }
        if (!is_typebox(x[1]))
            return throw_text<TypeError>("issubclass() arg 2 must be a class, a tuple of classes, or a union"), Word();
        const auto* const d = reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p);
        const auto* const t = reinterpret_cast<const Descriptor*>(fields_of(x[1].p)[0].p);
        if (t == snakehead::dyn::builtin_type("tuple"))
            for (const auto& [n, k] : linker.classes)
                if (k->descp == d && k->namedtuple)
                    return wi(1);
        const auto stands = snakehead::dyn::stands_for.load(std::memory_order_relaxed);
        const bool below = snakehead::dyn::subclass_of(d, t) || (stands != nullptr && stands(d, t));
        if (!below && snakehead::dyn::is_protocol(t))
            return throw_refused<TypeError>("issubclass() with a Protocol is not supported in dynamic code yet"), Word();
        return wi(below ? 1 : 0);
    }
    if (name == "callable")
        return box_bool(is_callable_value(x[0]));
    // a local of dynamic code before its first assignment: a word no Any is (Dynamic.local_declaration)
    if (name == "give_back") {   // (a list, the typed one made of it by reference): the end of the call it was made for
        SNAKEHEAD_VM_OWN(own_behind, x[1]);
        if (is_field_list(x[1]))
            give_back_word(x[0], ref_part(x[1].p).of);
        return wp(nullptr);
    }
    if (name == "complex_zero")
        return complex_zero = x[0], wp(nullptr);
    if (name == "omitted")
        return box_type(&snakehead::dyn::omitted);
    if (name == "notimplemented")
        return box_type(&snakehead::dyn::not_implemented);
    if (name == "declined") {   // `return NotImplemented` of a method whose result is a bool
        snakehead::dyn::declined = true;
        return wi(0);
    }
    if (name == "to_raise" || name == "to_cause") {   // raise x, and from x: an exception (of a class, one made of it), or None for a cause
        if (name == "to_cause" && any_kind(x[0]) == A_NONE)
            return x[0];
        const Word e = is_typebox(x[0]) ? dyn_call_any(x, 1, no_names) : x[0];
        if (raised())
            return Word();
        if (any_kind(e) != A_OBJ || !is_instance(e.p, &BaseException::descriptor))
            return throw_text<TypeError>(name == "to_cause" ? "exception causes must derive from BaseException" : "exceptions must derive from BaseException"), Word();
        return e;
    }
    if (name == "digits_of") {   // int(x, base)'s x: its text
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &StrObject::gc_type)
            return x[0];
        if (any_kind(x[0]) != A_OBJ || !is_bytes_like(x[0].p))
            return throw_text<TypeError>("int() can't convert non-string with explicit base"), Word();
        return of_str(str(bview(x[0]).view()));
    }
    if (name == "float_result") {   // what a __float__ returns: (self, the value)
        if (any_kind(x[1]) != A_FLOAT)
            return throw_text<TypeError>(std::string(any_tp_name(x[0])) + ".__float__ returned non-float (type " + any_tp_name(x[1]) + ")"), Word();
        return x[1];
    }
    if (name == "unbound") {
        Word w;
        w.u = UNBOUND;
        return w;
    }
    if (name == "bound") {   // a read that may come before the assignment
        if (x[0].u == UNBOUND)
            return throw_text<UnboundLocalError>("cannot access local variable '" + std::string(as_str(x[1]).view())
                                          + "' where it is not associated with a value"), Word();
        return x[0];
    }
    if (name == "dir" || name == "members") {   // the prompt's dir(x), and what it completes x. with
        if (Word own; name == "dir" && !is_typebox(x[0]) && dunder(x[0], "__dir__", nullptr, 0, &own))
            return raised() ? Word() : dyn_builtin("sorted", &own, 1);   // (what its class says)
        const std::vector<std::string> names = attribute_names(x[0], name == "members");
        shade_word(x[0] = wp(new_list(K_W)));   // (in the argument window: what a collection finds)
        for (const std::string& s : names) {
            const Word w = of_str(str(std::string_view(s)));
            list_at<Word>(x[0].p).append(w);
        }
        return x[0];
    }
    if (name == "delegates")   // (dynamic.hpp)
        return wi(is_gen(x[0]) && yields_anys(x[0].p) ? 1 : 0);
    if (name == "enum_twin") {   // (module, Enum, its members here by position): a typed module's (enum_twins)
        const std::string key = "<enum>" + as_str_text(x[0]) + "." + as_str_text(x[1]);
        Word* slot = find_named(linker.globals, key);
        if (slot == nullptr) {
            slot = new Word;
            linker.globals.emplace_back(key, slot);
        }
        *slot = x[2];
        return wp(nullptr);
    }
    if (name == "answer") {   // what the prompt asked, apart from what the program writes: "\x1e" "A", the text, "\x1e" "Z"
        snakehead::detail::write_mark("\x1e" "A");
        snakehead::write_text(Stream::out, as_str_text(x[0]));
        snakehead::detail::write_mark("\x1e" "Z");
        return wp(nullptr);
    }
    if (name == "peek") {   // x.name, where reading it runs no code of the program's: not a property
        const VClass* c = script_class(x[0]);
        const std::string attr(as_str(x[1]).view());
        if (c != nullptr && field_of(c, attr) < 0 && is_property(c, attr))
            return throw_text<AttributeError>("a property"), Word();
        Word out;
        if (!try_getattr(x[0], attr, &out))
            return throw_text<AttributeError>("no attribute"), Word();
        return out;
    }
    if (name == "bound?")
        return box_bool(x[0].u != UNBOUND);
    if (name == "vars") {   // the prompt's vars(x): a dict of x's attributes, a copy (CPython's is x's own)
        const VClass* c = script_class(x[0]);
        if (c == nullptr) {
            if (is_typebox(x[0]) || (any_kind(x[0]) == A_OBJ && x[0].p != nullptr && x[0].p->type == &fn_class_gctype()))
                return throw_refused<TypeError>("vars() of a '" + std::string(any_type_name(x[0])) + "' is not supported by Snakehead yet"), Word();
#if SNAKEHEAD_VM_LOADING
            if (is_module(x[0]))
                return throw_refused<TypeError>("vars() of a module is not supported by Snakehead yet"), Word();
#endif
            return throw_text<TypeError>("vars() argument must have __dict__ attribute"), Word();
        }
        const Word v = x[0];
        const int attrs = field_of(c, "<attrs>");
        // (n 2: the classes whose attributes' order is not known (Dynamic.unordered), each " " after it)
        const bool more = attrs >= 0 && fields_of(v.p)[attrs].p != nullptr;
        // (one set while __init__ ran comes before others; at the prompt, "* ", every class keeps a record)
        bool known = !more || c->set_slot < 0 || (n == 2 && as_str(x[1]).view().starts_with("* "));
        for (const Descriptor* k = c->descp; k != nullptr; k = k->base)
            if (snakehead::dyn::vars_unordered(n == 2 ? as_str(x[1]).view() : std::string_view(), k->name, more && k != c->descp))
                known = false;
        if (!known && !(n == 2 && as_str(x[1]).view() == "? "))   // ("? ": it does not show)
            return throw_refused<TypeError>("vars() of a '" + short_name(c) + "', whose attributes are not all set in one order, is not supported in dynamic code yet"), Word();
        if (c->closed && !c->slots && (c->set_slot >= 0 || c->has_vars_order)) {   // in the order they were first set
            Word out;
            reflect_vars(v.p, &out);
            return out;
        }
        dict<str, Word> d;
        const Word made = wp(d.object());
        for (std::size_t i = 0; i < c->fields.size(); i++)
            if (Word w; !c->fields[i].empty() && c->fields[i][0] != '<' && !c->fields[i].starts_with("_snk_") && read_field(v.p, static_cast<std::uint32_t>(i), &w)) {
                const Word held = box_field(w, c->image, c->field_types[i]);
                if (raised())
                    return Word();
                d.set(str(c->fields[i]), held);
            }
        if (attrs >= 0 && fields_of(v.p)[attrs].p != nullptr) {
            auto more = dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(v.p)[attrs].p));
            for (const str& k : more.keys())
                d.set(k, *more.find(k));
        }
        return made;
    }
    if (name == "method") {   // types.MethodType(f, o)
        if (!kws.empty() || npos != 2)
            return throw_text<TypeError>("method expected 2 arguments, got " + std::to_string(npos)), Word();
        if (any_kind(x[1]) == A_NONE)
            return throw_text<TypeError>("instance must not be None"), Word();
        const Word made = any_kind(x[0]) == A_OBJ ? of_class(x[1], x[0]) : x[0];
        if (any_kind(made) != A_OBJ || made.p == x[0].p || !is_bound_method(made.p))
            return throw_refused<TypeError>("a method made of a '" + std::string(any_type_name(x[0])) + "' is not supported in dynamic code yet"), Word();
        return made;
    }
    if (name == "wrong_arguments")   // (text, args...): a call whose arguments are not those of the function (Check.wrong_arguments)
        return throw_text<TypeError>(std::string(as_str(x[0]).view())), Word();
    if (name == "defined") {   // a read of the prompt's variable that may not be bound (yet, or any more)
        if (x[0].u == UNBOUND)
            return throw_text<NameError>("name '" + std::string(as_str(x[1]).view()) + "' is not defined"), Word();
        return x[0];
    }
    if (name == "free") {   // the same read in a closure
        if (x[0].u == UNBOUND)
            return throw_text<NameError>("cannot access free variable '" + std::string(as_str(x[1]).view())
                                  + "' where it is not associated with a value in enclosing scope"), Word();
        return x[0];
    }
    if (name == "set_of" || name == "set_ofc") {   // {a, b, ...}: each added in turn
        Object* s = new_set();
        for (std::uint32_t i = 0; i < n && !raised(); i++)
            set_add(s, x[i]);
        if (name == "set_of")
            return wp(s);
        // of constants only: CPython makes them a frozenset constant and merges it into set()
        Object* r = new_set();
        set_merge(r, s);
        return wp(r);
    }
    if (name == "set_keys") {   // set(d) of a typed dict, given the list of its keys: sized for them first
        Object* s = new_set();
        const std::int64_t keys = list_size(x[0].p);
        if (keys * 5 >= 7 * 3)
            set_resize(s, keys * 2);
        set_update(s, x[0]);
        return wp(s);
    }
    if (name == "set") {   // set(), set(iterable)
        if (!kws.empty())
            return throw_text<TypeError>("set() takes no keyword arguments"), Word();
        if (n > 1)
            return throw_text<TypeError>("set expected at most 1 argument, got " + std::to_string(n)), Word();
        return wp(n == 0 ? new_set() : set_of(x[0]));
    }
    if (name == "frozenset") {   // frozenset(), frozenset(iterable): a frozenset is itself
        if (!only({}))
            return Word();
        if (n > 1)
            return throw_text<TypeError>("frozenset expected at most 1 argument, got " + std::to_string(n)), Word();
        if (n == 1 && any_kind(x[0]) == A_OBJ && is_frozenset_object(x[0].p))
            return x[0];
        return wp(freeze(n == 0 ? new_set() : set_of(x[0])));
    }
    if (name == "module_attribute")   // (m, name): a name that module m does not have
        return throw_text<AttributeError>("module '" + std::string(as_str(x[0]).view()) + "' has no attribute '" + std::string(as_str(x[1]).view()) + "'"), Word();
    if (name == "bytes_like") {   // a standard module's parameter `data`: the bytes of what holds bytes, as they are now
        return bytes_taken(x[0]);
    }
    if (name == "__clone__") {
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &ByteArrayObject::gc_type)
            return wbytes(ba(x[0]).copy());
        if (is_array_w(x[0]))
            return from_any(snakehead::dyn::array_slice(to_any(x[0]), snakehead::Bound(nullptr), snakehead::Bound(nullptr), 1));
        const VClass* c = script_class(x[0]);
        if (is_gen(x[0]) || is_dyniter(x[0]))
            return throw_text<TypeError>("cannot pickle '" + std::string(any_tp_name(x[0])) + "' object"), Word();
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &snakehead::dyn::PlainObject::gc_type)
            return wp(static_cast<Object*>(make<snakehead::dyn::PlainObject>()));
        if (c == nullptr)   // a value, a type, a function
            return x[0];
        if (c->exception || c->image == nullptr)
            return throw_refused<TypeError>("a copy of a '" + std::string(any_tp_name(x[0])) + "' is not supported by Snakehead's dynamic code yet"), Word();
        Object* made = new_object(const_cast<VClass*>(c));
        std::copy_n(fields_of(x[0].p), c->fields.size(), fields_of(made));
        for (std::size_t i = 0; i < c->fields.size(); i++) {
            Word& w = fields_of(made)[i];
            if (w.p == nullptr)
                continue;
            if (c->fields[i] == "<attrs>") {   // the attributes set after __init__, and the order of the fields: its own
                dict<str, Word> own;
                own.object()->type = dict_variant<str, v_refs>();
                for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(w.p)).items())
                    own.set(k, v);
                w = wp(own.object());
            } else if (c->fields[i] == "<order>") {
                list<Int> own;
                for (const Int f : list_at<Int>(w.p))
                    own.append(f);
                w = wp(own.object());
            }
        }
        return wp(made);
    }
    if (name == "__alias__") {   // (y, name, y1, name1): y's typed list field made y1's list
        auto slot = [&](Word o, Word field) -> Word* {
            const VClass* c = script_class(o);
            const int i = c == nullptr ? -1 : field_of(c, as_str(field).view());
            if (i < 0 || c->image == nullptr)
                return nullptr;
            const TypeDesc& d = c->image->types[c->field_types[static_cast<std::size_t>(i)]];
            return d.tag == T_LIST && c->image->types[d.a].tag != T_ANY ? &fields_of(o.p)[i] : nullptr;
        };
        Word* const to = slot(x[0], x[1]);
        const Word* const from = slot(x[2], x[3]);
        if (to == nullptr || from == nullptr || to->p == nullptr || from->p == nullptr || plain_type(to->p) != plain_type(from->p))
            return box_bool(false);
        *to = *from;
        return box_bool(true);
    }
    if (name == "__fill__") {   // (y, name, items): the typed list y's field holds given the items
        const VClass* c = script_class(x[0]);
        const auto i = static_cast<std::size_t>(field_of(c, as_str(x[1]).view()));
        Word items;
        if (!dyn_to(x[2], c->image, c->field_types[i], &items) && !raised())
            return throw_text<TypeError>("a copy's items are not of the types of the list's"), Word();
        if (raised())
            return Word();
        Object* const held = fields_of(x[0].p)[i].p;
        for (std::int64_t k = 0; k < list_size(items.p); k++)
            list_append(held, list_get(items.p, k));
        return wp(nullptr);
    }
    if (name == "__fields__") {
        list<Word> names;
        if (const VClass* c = script_class(x[0]))
            for (std::size_t i = 0; i < c->fields.size(); i++) {
                const std::string_view f = c->fields[i];
                if (f == "<attrs>") {
                    if (fields_of(x[0].p)[i].p != nullptr)
                        for (auto [k, v] : dict<str, Word>::of_object(static_cast<VDictS*>(fields_of(x[0].p)[i].p)).items())
                            names.append(of_str(k));
                } else if (!f.starts_with("<"))
                    names.append(of_str(str(f)));
            }
        return wp(names.object());
    }
    if (name == "id") {
        if (!only({}) || !arity(1, 1))
            return Word();
        if (any_kind(x[0]) == A_OBJ && !is_typebox(x[0]))
            return box_int(snakehead::id_number(is_field_list(x[0]) ? identity_of_list(x[0].p) : x[0].p).value());
        // a value that is no object: a number of its own, by its hash and its type
        std::int64_t h = 0;
        const char* bad = nullptr;
        (void)hash_of(x[0], &h, &bad);
        return box_int((std::int64_t{1} << 60) + (h & ((std::int64_t{1} << 56) - 1)) * 8 + static_cast<int>(any_kind(x[0])));
    }
    if (name == "hash")
        return box_int(hash_builtin(x[0]));
    if (name == "dict_of") {   // {k: v, ...}: the keys and values in turn
        dict<AnyKey, Word> d;
        d.display(n / 2, [&](std::int64_t i) { return AnyKey{x[2 * i]}; }, [&](std::int64_t i) { return x[2 * i + 1]; });
        return wp(d.object());
    }
    if (name == "dict") {   // dict(), dict(mapping or pairs), dict(k=v, ...)
        if (npos > 1)
            return throw_text<TypeError>("dict expected at most 1 argument, got " + std::to_string(npos)), Word();
        dict<AnyKey, Word> d;
        if (npos == 1) {
            Word self = wp(d.object());
            Word arg[2] = {self, x[0]};
            (void)dyn_callmethod(arg, 2, "update");
            if (raised())
                return Word();
        }
        for (std::size_t i = 0; i < kws.size(); i++)
            d.set(AnyKey{of_str(str(kws[i]))}, x[npos + i]);
        return wp(d.object());
    }
    if (name == "wraps") {   // functools.wraps(x[1])(x[0])
        if (any_kind(x[0]) == A_OBJ && x[0].p->type == &fn_class_gctype() && any_kind(x[1]) == A_OBJ) {
            static_cast<FnObj*>(x[0].p)->wraps = x[1].p;
            shade_word(wp(x[1].p));
            if (Word theirs = function_dict(x[1], false); theirs.p != nullptr) {   // (its __dict__ too)
                Word both[2] = {function_dict(x[0], true), theirs};
                (void)dyn_callmethod_kw(both, 2, "update", {});
            }
        }
        return x[0];
    }
    if (name == "typename")   // type(x).__name__
        if (const Descriptor* const f = function_type(x[0]); f != nullptr)
            return of_str(str(std::string_view(type_short_name(f))));
    if (name == "typename")
        return of_str(str(std::string_view(any_type_name(x[0]))));
    if (name == "dataclass_fields") {   // the fields of a dataclass or of an object of one: each its name and its options (dynamic.hpp, DataField); None of another
        const VClass* c = script_class(x[0]);
        if (is_typebox(x[0]))
            for (const auto& [n, k] : linker.classes)
                if (k->descp == reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p))
                    c = k;
        if (c != nullptr && !c->namedtuple && !c->is_dataclass && (c->dataclass_eq || c->dataclass_repr))
            return throw_text<TypeError>("the fields of a '" + short_name(c) + "' object, of a class of a loaded module, are not known to Snakehead yet"), Word();
        if (c == nullptr || c->namedtuple || !c->is_dataclass)
            return wi(static_cast<std::int64_t>(anyw::none));
        list<Word> out;
        for (const VClass::Listed& f : c->listed) {
            out.append(of_str(str(std::string_view(c->fields[f.index]))));
            // (the image's options: 1 init, 2 repr, 4 compare, 32 kw_only, 64 a default)
            out.append(box_int((f.opts & 2) / 2 | (f.opts & 4) / 2 | (f.opts & 1) * 8 | (f.opts & 96) / 2));
        }
        return wp(out.object());
    }
    if (name == "exact") {   // x, whose type is the int or the str that the second names, and no Enum's member
        const AnyKind k = any_kind(x[0]);
        if (as_str(x[1]).view() == "int" ? k == A_INT : k == A_OBJ && x[0].p->type == &StrObject::gc_type)
            return x[0];
        return throw_text<TypeError>("expected " + std::string(as_str(x[1]).view()) + ", got " + std::string(any_tp_name(x[0]))), Word();
    }
    if (name == "fspath")   // an object's __fspath__(), where a function takes a str or an os.PathLike[str]
        return has_method(x[0], "__fspath__") ? dyn_callmethod(x, 1, "__fspath__") : x[0];
    if (name == "typeis")   // type(x) is T: by the type's name
        return wi(std::string_view(any_type_name(x[0])) == as_str(x[1]).view() ? 1 : 0);   // (a typed bool)
    if (name == "isinstance_builtin") {   // isinstance(x, tuple / object / range / type): a typed bool
        const std::string_view t = as_str(x[1]).view();
        return wi(t == "object" || (t == "tuple" && (is_tuple_w(x[0]) || is_namedtuple_w(x[0]) || snakehead::dyn::instance_of(to_any(x[0]), snakehead::dyn::builtin_type(t))))
                          || (t == "list" && ((any_kind(x[0]) == A_OBJ && is_list_object(x[0].p)) || snakehead::dyn::instance_of(to_any(x[0]), snakehead::dyn::builtin_type(t))))
                          || (t == "dict" && (is_dict_w(x[0]) || snakehead::dyn::instance_of(to_any(x[0]), snakehead::dyn::builtin_type(t)))) || (t == "range" && is_range(x[0])) || (t == "<sequence>" && (is_range(x[0]) || snakehead::dyn::is_sequence(to_any(x[0]))))
                          || ((t == "set" || t == "frozenset")
                              && (is_set(x[0]) ? is_frozenset_object(x[0].p) == (t == "frozenset") : snakehead::dyn::instance_of(to_any(x[0]), snakehead::dyn::builtin_type(t))))
                          || ((t == "int" || t == "float" || t == "str" || (t == "bytes" && !is_bytes_w(x[0]))) && snakehead::dyn::instance_of(to_any(x[0]), snakehead::dyn::builtin_type(t)))
                          || (is_bytes_w(x[0]) && t == any_type_name(x[0])) || (t == "type" && is_typebox(x[0])) ? 1 : 0);
    }
    return throw_refused<TypeError>("the built-in " + std::string(name) + "() of dynamic code is not supported by Snakehead yet"), Word();
}

Word dyn_unary(DOp op, Word v)
{
    SNAKEHEAD_VM_DEFER(foreign(v), defer(op, {}, {v}))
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
    return snakehead::dyn::unary_error(op, x), Word();
}

// DYN: R[A] = op(R[B], ..., R[B+C-1]), the operation and its name (K[name - 1]) in W
Word dyn_exec(DOp op, std::string_view name, Word* x, std::uint32_t n)
{
    SNAKEHEAD_VM_DEFER((op == DOp::Int || op == DOp::Float || op == DOp::Format || op == DOp::Next) && foreign(x[0]), raw_result(op, defer(op, name, x, n)))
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
            return raised() ? Word() : wI(r.int_value());
        Word out;
        if (dunder(x[0], "__int__", nullptr, 0, &out)) {
            if (raised())
                return Word();
            if (any_kind(out) != A_INT && any_kind(out) != A_BOOL)
                return throw_text<TypeError>(std::string("__int__ returned non-int (type ") + any_tp_name(out) + ")"), Word();
            return wI(any_Int(raw_int(out)));
        }
        if (has_method(x[0], "__index__")) {
            const Word whole = indexed(x[0]);
            return raised() ? Word() : wI(any_Int(raw_int(whole)));
        }
        if (snakehead::Any p; snakehead::dyn::plain_value(to_any(x[0]), p) && snakehead::dyn::unary(DOp::Int, p, r))
            return raised() ? Word() : wI(r.int_value());
        return throw_text<TypeError>(std::string("int() argument must be a string, a bytes-like object or a real number, not '")
                              + any_tp_name(x[0]) + "'"), Word();
    }
    case DOp::Float: {
        snakehead::Any r;
        if (snakehead::dyn::unary(DOp::Float, to_any(x[0]), r))
            return raised() ? Word() : wf(r.float_value());
        Word out;
        if (dunder(x[0], "__float__", nullptr, 0, &out)) {
            if (raised())
                return Word();
            if (any_kind(out) != A_FLOAT)
                return throw_text<TypeError>(std::string(any_tp_name(x[0])) + ".__float__ returned non-float (type " + any_tp_name(out) + ")"), Word();
            return wf(any_float(out));
        }
        if (has_method(x[0], "__index__")) {
            const Word whole = indexed(x[0]);
            if (raised() || (snakehead::dyn::unary(DOp::Float, to_any(whole), r) && raised()))
                return Word();
            return wf(r.float_value());
        }
        if (snakehead::Any p; snakehead::dyn::plain_value(to_any(x[0]), p) && snakehead::dyn::unary(DOp::Float, p, r))
            return raised() ? Word() : wf(r.float_value());
        return throw_text<TypeError>(std::string("float() argument must be a string or a real number, not '") + any_tp_name(x[0]) + "'"), Word();
    }
    case DOp::Format: {
        snakehead::Any r;
        if (snakehead::dyn::format(to_any(x[0]), name, r))
            return from_any(r);
        const Word spec = of_str(str(name));
        if (Word out, s = spec; dunder(x[0], "__format__", &s, 1, &out)) {
            if (!raised() && (any_kind(out) != A_OBJ || out.p->type != &StrObject::gc_type))
                return throw_text<TypeError>(std::string("__format__ must return a str, not ") + any_tp_name(out)), Word();
            return out;
        }
        if (name.empty())
            return of_str(str(any_text(x[0], true)));
        return throw_text<TypeError>(std::string("unsupported format string passed to ") + any_tp_name(x[0]) + ".__format__"), Word();
    }
    case DOp::GetAttr: return dyn_getattr(x[0], name);
    case DOp::SetAttr: dyn_setattr(x[0], name, x[1]); return wp(nullptr);
    case DOp::GetItem: return dyn_getitem(x[0], x[1]);
    case DOp::SetItem: dyn_setitem(x[0], x[1], x[2]); return wp(nullptr);
    case DOp::AsList: return dyn_aslist(x[0]);
    case DOp::Next: {
        if (has_method(x[0], "__next__")) {
            Word out;
            const Word it = new_dyniter(x[0], DI_NEXT, 0);
            if (dyn_step(static_cast<DynIter*>(it.p), &out))
                return out;
            if (raised())
                return Word();
            if (n > 1)
                return x[1];
            auto* const stop = make<StopIteration>();   // (with its own one's args)
            if (const Word args = static_cast<DynIter*>(it.p)->count; any_kind(args) == A_OBJ)
                stop->set_args(args.p);
            return snakehead::raise(stop), Word();
        }
        if (!is_gen(x[0]) && !is_dyniter(x[0]))
            return throw_text<TypeError>(std::string("'") + any_tp_name(x[0]) + "' object is not an iterator"), Word();
        Word out;
        if (is_gen(x[0]) ? gen_next(static_cast<GenObj*>(static_cast<Object*>(x[0].p)), &out)
                         : dyn_step(static_cast<DynIter*>(x[0].p), &out))
            return out;
        if (raised())
            return Word();
        if (n > 1)
            return x[1];
        if (is_gen(x[0]))
            return gen_ended(out), Word();
        auto* stop = make<StopIteration>();
        if (const auto* it = static_cast<DynIter*>(x[0].p); (it->kind == DI_MAP || it->kind == DI_FILTER) && any_kind(it->count) == A_OBJ)
            stop->set_args(it->count.p);
        return snakehead::raise(stop), Word();
    }
    case DOp::Iter: return dyn_iter(x[0], true);
    case DOp::GetSlice:
        if (Word out; dyn_slice_fast(op, x, &out))
            return out;
        return dyn_getslice(x[0], x[1], x[2], x[3]);
    case DOp::SetSlice:
        if (Word out; dyn_slice_fast(op, x, &out))
            return out;
        dyn_setslice(x[0], x[1], x[2], x[3], x[4]);
        return wp(nullptr);
    case DOp::DelItem: dyn_delitem(x[0], x[1]); return wp(nullptr);
    case DOp::Unpack: return dyn_unpack(x[0], name);
    case DOp::Builtin: return dyn_builtin(name, x, n);
    case DOp::IAdd: case DOp::ISub: case DOp::IMul: case DOp::IMatMul: case DOp::ITrueDiv: case DOp::IFloorDiv:
    case DOp::IMod: case DOp::IPow: case DOp::ILShift: case DOp::IRShift: case DOp::IAnd: case DOp::IOr: case DOp::IXor:
        return dyn_inplace(static_cast<DOp>(static_cast<int>(op) - static_cast<int>(DOp::IAdd)), x[0], x[1]);
    case DOp::DelSlice: dyn_delslice(x[0], x[1], x[2], x[3]); return wp(nullptr);
    case DOp::BoxList: return wp(any_list_of(x[0].p));   // a typed list (not an Any): its copy of Anys
    case DOp::CallMethod: return dyn_callmethod(x, n, name);
    case DOp::Call: {
        // "call:/k1,k2": the last arguments passed by those keywords
        Names kws;
        if (spreads(name)) {
            Object* all = spread_args(x, 1, x + 1, kws);
            if (raised())
                return Word();
            x = items_of(all);
            n = static_cast<std::uint32_t>(list_size(all));
        } else if (const auto slash = name.find('/'); slash != std::string_view::npos)
            for (std::string_view rest = name.substr(slash + 1); !rest.empty();) {
                const auto comma = rest.find(',');
                kws.push_back(rest.substr(0, comma));
                rest = comma == std::string_view::npos ? std::string_view{} : rest.substr(comma + 1);
            }
        return dyn_call_any(x, n, kws);
    }
    default: vm_fatal("the register VM met an unknown dynamic operation");
    }
}

#if SNAKEHEAD_VM_LOADING
const VClass* derived_class(const Descriptor* d);   // (derived.inc)
Word class_object_of(const Derived* k);
const Func* own_form_method(Word o, const Descriptor* t, std::string_view name);
#if SNAKEHEAD_VM_BORDER
bool theirs_class_call(const Descriptor* t, std::string_view name, Word* x, std::uint32_t n, const Names& kws, Word* out);
#endif
Word make_derived(Derived* k, Word* x, std::uint32_t n, const Names& kws);
#endif
// x[0](x[1]...), the last arguments by the keywords kws
Word dyn_call_any(Word* x, std::uint32_t n, const Names& kws)
{
#if SNAKEHEAD_VM_BORDER
    if (Word r; kws.empty() && call_compiled(x, n, &r))
        return r;
#endif
    SNAKEHEAD_VM_DEFER(foreign(x[0]), defer(DOp::Call, with_names("call:", kws), x, n))
    if (any_kind(x[0]) == A_OBJ && x[0].p->type == &fn_class_gctype())
        return asked_by_name(static_cast<const FnObj*>(x[0].p)->fn, [&] { return dyn_call_value(x[0], x + 1, n - 1, kws); });
    if (is_native_bound(x[0])) {
        const Word* bound = fields_of(static_cast<DynIter*>(x[0].p)->src.p);
        const std::string_view name = as_str(bound[1]).view();
        if (is_typebox(bound[0])) {   // str.upper(s)
            const auto* t = reinterpret_cast<const Descriptor*>(fields_of(bound[0].p)[0].p);
#if SNAKEHEAD_VM_BORDER && SNAKEHEAD_VM_LOADING
            if (Word r; theirs_class_call(t, name, x, n, kws, &r))
                return r;
#endif
            for (const auto& [link, c] : linker.classes)
                if (const Func* own = c->descp == t && !(c->namedtuple && name == "_make") ? find_method(c, name) : nullptr; own != nullptr) {   // C.m(o, ...), C a class of the program
                    const bool class_level = std::any_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 6 && m.first == name; });
                    if (class_level && (!c->exception || c->derived != nullptr)) {   // (on an object of the class that no __init__ ran on, as C.m() by name)
                        Few<Word> all(n);
#if SNAKEHEAD_VM_LOADING
                        all[0] = c->derived != nullptr ? class_object_of(c->derived) : wp(new_object(const_cast<VClass*>(c)));
#else
                        all[0] = wp(new_object(const_cast<VClass*>(c)));
#endif
                        if (raised())
                            return Word();
                        for (std::uint32_t i = 1; i < n; i++)
                            all[i] = x[i];
                        return dyn_call(own, &all[0], n, 1, kws);
                    }
                    if (class_level)
                            return throw_refused<TypeError>("a static or class method of a class that is a value is not supported in dynamic code yet: name the class"), Word();
                    if (n - 1 <= kws.size())
                        return throw_text<TypeError>(std::string(own->qualname) + "() missing 1 required positional argument: 'self'"), Word();
#if SNAKEHEAD_VM_LOADING
                    // (an object of a class that stands for this one: by the form that takes it)
                    if (const Func* const f = own_form_method(x[1], t, name); f != nullptr)
                        return dyn_call(f, x + 1, n - 1, 1, kws);
#endif
                    if (!snakehead::dyn::instance_of(to_any(x[1]), t))
                        return throw_refused<TypeError>(std::string(snakehead::type_attr_qualname(t).view()) + "." + std::string(name) + "() of a '" + any_tp_name(x[1])
                                                     + "', which is no object of the class, is not supported in dynamic code yet"), Word();
                    if (const Descriptor* const k = any_kind(x[1]) == A_OBJ && script_class(x[1]) != nullptr ? snakehead::dyn::seen_as(script_class(x[1])->descp, t) : t; k != t)   // (its copy's method: the objects are laid out otherwise)
                        for (const auto& [_, copy] : linker.classes)
                            if (copy->descp == k)
                                own = find_method(copy, name);
                    return dyn_call(own, x + 1, n - 1, 1, kws);
                }
            if (name == "_make") {   // a NamedTuple's
                if (n != 2 || !kws.empty())
                    return throw_text<TypeError>(std::string(snakehead::type_attr_name(t).view()) + "._make() takes 2 positional arguments but "
                                          + std::to_string(n) + (n == 1 ? " was" : " were") + " given"), Word();
                const VClass* c = nullptr;
                for (auto& [link, k] : linker.classes)
                    if (k->descp == t)
                        c = k;
                const Word items = dyn_aslist(x[1]);
                if (raised())
                    return Word();
                const std::int64_t given = list_size(items.p);
                if (given != static_cast<std::int64_t>(c->eq_fields.size()))
                    return throw_text<TypeError>("Expected " + std::to_string(c->eq_fields.size()) + " arguments, got " + std::to_string(given)), Word();
                list<Word> call;
                call.append(bound[0]);
                for (std::int64_t i = 0; i < given; i++)
                    call.append(any_of_element(items.p, i));
                return dyn_call_any(items_of(call.object()), static_cast<std::uint32_t>(given) + 1, no_names);
            }
            if (name == "fromkeys" && (n == 2 || n == 3)) {   // a class method
                const Word keys = dyn_aslist(x[1]);
                if (raised())
                    return Word();
                dict<AnyKey, Word> d;
                for (std::int64_t i = 0; i < list_size(keys.p); i++)
                    d.set(AnyKey{any_of_element(keys.p, i)}, n == 3 ? x[2] : wp(nullptr));
                return wp(d.object());
            }
            if (name == "maketrans" && std::string_view(t->name) == "str") {   // a static method
                shade_word(x[0] = of_str(str("")));
                return dyn_callmethod_kw(x, n, name, kws);
            }
            {
                list<snakehead::Any> given;
                for (std::uint32_t i = 1; i < n; i++)
                    given.append(to_any(x[i]));
                snakehead::Any out;
                if (snakehead::dyn::type_method(t->name, name, static_cast<ListObject<snakehead::Any>*>(given.object())->items.begin(),
                                                n - 1 - kws.size(), kws.data(), kws.size(), bytes_host, out))
                    return from_any(out);
            }
            if (n - 1 <= kws.size())
                return throw_text<TypeError>("unbound method " + std::string(t->name) + "." + std::string(name) + "() needs an argument"), Word();
            if (!snakehead::dyn::instance_of(to_any(x[1]), t))
                return throw_text<TypeError>("descriptor '" + std::string(name) + "' for '" + t->name + "' objects doesn't apply to a '"
                                      + any_tp_name(x[1]) + "' object"), Word();
            if (const Descriptor* const base = snakehead::dyn::held_base(to_any(x[1]), t); base != nullptr)   // dict.get(d, k), d of a class below dict: not d.get()
                for (const auto& [link, c] : linker.classes)
                    if (const Func* own = c->descp == base ? find_method(c, name) : nullptr; own != nullptr)
                        return dyn_call(own, x + 1, n - 1, 1, kws);
            return dyn_callmethod_kw(x + 1, n - 1, name, kws);
        }
        shade_word(x[0] = bound[0]);
        return dyn_callmethod_kw(x, n, name, kws);
    }
    {
        // a type object: its class made with the arguments, as CPython makes it
        if (is_typebox(x[0])) {
            const Descriptor* d = reinterpret_cast<const Descriptor*>(fields_of(x[0].p)[0].p);
            if (const std::string_view of = snakehead::type_short_name(d); snakehead::dyn::builtin_type(of) == d)
                return dyn_builtin_kw(of, x + 1, n - 1, kws);
            if (const std::string_view made = snakehead::dyn::container_made(d); !made.empty())   // list[int]()
                return dyn_builtin_kw(made, x + 1, n - 1, kws);
            if (snakehead::dyn::is_protocol(d))
                return throw_text<TypeError>("Protocols cannot be instantiated"), Word();
            if (const std::string* const text = snakehead::dyn::abstract_text(d)) [[unlikely]]
                return throw_text<TypeError>(*text), Word();
#if SNAKEHEAD_VM_LOADING
            if (const VClass* const k = derived_class(d)) [[unlikely]]
                return make_derived(k->derived, x, n, kws);
#endif
            if (Word members, m; enum_members(x[0], &members)) {   // an Enum: the member with that value
                if (n != 2 || !kws.empty())
                    return throw_text<TypeError>(std::string(snakehead::type_short_name(d)) + "(...) of an Enum takes a member's value"), Word();
                if (enum_find(members, x[1], &m))
                    return raised() ? Word() : m;
                Word asked[2] = {x[0], x[1]};
                if (m = dyn_callmethod_kw(asked, 2, "_missed_", {}); raised() || any_kind(m) != A_NONE)
                    return raised() ? Word() : m;
                return throw_text<ValueError>(any_text(x[1], false) + " is not a valid " + std::string(snakehead::type_attr_qualname(d).view())), Word();
            }
            static std::unordered_map<const Descriptor*, VClass*> made;   // (a class that was called: there may be many to look through)
            VClass*& vc = made[d];
            if (vc == nullptr)
                for (auto& [n_, c] : linker.classes)
                    if (c->descp == d)
                        vc = c;
            if (vc == nullptr && kws.empty())
                for (const BuiltinExc& b : builtin_excs)
                    if (b.desc == d) {
                        shade_word(x[0] = wp(b.make()));
                        set_exception_args_from(x, n);
                        return raised() ? Word() : x[0];
                    }
            if (vc == nullptr)
                return throw_refused<TypeError>("calling the type object " + snakehead::type_repr(d).text() + " is not supported yet"), Word();
            if (const Func* const own = find_method(vc, "_snk_make"); own != nullptr) {   // (a class with a __new__)
                Few<Word> all(n);
                all[0] = wp(new_object(vc));
                for (std::uint32_t i = 1; i < n; i++)
                    all[i] = x[i];
                return dyn_call(own, &all[0], n, 1, kws);
            }
            Word obj = wp(new_object(vc));
            if (const Func* init = find_method(vc, "__init__")) {
                shade_word(x[0] = obj);   // self, in the argument window (a compaction updates it there)
                dyn_call(init, x, n, 1, kws);
                if (raised())
                    return Word();
                obj = x[0];
            } else if (vc->exception) {   // BaseException's: its args
                if (!kws.empty())
                    return throw_text<TypeError>(short_name(vc) + "() takes no keyword arguments"), Word();
                shade_word(x[0] = obj);
                set_exception_args_from(x, n);
                if (raised())
                    return Word();
                obj = x[0];
            } else if (n > 1)
                return throw_text<TypeError>(short_name(vc) + "() takes no arguments"), Word();
            return obj;
        }
        // an object of a class with __call__: that method, the object as self
        if (const VClass* c = script_class(x[0]); c != nullptr)
            if (const Func* f = find_method(c, "__call__"))
                return dyn_call(f, x, n, 1, kws);
        return snakehead::dyn::not_callable(to_any(x[0])), Word();
    }
}

// -- jobs (SPEC.md 5.3): run at their submit --------------------------------------------------

Word executor_new(bool given, std::int64_t workers)
{
    if (given && workers <= 0)
        return raise_text<ValueError>("max_workers must be greater than 0"), wp(nullptr);
    return wp(new_words(executor_class, "InterpreterPoolExecutor", 1, 0));
}

Word job_new(Word ex)
{
    if (fields_of(ex.p)[0].u != 0)
        return raise_text<RuntimeError>("cannot schedule new futures after shutdown"), wp(nullptr);
    return wp(new_words(future_class, "Future", 3, 0));
}

// -- pickle (stdlib/_snakehead_pickle.py; snakehead::pickle in modules.hpp says what each gives) --

VClass* pickled_class(Word type)
{
    if (is_typebox(type))
        for (const auto& [n, c] : linker.classes)
            if (c->descp == reinterpret_cast<const Descriptor*>(fields_of(type.p)[0].p))
                return c->image == nullptr || c->host_based ? nullptr : c;
    return nullptr;
}
Word pickle_classes()
{
    // (those of the datetime that a loaded module finds first, else of pickle's own image: a program and the library that it loads
    // may each have a datetime.date)
    const Image* first = native_image;
#if SNAKEHEAD_VM_LOADING
    if (const Image* const given = image_giving("datetime"); given != nullptr)
        first = given;
#endif
    list<Word> out;
    for (const bool own : {true, false})
        for (const auto& [n, c] : linker.classes)
            if (c->image != nullptr && !c->host_based && (c->image == first) == own)
                out.append(box_type(c->descp));
    return wp(out.object());
}
Word function_attributes(Word f) { return function_dict(f, true); }
Word types_about(Word type)
{
    snakehead::Any base, names;
    snakehead::dyn::about_type(to_any(type), base, names);
    list<Word> out;
    out.append(from_any(base));
    out.append(from_any(names));
    return wp(out.object());
}
Word pickle_blank(Word type)
{
    VClass* c = pickled_class(type);
    if (c == nullptr || c->exception)
        return wp(nullptr);
#if SNAKEHEAD_VM_LOADING
    if (c->image->loaded)   // (code that the program did not come with reads a field of another type without asking whether it is set)
        for (std::size_t i = 0; i < c->fields.size(); i++)
            if (!c->fields[i].starts_with('<') && c->image->types[c->field_types[i]].tag != T_ANY)
                return wp(nullptr);
#endif
    return wp(new_object(c));
}
// Dyn_tables.held_text's
std::string held_text(const Image* im, std::uint32_t t)
{
    const TypeDesc& d = im->types[t];
    std::string all;
    switch (d.tag) {
    case T_OPT: return held_text(im, d.a);
    case T_LIST: return "l" + held_text(im, d.a);
    case T_DICT: return "d" + held_text(im, d.b);
    case T_TUPOF:
        all = held_text(im, d.a);
        return all == "." ? all : "u" + all;
    case T_TUPLE:
        for (const std::uint32_t i : d.items)
            all += held_text(im, i);
        return all.find_first_not_of('.') == std::string::npos ? "." : "(" + all + ")";
    case T_ANY:   // (a union's: the types of its containers)
    case T_UNION: {
        int n = 0;
        for (const std::uint32_t i : d.items)
            if (const std::string one = held_text(im, i); one != ".")
                all += one, n++;
        return n == 0 ? "." : n == 1 ? all : "<" + all + ">";
    }
    default: return ".";
    }
}
Word pickle_facts(Word type)
{
    const VClass* c = pickled_class(type);
    if (c == nullptr)
        return wp(nullptr);
    list<Word> out;
    out.append(of_str(str(std::string_view(c->exception ? "exception" : c->namedtuple ? "namedtuple" : c->slots ? "slots" : c->frozen ? "frozen" : "object"))));
    std::string special;
    for (const VClass* k = c; k != nullptr; k = k->base_vc)
        for (const auto& [n, f] : k->methods)
            if (n.starts_with("__"))
                special += std::string(n) + " ";
            else if (n == "_snk_make")   // (Syntax.New_method)
                special += "__new__ ";
    if (class_attr(c, "__slots__") != nullptr)
        special += "__slots__ ";
    for (const auto& [m, kind] : c->members)
        if (kind == 5)   // (is_property)
            special += "=" + std::string(m) + " ";
    out.append(of_str(str(std::string_view(special))));
    std::string modules;
    for (const VClass* k = c; k != nullptr; k = k->base_vc)
        modules += snakehead::type_attr_module(k->descp).text() + " ";
    out.append(of_str(str(std::string_view(modules))));
    std::string held;
    for (std::size_t i = 0; i < c->fields.size(); i++)
        if (!c->fields[i].starts_with("<"))
            if (const std::string what = held_text(c->image, c->field_types[i]); what != ".")
                held += std::string(c->fields[i]) + ":" + what + ";";
    out.append(of_str(str(std::string_view(held))));
    for (const std::string_view f : c->fields)
        if (!f.starts_with("<")) {
            out.append(of_str(str(f)));
            out.append(box_bool(std::none_of(c->members.begin(), c->members.end(), [&](const auto& m) { return m.second == 9 && m.first == f; })));
        }
    return wp(out.object());
}
