// SPDX-License-Identifier: MIT
// snakehead::Any: an explicit `Any` of the program (specification 3.2). A tagged box of 16 bytes,
// a value: None, an int, a float, a bool, or a heap object (a str, a list[Any], a dict[str, Any],
// an object of a class), with the object's type. The tag is the boxed value's own Descriptor,
// the type identity isinstance already uses: an object's own (StrObject's, ListObject<Any>'s, a
// class's), or one of the built-in number types' (int_type, float_type, bool_type: what type(x)
// gives for a number, which no object has). isinstance(v, list) and the other built-in types
// read the tag's kind; reading the value back checks the tag itself. Boxing allocates
// nothing; the collector traces the object a box holds.
//
// The compiler uses a box only through these functions: box() stores a value, any_is_*()
// test what it holds (isinstance), unbox_*() read it back as the type a test narrowed it to.
// A read checks the tag again: a bool read as an int (isinstance(True, int) holds, but the
// value would print as 1) and a field changed since its test are TypeErrors, raised (pending).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <variant>
#endif

#include "bytes.hpp"
#include "core.hpp"
#include "dict.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

class Any {
public:
    Any() = default;   // None
    // Assigned only as a variable, never as a temporary: a container gives an element as a
    // value, and xs[i] = v on it would store nothing (set() stores; SPEC.md 5.3 T7).
    Any(const Any&) = default;
    Any(Any&&) = default;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    Any& operator=(const Any& v) &   // (its Int's own assignment is not the default one there; what stores an Any names the holder)
    {
        std::memmove(static_cast<void*>(this), static_cast<const void*>(&v), sizeof(Any));
        return *this;
    }
#else
    Any& operator=(const Any&) & = default;
    Any& operator=(Any&&) & = default;
#endif
    Any& operator=(const Any&) && = delete;
    Any& operator=(Any&&) && = delete;

    inline bool is_none() const { return type_ == nullptr; }
    // the same type and the very same value or object: no __eq__ is asked, and a nan is itself
    inline bool same_bits(const Any& o) const
    {
        if (type_ != o.type_ || type_ == nullptr)
            return type_ == o.type_;
        switch (type_->kind) {
        case Kind::Bool: return b_ == o.b_;
        case Kind::Int: return std::memcmp(&i_, &o.i_, sizeof i_) == 0;
        case Kind::Float: return std::memcmp(&f_, &o.f_, sizeof f_) == 0;
        default: return p_ == o.p_;
        }
    }
    inline const Descriptor* type() const { return type_; }
    // What kind of value it holds: its tag's (Kind::None for None).
    inline Kind kind() const { return type_ != nullptr ? type_->kind : Kind::None; }
    // The heap object it holds (a str, a container, an object), or null.
    inline Object* object() const { return holds_object() ? p_ : nullptr; }
    // The same where its type is known to be an object's.
    inline Object* object_unchecked() const { return p_; }

    inline void trace_fields(Tracer& t) const
    {
        if (holds_object())
            t.edge(p_);
        else if (kind() == Kind::Int)
            trace(t, i_);   // a big int's Big
    }

    static inline Any of_int(Int v)
    {
        Any a;
        a.type_ = &int_type;
        a.i_ = v;
        return a;
    }
    static inline Any of_int(std::int64_t v) { return of_int(Int::fit(v)); }
    static inline Any of_int(int v) { return of_int(Int(v)); }
    static inline Any of_float(double v)
    {
        Any a;
        a.type_ = &float_type;
        a.f_ = v;
        return a;
    }
    static inline Any of_bool(bool v)
    {
        Any a;
        a.type_ = &bool_type;
        a.b_ = v;
        return a;
    }
    // An object with its type (its own descriptor); null (a str's for the empty str) as given.
    static inline Any of_object(const Descriptor* type, Object* p)
    {
        Any a;
        a.type_ = type;
        a.p_ = p;
        return a;
    }

    // A type object (type[C], a class named as a value): its descriptor, a static one that the
    // collector never sees (the box's tag is type_type)
    static inline Any of_type(const Descriptor* d)
    {
        Any a;
        a.type_ = &type_type;
        a.d_ = d;
        return a;
    }
    inline const Descriptor* type_value() const { return d_; }

#if !defined(SNAKEHEAD_THREADS)
    // The first of [p, end) that a trace has to look at: groups of small ints and of floats, which
    // hold no reference, are passed over (a long list of numbers: ListObject::trace_from), and None.
    static inline const Any* past_numbers(const Any* p, const Any* end)
    {
        while (p != end && p->type_ == nullptr)
            ++p;
        for (; end - p >= 4; p += 4) {
            const Descriptor* const type = p->type_;
            if (type != &int_type && type != &float_type)
                break;
            const std::uintptr_t t = reinterpret_cast<std::uintptr_t>(type);
            std::uintptr_t other = 0;
            std::uint64_t words = 0;
            for (int k = 0; k < 4; k++) {
                std::uint64_t w;
                std::memcpy(&w, &p[k].i_, sizeof w);
                other |= reinterpret_cast<std::uintptr_t>(p[k].type_) ^ t;
                words |= w;
            }
            if (other != 0 || (type == &int_type && (words & 1) != 0))
                break;
        }
        return p;
    }
#endif

    friend inline bool operator==(const Any& a, none_t) { return a.is_none(); }

    inline Int int_value() const { return i_; }
    inline double float_value() const { return f_; }
    inline bool bool_value() const { return b_; }

private:
    inline bool holds_object() const
    {
        const Kind k = kind();
        return k != Kind::None && k != Kind::Int && k != Kind::Bool && k != Kind::Float && k != Kind::Type;
    }

    const Descriptor* type_ = nullptr;
    union {
        Int i_ = Int();
        double f_;
        bool b_;
        Object* p_;
        const Descriptor* d_;
    };
};

// Any | None: Any holds None
template <>
struct detail::or_none<Any> {
    using type = Any;
};

// -- boxing -----------------------------------------------------------------------------

// (dict.hpp's object_equal: an object of a class that is not known there)
template <class T>
inline Any box_object(const Descriptor* type, T* o) { return Any::of_object(type, o); }
inline Any box(Int v) { return Any::of_int(v); }
inline Any box(double v) { return Any::of_float(v); }
// (no pointer: one to a class that is only declared there would be true)
template <std::same_as<bool> B>
inline Any box(B v) { return Any::of_bool(v); }
inline Any box(std::monostate) { return Any(); }   // a union's None
inline Any box(NoneType) { return Any(); }
inline Any box(const Any& a) { return a; }
inline Any box(const str& s) { return Any::of_object(&StrObject::descriptor, s.object()); }
inline Any box(const list<Any>& xs) { return Any::of_object(&ListObject<Any>::descriptor, xs.object()); }
inline Any box(const bytes& b) { return Any::of_object(&BytesObject::descriptor, b.object()); }
inline Any box(const bytearray& b) { return Any::of_object(&ByteArrayObject::descriptor, b.object()); }
// How a typed list held by an Any is read and changed (dynamic.hpp's list_kind)
struct ListKind {
    const Descriptor* type;   // ListObject<T>'s
    std::size_t (*size)(Object* of);
    bool (*read)(Object* of, std::size_t i, Any& out);   // item i as it is now; false past the end
    Any (*slice)(Object* of, Bound lo, Bound hi, Int step);      // a list[Any] of its own
    void (*erase)(Object* of, Bound lo, Bound hi, Int step);
    // null where dynamic code cannot make an item of it yet (a list of tuples)
    bool (*fits)(const Any& x);
    void (*set)(Object* of, std::size_t i, const Any& x);
    void (*append)(Object* of, const Any& x);
    void (*splice)(Object* of, Bound lo, Bound hi, Int step, const list<Any>& xs);   // xs, which all fit, in place of a slice
    bool (*take)(Object* of, std::int64_t at, Any* out);   // the item at `at` out of the list (from the end, if negative); false: none there
    bool (*just_one)(const Any& x);                        // fits(x), and is one without a conversion (no int for a float)
    bool (*just)(Object* of, const list<Any>& was);        // whether its items are just those, each of its own type and value
    bool (*exchange)(Object* of, const list<Any>& was, const list<Any>& now);   // `now`, which all fit, for all items, where those are just `was`
    const dyn::Kinds* (*held)() = nullptr;   // what a list[T] of typed code's may have in it
    bool lists = false;   // whether there are lists in it, each of which may be one of Anys once no typed code has it
};
namespace dyn {
SNAKEHEAD_INLINE bool has_gone(const Object* l) noexcept { return static_cast<const ListObject<Any>*>(l)->items.gone(); }
}
// A typed list (list[int]) as an Any: the list itself, by reference. What dynamic code does with it
// reads and changes that one, and storing a value of another type is a TypeError. `is`, id() and
// copy.deepcopy tell it by `of`.
// (Its own items stay empty: what takes a whole list has a copy of them, dynamic.cpp's list_of.)
#if defined(SNAKEHEAD_THREADS)
template <class T>
using CountedOf = std::atomic<T>;
#else   // (a machine may have no such instruction)
template <class T>
class CountedOf {
public:
    constexpr explicit CountedOf(T n) : n_(n) {}
    T load(std::memory_order) const { return n_; }
    void store(T n, std::memory_order) { n_ = n; }
    void fetch_sub(T n, std::memory_order) { n_ -= n; }
    bool compare_exchange_weak(T& was, T now, std::memory_order, std::memory_order)
    {
        if (n_ != was)
            return was = n_, false;
        return n_ = now, true;
    }

private:
    T n_;
};
#endif
using Counted = CountedOf<std::uint32_t>;
struct FieldList final : ListObject<Any> {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* of = nullptr;
    const ListKind* kind = nullptr;
    const char* text = nullptr;   // "list[int]"
    // Whether `of` is a list that dynamic code made, which is this typed one now (list<Any>::go). Once it is one of Anys again (dynamic.hpp, loosen), or
    // of another type, this says nothing any more, and who has an Any of it finds the list by `of`.
    bool dynamic = false;
    // Who has it: how many operations of dynamic code are at it (one each, where threads share it), how many calls of typed code it is given to
    // (hold_one each), and whether typed code keeps it. While neither of the last two is there, a value of another type makes it a list of Anys.
    static constexpr std::uint32_t change_one = 1, hold_one = 1u << 10, kept = 1u << 30, leaving = 1u << 31;
    Counted state{kept};
    enum Plain : std::uint8_t { Other, Ints, Floats, Strs };
    // (dynamic) What kinds of values went out of it, before it was a typed list and since: it is a list[T] for typed code only where each is a T
    CountedOf<const dyn::Kinds*> left{nullptr};
    Plain plain = Other;   // ... while no typed code holds it, what its items are: no mark is on such a list (plain_list)
    Plain items_are = Other;   // ... and at any time
    std::uint32_t touched = 0;   // the operations of dynamic code on it since no typed code holds it (dynamic.cpp, touch)
    Object* inside = nullptr;   // the lists in it that are held with it, each as often as it was: a list[Any] of them (dyn::held_with)
    bool loose() const { return state.load(std::memory_order_relaxed) < hold_one; }
    // Whether its list is still it
    bool now() const { return !dynamic || static_cast<const ListObject<Any>*>(of)->items.gone_to() == this; }
    inline void trace_fields(Tracer& t) const
    {
        ListObject<Any>::trace_fields(t);
        t.edge(of);
        t.edge(inside);
    }
    inline std::size_t trace_from(Tracer& t, std::size_t from, std::uint64_t max_marks) const
    {
        if (from == 0) {
            t.edge(of);
            t.edge(inside);
        }
        return ListObject<Any>::trace_from(t, from, max_marks);
    }
};
// What dynamic code's list a is: the typed list that its items are in, by what an Any has for it, or null, a list of Anys.
// (Where threads share it, another one may make it a list of Anys again at any time, unless typed code has it: ChangingTyped, dynamic.cpp)
SNAKEHEAD_INLINE FieldList* typed_now(const Any& a)
{
    const Object* o = a.object_unchecked();
    if (a.type() == &FieldList::descriptor) {
        const auto* const f = static_cast<const FieldList*>(o);
        if (!f->dynamic)
            return const_cast<FieldList*>(f);
        o = f->of;
    } else if (a.type() != &ListObject<Any>::descriptor) [[likely]] {
        return nullptr;
    }
    return static_cast<FieldList*>(static_cast<const ListObject<Any>*>(o)->items.gone_to());
}
// its items as a list of its own
list<Any> field_list_items(const Any& a);
namespace dyn {
// ... and the list itself, for typed code that takes a list[Any]: one of Anys whose items are the typed list's (Went)
list<Any> shared_list(const Any& a);
}
// a type object (snakehead::Any::of_type)
inline Any box(const Descriptor* d) { return d == nullptr ? Any() : Any::of_type(d); }
inline Any box(const dict<str, Any>& d) { return Any::of_object(&DictObject<str, Any>::descriptor, d.object()); }
// An object of a class (None for a null pointer): its own type, a subclass's where it is one.
inline Any box(const Object* o)
{
    return o == nullptr ? Any() : Any::of_object(descriptor_of(o), const_cast<Object*>(o));
}
// A typed module's Enum that dynamic code uses (compiler/ocaml/src/semantic/enum_twins.ml), which has an
// enum_twin_ giving the name its members are known by there: in an Any it is dynamic code's object for the
// member. (dynamic.cpp; None before that code has given them)
namespace dyn {
int enum_twin(const char* name);   // the Enum's number here, for the program
Any enum_member(int twin, int position);
int enum_position(int twin, const Any& a);   // -1: a is no member of it
template <class E>
    requires (requires { enum_twin_(E{}); })
inline int enum_number()
{
    static const int number = enum_twin(enum_twin_(E{}));
    return number;
}
}  // namespace dyn
template <class E>
    requires (requires { enum_twin_(E{}); })
inline Any box(E member)
{
    return dyn::enum_member(dyn::enum_number<E>(), static_cast<int>(member));
}
// A value class (a frozen dataclass or NamedTuple of values, a C++ struct) that dynamic code may
// hold: the value goes into an Any in an object of its own, a copy, whose type is the class's
// descriptor; what reads it back copies it out. Typed code pays for none of it.
template <class T>
concept BoxedValue = requires { typename T::value_box_; };
template <class T>
struct ValueBox final : Object {
    static const GcType gc_type;
    static constexpr const Descriptor& descriptor = T::descriptor;
    T value;
    // (nothing but copy.deepcopy, on its own new copy, stores into one again)
    explicit ValueBox(const T& v) : value(stored_new(this, v)) {}
    void trace_fields(Tracer& t) const
    {
        if constexpr (requires { value.trace_fields(t); })
            value.trace_fields(t);
    }
};
template <class T>
const GcType ValueBox<T>::gc_type = detail::with_id(heap_type<ValueBox<T>>(), detail::value_type);
template <class T>
T* boxed_value(Object* o) { return &static_cast<ValueBox<T>*>(o)->value; }
template <BoxedValue T>
inline Any box(const T& v)
{
    return Any::of_object(&T::descriptor, make<ValueBox<T>>(v));
}
// a union's value, by the member it holds (an element of a tuple: zip_longest's)
template <class... Ts>
    requires ((requires (const Ts& x) { box(x); }) && ...)
inline Any box(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) { return box(x); }, v);
}
// A tuple of any length: a tuple of its elements boxed; one of Anys as it is.
inline Any box(const tuple_of<Any>& xs) { return Any::of_object(&tuple_type, xs.object()); }
template <class T>
    requires (requires (const T& x) { box(x); })
inline Any box(const tuple_of<T>& xs)
{
    tuple_of<Any> items;
    for (std::int64_t i = 0; i < xs.size().value(); ++i)
        items.append(box(xs[Int(i)]));
    return Any::of_object(&tuple_type, items.object());
}
// A tuple, or a tuple key (dict[tuple[...], V] and the like): its elements boxed into a tuple, so that a
// KeyError keeps the key itself and not its repr text. An element Any cannot box (a
// frozenset) gives no box, and dict.hpp's key_args falls back to the repr.
// (BoxOf: a tuple within a tuple too, which a box() would not find in its own declaration)
namespace detail {
template <class T>
struct BoxOf {
    static constexpr bool ok = requires (const T& x) { box(x); };
    static Any make(const T& x) { return box(x); }
};
template <class... Ts>
struct BoxOf<std::tuple<Ts...>> {
    static constexpr bool ok = (BoxOf<Ts>::ok && ...);
    static Any make(const std::tuple<Ts...>& t)
    {
        return std::apply([](const auto&... xs) {
            return Any::of_object(&tuple_type, list<Any>{BoxOf<std::remove_cvref_t<decltype(xs)>>::make(xs)...}.object());
        }, t);
    }
};
// a two-element tuple is a std::pair in the generated C++
template <class A, class B>
struct BoxOf<std::pair<A, B>> {
    static constexpr bool ok = BoxOf<A>::ok && BoxOf<B>::ok;
    static Any make(const std::pair<A, B>& p)
    {
        return Any::of_object(&tuple_type, list<Any>{BoxOf<A>::make(p.first), BoxOf<B>::make(p.second)}.object());
    }
};
}  // namespace detail

template <class... Ts>
    requires (detail::BoxOf<std::tuple<Ts...>>::ok)
inline Any box(const std::tuple<Ts...>& t) { return detail::BoxOf<std::tuple<Ts...>>::make(t); }
template <class A, class B>
    requires (detail::BoxOf<std::pair<A, B>>::ok)
inline Any box(const std::pair<A, B>& p) { return detail::BoxOf<std::pair<A, B>>::make(p); }

// x is obj: the box holds that very object (or both are None).
inline bool any_is(const Any& a, const Any& b)
{
    if (a.kind() == Kind::Type || b.kind() == Kind::Type)   // type objects: the same class
        return a.kind() == b.kind() && a.type_value() == b.type_value();
    return a.type() == b.type() && a.object() == b.object() && (a.is_none() || a.object() != nullptr);
}

// -- isinstance --------------------------------------------------------------------------

// The built-in types by the tag's kind: a box holds a list[Any] or a dict[str, Any] only, but
// isinstance(v, list) is true of any list, as in CPython (unbox_list reads only a list[Any]).
inline bool any_is_int(const Any& a) { return a.kind() == Kind::Int || a.kind() == Kind::Bool; }
inline bool any_is_float(const Any& a) { return a.kind() == Kind::Float; }
inline bool any_is_bool(const Any& a) { return a.kind() == Kind::Bool; }
inline bool any_is_str(const Any& a) { return a.kind() == Kind::Str; }
inline bool any_is_list(const Any& a) { return a.kind() == Kind::List; }
inline bool any_is_dict(const Any& a) { return a.kind() == Kind::Dict; }
inline bool any_is_bytes(const Any& a) { return a.type() == &BytesObject::descriptor; }
inline bool any_is_bytearray(const Any& a) { return a.type() == &ByteArrayObject::descriptor; }
// (a NamedTuple is a tuple too)
inline bool any_is_tuple(const Any& a)
{
    return a.type() == &tuple_type || (a.object() != nullptr && a.type()->tuple_items != nullptr);
}
namespace dyn {
// The kind of a value that is none of an object of a class, a tuple, a bytes...; 0: it is such a one
SNAKEHEAD_INLINE std::uint32_t basic_kind(const Any& x) noexcept
{
    const Descriptor* const d = x.type();
    if (x.is_none())
        return Kinds::None;
    if (d == &int_type)
        return Kinds::Int;
    if (d == &StrObject::descriptor)
        return Kinds::Str;
    if (d == &float_type)
        return Kinds::Float;
    if (d == &bool_type)
        return Kinds::Bool;
    return d->kind == Kind::List ? Kinds::List : d->kind == Kind::Dict ? Kinds::Dict : d->kind == Kind::Set ? Kinds::Set : 0;
}
SNAKEHEAD_INLINE bool Went<Any>::known(const Kinds* k, const Any& x) noexcept
{
    if (k == nullptr)
        return false;
    if (const std::uint32_t basic = basic_kind(x); basic != 0) [[likely]]
        return (k->basics & basic) != 0;
    return x.type() == &tuple_type ? kinds_know_tuple(k, x) : k->has_type(x.type());
}
// (a tuple's kind is its items': of two it is not said here)
SNAKEHEAD_INLINE bool Went<Any>::same_kind(const Any& a, const Any& b) noexcept { return a.type() == b.type() && a.type() != &tuple_type; }
inline void Went<Any>::take_left(const Object* to, const Kinds* left)
{
    static_cast<FieldList*>(const_cast<Object*>(to))->left.store(left, std::memory_order_relaxed);
}
}
namespace detail {
// Descriptor::tuple_items of the NamedTuple class T
template <class T>
Any namedtuple_items(const Object* o)
{
    const auto items = [&] {
        if constexpr (BoxedValue<T>)
            return as_tuple_(*boxed_value<T>(const_cast<Object*>(o)));
        else
            return as_tuple_(static_cast<const T*>(o));
    }();
    if constexpr (requires { box(items); })
        return box(items);
    else {
        raise_kind(FaultKind::TypeError, "a NamedTuple with a field that an Any cannot hold, held as an object and read as a tuple, is not supported yet");
        return Any::of_object(&tuple_type, tuple_of<Any>().object());
    }
}
// The items of an Any that any_is_tuple: a tuple's own, a NamedTuple's fields in a new one
SNAKEHEAD_RAISES SNAKEHEAD_INLINE tuple_of<Any> tuple_in(const Any& a)
{
    const Any t = a.type() == &tuple_type ? a : a.type()->tuple_items(a.object());
    return tuple_of<Any>(list<Any>::of_object(static_cast<ListObject<Any>*>(t.object())));
}
}  // namespace detail
template <class T>
bool any_is_object(const Any& a)
{
    const Object* o = a.object();
    return o != nullptr && is_instance(o, &T::descriptor);
}

// -- reading a narrowed box ----------------------------------------------------------------

// An Any narrowed by isinstance() (a local, or a field read again) holding another type where it
// is read (a call since the test changed the field): a TypeError (SPEC.md 4.3 row 10),
// "[where: ]expected T, got U" (where: "field 'n' of 'C'" for a field, null otherwise).
namespace detail {
// The TypeError raised (pending); the unbox then gives the type's zero.
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline void raise_unbox(const Any& a, const char* expected, const char* where)
{
    if (a.type() == &bool_type && std::strcmp(expected, "int") == 0)
        return raise_kind(FaultKind::TypeError, "a bool narrowed to int by isinstance(): test isinstance(x, bool) first (the value would lose its bool type)");
    raise_narrowed_type(NarrowForm::narrowed, where, expected, nullptr, 0, a.is_none() ? "NoneType" : type_short_name(a.type()));
}
}  // namespace detail

SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int unbox_int(const Any& a, const char* where = nullptr)
{
    if (a.type() != &int_type) [[unlikely]]
        return detail::raise_unbox(a, "int", where), Int{};
    return a.int_value();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double unbox_float(const Any& a, const char* where = nullptr)
{
    if (a.type() != &float_type) [[unlikely]]
        return detail::raise_unbox(a, "float", where), 0.0;
    return a.float_value();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bool unbox_bool(const Any& a, const char* where = nullptr)
{
    if (a.type() != &bool_type) [[unlikely]]
        return detail::raise_unbox(a, "bool", where), false;
    return a.bool_value();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE str unbox_str(const Any& a, const char* where = nullptr)
{
    if (a.type() != &StrObject::descriptor) [[unlikely]]
        return detail::raise_unbox(a, "str", where), str{};
    return str::of_object(static_cast<StrObject*>(a.object()));
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE list<Any> unbox_list(const Any& a, const char* where = nullptr)
{
    if (a.type() != &ListObject<Any>::descriptor) [[unlikely]] {
        if (a.type() == &FieldList::descriptor)
            return dyn::shared_list(a);
        return detail::raise_unbox(a, "list", where), list<Any>{};
    }
    return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
}
// A dict of dynamic code (of any keys) where a dict[str, Any] is read, when its keys are all strs: it is
// that dict from then on (dynamic.cpp sets the hook when such a dict can be); false for another value
extern std::atomic<bool (*)(const Any& a, dict<str, Any>& out)> dyn_dict_hook;
// What snakehead.log looks into of dynamic code's: a dict of any keys, each pair given to [pair] ('d'; a key
// that is no str is a TypeError), a set ('s'), or
// another value (0). Set with the hook above.
using DynPair = void (*)(void* data, const Any& key, const Any& value);
extern std::atomic<char (*)(const Any& a, DynPair pair, void* data)> dyn_pairs_hook;
// The attributes an object of dynamic code's class was given after its __init__ (n.x = 1, setattr()), a
// dict[str, Any], or None: what reflection (vars(), hasattr() and getattr() of typed code) adds to the
// class's fields; or, with a name, the class attribute (class C: x = 1) of that
// name, [found] saying whether there is one. Set where a class is made known to dynamic code.
extern std::atomic<Any (*)(const Object* o, const str* name, bool* found)> dyn_extras_hook;
SNAKEHEAD_RAISES SNAKEHEAD_INLINE dict<str, Any> unbox_dict(const Any& a, const char* where = nullptr)
{
    if (a.type() != &DictObject<str, Any>::descriptor) [[unlikely]]
        if (const auto hook = dyn_dict_hook.load(std::memory_order_relaxed); hook != nullptr)
            if (dict<str, Any> copy; hook(a, copy))
                return copy;
    if (a.type() != &DictObject<str, Any>::descriptor) [[unlikely]]
        return detail::raise_unbox(a, "dict", where), dict<str, Any>{};
    return dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(a.object()));
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytes unbox_bytes(const Any& a, const char* where = nullptr)
{
    if (!any_is_bytes(a)) [[unlikely]]
        return detail::raise_unbox(a, "bytes", where), bytes{};
    return bytes::of_object(static_cast<BytesObject*>(a.object()));
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytearray unbox_bytearray(const Any& a, const char* where = nullptr)
{
    if (!any_is_bytearray(a)) [[unlikely]]
        return detail::raise_unbox(a, "bytearray", where), bytearray{};
    return bytearray::of_object(static_cast<ByteArrayObject*>(a.object()));
}
// An Any that is known to be a bytes or a bytearray, for its items
class Octets {
public:
    SNAKEHEAD_INLINE explicit Octets(const Any& a) : any_(a) {}
    template <class I>
    SNAKEHEAD_INLINE bool item(I index, Int& out) const   // (as list's)
    {
        if (any_is_bytes(any_)) [[likely]]
            return bytes::of_object(static_cast<BytesObject*>(any_.object_unchecked())).item(index, out);
        return bytearray::of_object(static_cast<ByteArrayObject*>(any_.object_unchecked())).item(index, out);
    }

private:
    const Any& any_;
};
SNAKEHEAD_RAISES SNAKEHEAD_INLINE tuple_of<Any> unbox_tuple(const Any& a, const char* where = nullptr)
{
    if (!any_is_tuple(a)) [[unlikely]]
        return detail::raise_unbox(a, "tuple", where), tuple_of<Any>{};
    return detail::tuple_in(a);
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE auto unbox_object(const Any& a, const char* where = nullptr)
    -> std::conditional_t<BoxedValue<T>, T, T*>
{
    if constexpr (BoxedValue<T>) {
        if (!any_is_object<T>(a)) [[unlikely]]
            return detail::raise_unbox(a, type_short_name(&T::descriptor), where), T{};
        return *boxed_value<T>(a.object());
    } else {
        if (!any_is_object<T>(a)) [[unlikely]]
            return detail::raise_unbox(a, type_short_name(&T::descriptor), where), nullptr;
        return static_cast<T*>(a.object());
    }
}

// dict.hpp's key_args: a KeyError's (key,), boxed; its repr text where Any cannot box the key, or
// where the exception may not keep it: an object in its function's frame (the escape analysis lets
// a key looked up live there), which the exception outlives.
namespace detail {
template <class T>
bool outlives_frame(const T&) { return true; }
template <class T>
    requires std::is_base_of_v<Object, T>
bool outlives_frame(T* const& o)
{
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    if (o != nullptr && snakehead::gc::shared_at(o))
        return true;   // (it has no identity number yet)
#endif
    std::uint64_t n = 0;   // (an object outside the heap has its address, even: gc::identity)
    return o == nullptr || (snakehead::gc::identity(o, &n) == snakehead::gc::Status::ok && n % 2 != 0);
}
template <class A, class B>
bool outlives_frame(const std::pair<A, B>& p) { return outlives_frame(p.first) && outlives_frame(p.second); }
template <class... Ts>
bool outlives_frame(const std::tuple<Ts...>& t)
{
    return std::apply([](const auto&... xs) { return (outlives_frame(xs) && ...); }, t);
}
}  // namespace detail
// A union's key: the member it holds.
template <class... Ts>
Object* key_args(const std::variant<Ts...>& key)
{
    return std::visit([](const auto& x) -> Object* {
        if constexpr (std::is_same_v<std::decay_t<decltype(x)>, std::monostate>)
            return key_args(Any());
        else
            return key_args(x);
    }, key);
}
template <class K>
Object* key_args(const K& key)
{
    tuple_of<Any> args;
    bool boxed = false;
    if constexpr (requires { box(key); }) {
        if (detail::outlives_frame(key)) {
            args.append(box(key));
            boxed = true;
        }
    }
    if (!boxed)
        args.append(box(str(std::string_view(repr_text(key)))));
    return args.object();
}

namespace detail {
// UnicodeEncodeError(encoding, object, start, end, reason) made by the script: its own attributes
// from the five arguments, when they are of CPython's types (a str, a str, two ints and a str; a
// bytes, UnicodeDecodeError's object, cannot be boxed). Otherwise they stay unset, and reading one
// raises TypeError (bytes.hpp), where CPython's constructor would have.
inline void unicode_error_of_args(UnicodeError* e, const tuple_of<Any>& args)
{
    const bool decode = is_instance(e, &UnicodeDecodeError::descriptor);
    const Any &encoding = args.unchecked(0), &object = args.unchecked(1), &start = args.unchecked(2),
              &end = args.unchecked(3), &reason = args.unchecked(4);
    if (decode || !any_is_str(encoding) || !any_is_str(object) || start.kind() != Kind::Int || end.kind() != Kind::Int
        || !any_is_str(reason))
        return;
    e->encoding_ = stored(e, static_cast<Object*>(unbox_str(encoding).object()));
    e->object_ = stored(e, static_cast<Object*>(unbox_str(object).object()));
    e->reason_ = stored(e, static_cast<Object*>(unbox_str(reason).object()));
    e->start_ = unbox_int(start).clamped();
    e->end_ = unbox_int(end).clamped();
    e->filled_ = true;
}
}  // namespace detail

// The text of an exception's args of any kind (a float, an int of any size, a list, an exception, an
// object by its own __str__) is 20 KB of code, and most programs raise with a str or nothing. So on a
// microcontroller exception_str and the report know those two by themselves, and what gives an
// exception other args calls link_argument_texts(), which brings in the rest: the linker finds which
// program needs it. link_key_text: a KeyError's str, shown as its repr.
#if defined(SNAKEHEAD_MCU)
void link_argument_texts();
void link_key_text();
namespace detail {
template <class E, class... A>
SNAKEHEAD_INLINE void link_texts_of()
{
    if constexpr (sizeof...(A) == 1 && (std::is_same_v<A, str> && ...)) {
        if constexpr (std::is_base_of_v<KeyError, E>)
            link_key_text();
    } else if constexpr (sizeof...(A) > 0) {
        link_argument_texts();
    }
}
}  // namespace detail
#else
inline void link_argument_texts() {}
namespace detail {
template <class E, class... A>
SNAKEHEAD_INLINE void link_texts_of() {}
}  // namespace detail
#endif

// OSError(errno, strerror[, filename[, winerror[, filename2]]]), CPython's OSError.__new__:
// os_error_for makes the object that OSError itself gives for these arguments, of the subclass its
// errno has (FileNotFoundError for ENOENT...); os_error_of_args sets the args and the attributes of
// an OSError of any class (two to five arguments; the file names are left out of args).
BaseException* os_error_for(const tuple_of<Any>& args);
void os_error_of_args(BaseException* e, const tuple_of<Any>& args);

// The one argument of an exception where it is a str or a small int: kept as it is (BaseException::lone_). False for another
namespace detail {
template <class... A>
inline constexpr bool lone_arguments = sizeof...(A) == 1 && ((std::is_same_v<A, Any> || std::is_same_v<A, str> || std::is_same_v<A, Int>) && ...);
inline bool set_lone_argument(BaseException* e, const str& a) { return e->set_lone(static_cast<Object*>(a.object())), true; }
inline bool set_lone_argument(BaseException* e, const Int& a) { return a.is_small() && (e->set_lone(a.value()), true); }
inline bool set_lone_argument(BaseException* e, const Any& a)
{
    if (any_is_str(a))
        return set_lone_argument(e, unbox_str(a));
    return a.kind() == Kind::Int && set_lone_argument(e, unbox_int(a));
}
}  // namespace detail

// E(a, b, ...) of a built-in exception class E (the compiler's `raise ValueError("bad")` and
// `KeyError(k)`): args are the arguments, boxed by the compiler; E() has args ().
template <class E, class... A>
E* exception_with(const A&... a)
{
    detail::link_texts_of<E, A...>();
    if constexpr (std::is_same_v<E, OSError> && sizeof...(A) >= 2 && sizeof...(A) <= 5) {
        tuple_of<Any> args;
        (args.append(box(a)), ...);
        return static_cast<OSError*>(os_error_for(args));
    }
    E* e = make<E>();
    if constexpr (detail::lone_arguments<A...>) {
        if ((detail::set_lone_argument(e, a) && ...))
            return e;
    }
    if constexpr (sizeof...(A) > 0) {
        tuple_of<Any> args;
        (args.append(box(a)), ...);
        if constexpr (std::is_base_of_v<OSError, E> && sizeof...(A) >= 2 && sizeof...(A) <= 5) {
            os_error_of_args(e, args);
            return e;
        }
        e->set_args(args.object());
        if constexpr (std::is_base_of_v<UnicodeError, E> && sizeof...(A) == 5)
            detail::unicode_error_of_args(e, args);
    }
    return e;
}

// An exception of the built-in class [d], with no args; null: [d] is none
BaseException* make_built_in_exception(const Descriptor* d);

// sys.exit(status): SystemExit(status), and SystemExit() with no args for None, as CPython's
// sys.exit makes it (PyErr_SetObject).
inline SystemExit* system_exit(const Any& status)
{
    return status.is_none() ? exception_with<SystemExit>() : exception_with<SystemExit>(status);
}

// BaseException.__init__(self, *args) (super().__init__(a, b) in a script's exception class):
// args become the arguments, boxed by the compiler; none, ().
template <class E, class... A>
void set_exception_args(E* e, const A&... a)
{
    detail::link_texts_of<E, A...>();
    if constexpr (detail::lone_arguments<A...>) {
        if ((detail::set_lone_argument(e, a) && ...))
            return;
    }
    if constexpr (sizeof...(A) > 0) {
        tuple_of<Any> args;
        (args.append(box(a)), ...);
        if constexpr (sizeof...(A) >= 2 && sizeof...(A) <= 5)
            if (is_instance(e, &OSError::descriptor)) {
                os_error_of_args(e, args);
                return;
            }
        e->set_args(args.object());
    } else {
        e->set_args(nullptr);
    }
}

// A script's exception class made with positional arguments a (boxed by the compiler):
// BaseException.__new__ keeps them as args before the class's __init__ runs (SPEC.md 4.2), which
// may set them again through super().__init__(...).
template <class E, class... A>
unbuilt<E> exception_new(unbuilt<E> e, const A&... a)
{
    set_exception_args(e.object, a...);
    return e;
}

// e.args: the tuple of the arguments (an empty one made at the first read of ()).
inline tuple_of<Any> exception_args(BaseException* e)
{
    if (e->args() == nullptr) {
        tuple_of<Any> args;
        e->set_args(args.object());
    }
    return tuple_of<Any>(list<Any>::of_object(static_cast<ListObject<Any>*>(e->args())));
}

// (generators.hpp) A generator's return value as the args of its StopIteration: (r,), or null for
// None and for a value an Any cannot hold (its StopIteration then has no value).
namespace detail {
template <class R>
Object* return_args(const R& r)
{
    if constexpr (requires { box(r); }) {
        if (is_none_value(r))
            return nullptr;
        link_texts_of<StopIteration, R>();
        tuple_of<Any> args;
        args.append(box(r));
        return args.object();
    } else {
        return nullptr;
    }
}
}  // namespace detail

// The value of a StopIteration, or the code of a SystemExit, that was set after it was made (os_error_)
inline bool has_set_value(const BaseException* e) { return e->os_error_ != nullptr && !is_instance(e, &OSError::descriptor); }
// Sets it, or an OSError's own attribute `which` (os_error_attribute)
void set_own_value(BaseException* e, int which, const Any& v);
// The attributes that an exception's built-in class holds, set by the program: args (`which` -1, a tuple of Anys in v), or
// one of those; __cause__ (which sets __suppress_context__ too), __context__ and __suppress_context__
void exception_set_value(BaseException* e, const Int& which, const Any& v);
void exception_set_cause(BaseException* e, BaseException* c);
void exception_set_context(BaseException* e, BaseException* c);
void exception_set_suppress_context(BaseException* e, bool v);

// What the runtime holds of an exception group (stdlib/snakehead_groups.py): its message, then its exceptions, for the
// report; a part of a group gets the traceback, the context, the cause and a copy of the notes; and whether two have the same
// ones. `handle_now`: e is the exception being handled, until the end of the except clause that is running.
void group_begin(BaseException* e, const str& message);
void group_add(BaseException* e, BaseException* item);
Int group_size(const BaseException* e);   // -1 for an exception that is no group
BaseException* group_item(const BaseException* e, const Int& i);
void copy_metadata(const BaseException* from, BaseException* to);
bool same_metadata(const BaseException* a, const BaseException* b);
void handle_now(BaseException* e);

// StopIteration.value: its first argument, or None (CPython's StopIteration.__init__), boxed as
// typeshed types it (Any).
inline Any exception_value(const BaseException* e)
{
    if (has_set_value(e)) [[unlikely]]
        return detail::ListSlot<Any>::get(static_cast<const ListObject<Any>*>(e->os_error_)->items[0]);
    const auto* args = static_cast<const ListObject<Any>*>(e->args());
    if (args == nullptr || args->items.empty())
        return Any();
    return detail::ListSlot<Any>::get(args->items[0]);
}

// SystemExit.code, as typeshed types it (sys._ExitCode, int | str | None): None for no argument,
// the argument for one (CPython's SystemExit.__init__). A code that is none of them (a bool, a
// float, the tuple of several arguments) raises TypeError: the union cannot hold it.
SNAKEHEAD_RAISES std::variant<Int, str, std::monostate> exception_code(const BaseException* e);

// An OSError's own attributes, as typeshed types them: errno (int | None), strerror (str | None),
// filename and filename2 (Any); None for one not made from an errno and a text. winerror is an int
// on Windows, and an AttributeError elsewhere.
Any os_error_attribute(const BaseException* e, int which);   // 0 to 4, in os_error_'s order
unsigned os_error_there(const BaseException* e);   // the bits of those that it has
SNAKEHEAD_RAISES std::variant<Int, std::monostate> os_error_errno(const BaseException* e);
SNAKEHEAD_RAISES std::variant<str, std::monostate> os_error_strerror(const BaseException* e);
inline Any os_error_filename(const BaseException* e) { return os_error_attribute(e, 2); }
inline Any os_error_filename2(const BaseException* e) { return os_error_attribute(e, 3); }
SNAKEHEAD_RAISES Int os_error_winerror(const BaseException* e);

// An uncaught SystemExit ends a stand-alone program as CPython's does (_Py_HandleSystemExit): no
// report, status 0 for a code of None, the int itself for an int (a bool's 0 or 1), and for any
// other code str(code) on stderr and status 1.
int system_exit_status(const BaseException* e);

// e.__cause__, e.__context__, e.__suppress_context__
inline BaseException* exception_cause(const BaseException* e) { return e->cause; }
inline BaseException* exception_context(const BaseException* e) { return e->context; }
inline bool exception_suppress_context(const BaseException* e) { return e->suppress_context; }

// str(e) and repr(e) of an exception, by CPython's rules from its args (BaseException's and
// KeyError's __str__, BaseException's __repr__), and the same of an exception or None. A value
// in args is shown as CPython shows it for None, bool, int, float, str, list, dict and an
// exception (by its class's own __str__ or __repr__ where it has one, whose raise is left
// pending: Effects.exception_texts names those methods); so is an object of another class, where
// the compiler registered them (Effects.held_classes), and else as object.__repr__ does, with its
// address (a generic class's, a dataclass's whose fields have no text or lead back to it).
str exception_str(const BaseException* e);
str exception_repr(const BaseException* e);
// The same as an argument of print()'s (str.hpp, StrOf): by its args, or by its class's own __str__
struct ExceptionText {
    using LateText = void;
    const BaseException* of;
    SNAKEHEAD_INLINE str text() const { return exception_str(of); }
};
inline ExceptionText text_of_exception(const BaseException* e) { return {e}; }
// traceback.format_exception(e) joined: the report CPython writes for e uncaught (SPEC.md 4.8; report.cpp)
str format_exception(const BaseException* e);
// A class's own __str__, for the runtime (report.cpp, E3): the compiler registers, for
// each exception class that defines __str__, a function calling it, beside its descriptor.
using ExceptionStrFn = str (*)(BaseException*);
bool register_exception_str(const Descriptor* cls, ExceptionStrFn call);
// repr() of a value only dynamic code makes, held in an exception's args: false where the engine
// (dynamic.cpp, the VM) does not know it either
using DynamicReprFn = bool (*)(std::string& out, const Any& a);
void set_dynamic_repr(DynamicReprFn f);
std::string any_repr_alone(const Any& a);   // any_repr_text() without it
std::string any_object_str(const Any& a);   // str() of an object of a class the compiler registered, else its repr()
bool register_exception_repr(const Descriptor* cls, ExceptionStrFn call);
// The same of another class whose objects an exception's args may hold
using ObjectTextFn = str (*)(Object*);
bool register_object_str(const Descriptor* cls, ObjectTextFn call);
bool register_object_repr(const Descriptor* cls, ObjectTextFn call);
// str(e) and repr(e) by the object's class: its own __str__ (__repr__) where it has one, called as
// any function of the program is (its raise goes on); by its args otherwise. For a use whose
// static class has none, a class below it, maybe in a module that imports the use's, having one.
SNAKEHEAD_RAISES str exception_own_str(BaseException* e);
SNAKEHEAD_RAISES str exception_own_repr(BaseException* e);
struct ExceptionOwnText {
    using LateText = void;
    BaseException* of;
    SNAKEHEAD_INLINE str text() const { return exception_own_str(of); }
};
inline ExceptionOwnText own_text_of_exception(BaseException* e) { return {e}; }
SNAKEHEAD_RAISES inline str exception_own_str_or_none(BaseException* e) { return e != nullptr ? exception_own_str(e) : str("None"); }
SNAKEHEAD_RAISES inline str exception_own_repr_or_none(BaseException* e) { return e != nullptr ? exception_own_repr(e) : str("None"); }
// str(e) as the report of an uncaught exception and the traceback module write it: the class's
// own __str__ where it has one (registered), "<exception str() failed>" when that raises;
// exception_str otherwise (traceback._safe_string).
str exception_report_str(const BaseException* e);
// type(e) as the report names it: its qualified name, its module before it outside __main__ and
// builtins (TracebackException.exc_type_str)
str exception_type_name(const BaseException* e);

// tb.tb_next and tb.tb_lineno (SPEC.md 4.2); e.__traceback__ is exception_traceback_read
// (errors.hpp).
Traceback* traceback_next(Traceback* tb);
Int traceback_lineno(Traceback* tb);
// The traceback module's view of an entry (stdlib/traceback.py): its function's name, its file
// (as tracebacks name it) and its source line, stripped ("" where the source map has none).
str traceback_name(Traceback* tb);
str traceback_filename(Traceback* tb);
str traceback_source(Traceback* tb);
// A source line for tracebacks to show, from an engine that has no source map (the VM's image)
void add_source_line(std::string_view file, long line, std::string_view text);
// Or a function that finds one where the engine keeps them (the VM: in its images, read in
// place): true and the line's text in *text, or false
using SourceLookup = bool (*)(std::string_view file, long line, std::string_view* text);
void add_source_lookup(SourceLookup find);
inline str exception_str_or_none(const BaseException* e) { return e != nullptr ? exception_str(e) : str("None"); }
inline str exception_repr_or_none(const BaseException* e) { return e != nullptr ? exception_repr(e) : str("None"); }

// e.__notes__: the list add_note() made; CPython's AttributeError where it made none.
SNAKEHEAD_RAISES list<str> exception_notes(BaseException* e);
// e.add_note(note)
inline void exception_add_note(BaseException* e, const str& note)
{
    const std::string_view text = note.view();
    add_note(e, text.data(), text.size());
}

// e.with_traceback(tb): sets __traceback__ and gives e back.
template <class E>
E* with_traceback(E* e, Traceback* tb)
{
    e->set_trace(tb);
    return e;
}

// raise e from cause (an exception, or None: null): sets __cause__ and __suppress_context__,
// and gives e back.
template <class E>
E* with_cause(E* e, BaseException* cause)
{
    store(e->cause, stored(e, cause));
    e->suppress_context = true;
    return e;
}

// A bare raise: the exception being handled, raised again (true: it has this frame's traceback
// entry already, as CPython adds none), or RuntimeError("No active exception to reraise") where
// none is (false: an exception raised here, whose entry the frame adds).
// Inline, so that raise() is called from the generated code: its return address is the place an
// uncaught one is reported at (until E3 reports from the traceback).
// -- snakehead.narrow(T, x) (SPEC.md 3.4) ----------------------------------------------------
// x as a T, or TypeError("expected T, got U") with the classes' __name__s, as the support package
// raises it under CPython. Each returns a placeholder after it raised.

namespace detail {
SNAKEHEAD_RAISES SNAKEHEAD_COLD void narrow_failed(const char* expected, const char* got);
// x an Any: the boxed value's type is U; a bool where an int is asked for is told apart, since
// CPython gives the bool back there and an int cannot hold one
SNAKEHEAD_RAISES SNAKEHEAD_COLD void narrow_any_failed(const char* expected, const Any& a);

// a union member's type's __name__, as narrow names it
template <class T>
const char* narrow_name()
{
    if constexpr (std::is_same_v<T, Int>)
        return "int";
    else if constexpr (std::is_same_v<T, double>)
        return "float";
    else if constexpr (std::is_same_v<T, bool>)
        return "bool";
    else if constexpr (std::is_same_v<T, str>)
        return "str";
    else if constexpr (std::is_same_v<T, std::monostate>)
        return "NoneType";
    else
        return type_short_name(&std::remove_pointer_t<T>::descriptor);
}
template <class T>
const char* narrow_name_of(const T& v)
{
    if constexpr (std::is_pointer_v<T>)
        return type_name(v);
    else
        return narrow_name<T>();
}
}  // namespace detail

SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int narrow_any_int(const Any& a)
{
    if (a.type() == &int_type) [[likely]]
        return a.int_value();
    detail::narrow_any_failed("int", a);
    return 0;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double narrow_any_float(const Any& a)
{
    if (a.type() == &float_type) [[likely]]
        return a.float_value();
    detail::narrow_any_failed("float", a);
    return 0.0;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bool narrow_any_bool(const Any& a)
{
    if (a.type() == &bool_type) [[likely]]
        return a.bool_value();
    detail::narrow_any_failed("bool", a);
    return false;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE str narrow_any_str(const Any& a)
{
    if (a.type() == &StrObject::descriptor) [[likely]]
        return str::of_object(static_cast<StrObject*>(a.object()));
    detail::narrow_any_failed("str", a);
    return str();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE list<Any> narrow_any_list(const Any& a)
{
    if (a.type() == &ListObject<Any>::descriptor) [[likely]]
        return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
    if (a.type() == &FieldList::descriptor)
        return dyn::shared_list(a);
    detail::narrow_any_failed("list", a);
    return list<Any>();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE dict<str, Any> narrow_any_dict(const Any& a)
{
    if (a.type() == &DictObject<str, Any>::descriptor) [[likely]]
        return dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(a.object()));
    // (dynamic code's, whose keys are all strs: as unbox_dict)
    if (const auto hook = dyn_dict_hook.load(std::memory_order_relaxed); hook != nullptr)
        if (dict<str, Any> held; hook(a, held))
            return held;
    detail::narrow_any_failed("dict", a);
    return dict<str, Any>();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytes narrow_any_bytes(const Any& a)
{
    if (any_is_bytes(a)) [[likely]]
        return bytes::of_object(static_cast<BytesObject*>(a.object()));
    detail::narrow_any_failed("bytes", a);
    return bytes();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytearray narrow_any_bytearray(const Any& a)
{
    if (any_is_bytearray(a)) [[likely]]
        return bytearray::of_object(static_cast<ByteArrayObject*>(a.object()));
    detail::narrow_any_failed("bytearray", a);
    return bytearray();
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE tuple_of<Any> narrow_any_tuple(const Any& a)
{
    if (any_is_tuple(a)) [[likely]]
        return detail::tuple_in(a);
    detail::narrow_any_failed("tuple", a);
    return tuple_of<Any>();
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE auto narrow_any_object(const Any& a) -> std::conditional_t<BoxedValue<T>, T, T*>
{
    if constexpr (BoxedValue<T>) {
        if (any_is_object<T>(a)) [[likely]]
            return *boxed_value<T>(a.object());
        detail::narrow_any_failed(type_short_name(&T::descriptor), a);
        return T{};
    } else {
        if (any_is_object<T>(a)) [[likely]]
            return static_cast<T*>(a.object());
        detail::narrow_any_failed(type_short_name(&T::descriptor), a);
        return nullptr;
    }
}

// x an object (or None) of class U, T a class deriving from U (or U itself)
template <class T, class U>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T* narrow_object(U* o)
{
    if (is<T>(o)) [[likely]]
        return static_cast<T*>(o);
    detail::narrow_failed(type_short_name(&T::descriptor), type_name(o));
    return nullptr;
}

// x a union, T its member K
template <std::size_t K, class... Ts>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::variant_alternative_t<K, std::variant<Ts...>> narrow_member(const std::variant<Ts...>& v)
{
    using T = std::variant_alternative_t<K, std::variant<Ts...>>;
    if (v.index() == K) [[likely]]
        return std::get<K>(v);
    detail::narrow_failed(detail::narrow_name<T>(), std::visit([](const auto& m) { return detail::narrow_name_of(m); }, v));
    return T{};
}

// x a union, T a class related to its member K's (a subclass of it, or a base)
template <std::size_t K, class T, class... Ts>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T* narrow_member_object(const std::variant<Ts...>& v)
{
    if (v.index() == K && is<T>(std::get<K>(v))) [[likely]]
        return static_cast<T*>(std::get<K>(v));
    detail::narrow_failed(type_short_name(&T::descriptor), std::visit([](const auto& m) { return detail::narrow_name_of(m); }, v));
    return nullptr;
}

namespace detail {
// The parameter type of a class's eq_ (its own __eq__'s, or the one @dataclass generates).
template <class C, class R, class P>
P eq_param(R (C::*)(P));
template <class C, class R, class P>
P eq_param(R (C::*)(P) const);
}  // namespace detail

// object.__ne__, a class's default ne_: not its __eq__, given other as eq_ takes it
// (boxed for an Any; an object of eq_'s class out of a box). Where eq_ cannot take it (an Any
// holding something else), or the class has no eq_: CPython's NotImplemented, then identity.
template <class T, class O>
bool default_ne(T* self, const O& other)
{
    if constexpr (requires { self->eq_(other); }) {
        return !self->eq_(other);
    } else if constexpr (requires { self->eq_(box(other)); }) {
        return !self->eq_(box(other));
    } else if constexpr (std::is_same_v<O, Any> && requires { detail::eq_param(&T::eq_); }) {
        using E = std::remove_cvref_t<std::remove_pointer_t<decltype(detail::eq_param(&T::eq_))>>;
        if (!any_is_object<E>(other))
            return !any_is(box(self), other);
        return !self->eq_(static_cast<E*>(other.object()));
    } else if constexpr (std::is_same_v<O, Any>) {
        return !any_is(box(self), other);
    } else {
        return static_cast<const Object*>(self) != static_cast<const Object*>(other);
    }
}

BaseException* no_active_exception();   // RuntimeError("No active exception to reraise")
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bool reraise()
{
    BaseException* e = handling();
    raise(e != nullptr ? e : no_active_exception());
    return e != nullptr;
}

// The __exit__ of dynamic code on the class of the exception leaving the block, the exception and
// its traceback, each None where it is null (errors.hpp's run_exit).
template <class Manager>
decltype(auto) detail::run_exit_boxed(Manager* manager, const Descriptor* type, BaseException* e, Traceback* tb)
{
    return manager->exit_(box(type), box(static_cast<const Object*>(e)), box(static_cast<const Object*>(tb)));
}

}  // namespace snakehead
