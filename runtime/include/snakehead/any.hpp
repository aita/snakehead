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
// value would print as 1) and a field changed since its test are TypeError faults.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <variant>
#endif

#include "core.hpp"
#include "dict.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

class Any {
public:
    Any() = default;   // None

    inline bool is_none() const { return type_ == nullptr; }
    inline const Descriptor* type() const { return type_; }
    // What kind of value it holds: its tag's (Kind::None for None).
    inline Kind kind() const { return type_ != nullptr ? type_->kind : Kind::None; }
    // The heap object it holds (a str, a container, an object), or null.
    inline Object* object() const { return holds_object() ? p_ : nullptr; }

    inline void trace_fields(Tracer& t) const
    {
        if (holds_object())
            t.mark(p_);
    }

    static inline Any of_int(std::int64_t v)
    {
        Any a;
        a.type_ = &int_type;
        a.i_ = v;
        return a;
    }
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

    inline std::int64_t int_value() const { return i_; }
    inline double float_value() const { return f_; }
    inline bool bool_value() const { return b_; }

private:
    inline bool holds_object() const
    {
        const Kind k = kind();
        return k != Kind::None && k != Kind::Int && k != Kind::Bool && k != Kind::Float;
    }

    const Descriptor* type_ = nullptr;
    union {
        std::int64_t i_ = 0;
        double f_;
        bool b_;
        Object* p_;
    };
};

// -- boxing -----------------------------------------------------------------------------

inline Any box(Int v) { return Any::of_int(v.value()); }
inline Any box(double v) { return Any::of_float(v); }
inline Any box(bool v) { return Any::of_bool(v); }
inline Any box(std::monostate) { return Any(); }   // a union's None
inline Any box(NoneType) { return Any(); }
inline Any box(const Any& a) { return a; }
inline Any box(const str& s) { return Any::of_object(&StrObject::descriptor, s.object()); }
inline Any box(const list<Any>& xs) { return Any::of_object(&ListObject<Any>::descriptor, xs.object()); }
inline Any box(const dict<str, Any>& d) { return Any::of_object(&DictObject<str, Any>::descriptor, d.object()); }
// An object of a class (None for a null pointer): its own type, a subclass's where it is one.
inline Any box(const Object* o)
{
    return o == nullptr ? Any() : Any::of_object(descriptor_of(o), const_cast<Object*>(o));
}

// x is obj: the box holds that very object (or both are None).
inline bool any_is(const Any& a, const Any& b) { return a.type() == b.type() && a.object() == b.object() && (a.is_none() || a.object() != nullptr); }

// -- isinstance --------------------------------------------------------------------------

// The built-in types by the tag's kind: a box holds a list[Any] or a dict[str, Any] only, but
// isinstance(v, list) is true of any list, as in CPython (unbox_list reads only a list[Any]).
inline bool any_is_int(const Any& a) { return a.kind() == Kind::Int || a.kind() == Kind::Bool; }
inline bool any_is_float(const Any& a) { return a.kind() == Kind::Float; }
inline bool any_is_bool(const Any& a) { return a.kind() == Kind::Bool; }
inline bool any_is_str(const Any& a) { return a.kind() == Kind::Str; }
inline bool any_is_list(const Any& a) { return a.kind() == Kind::List; }
inline bool any_is_dict(const Any& a) { return a.kind() == Kind::Dict; }
template <class T>
bool any_is_object(const Any& a)
{
    const Object* o = a.object();
    return o != nullptr && is_instance(o, &T::descriptor);
}

// -- reading a narrowed box ----------------------------------------------------------------

namespace detail {
// Inlined, as fault() takes its caller's return address for the line it reports.
[[noreturn]] SNAKEHEAD_INLINE void unbox_fault(const Any& a)
{
    if (a.type() == &bool_type)
        fault(FaultKind::TypeError, "a bool narrowed to int by isinstance(): test isinstance(x, bool) first (the value would lose its bool type)");
    fault(FaultKind::TypeError, "an Any narrowed by isinstance() holds another type where it is read");
}
}  // namespace detail

SNAKEHEAD_INLINE Int unbox_int(const Any& a)
{
    if (a.type() != &int_type) [[unlikely]]
        detail::unbox_fault(a);
    return a.int_value();
}
SNAKEHEAD_INLINE double unbox_float(const Any& a)
{
    if (a.type() != &float_type) [[unlikely]]
        detail::unbox_fault(a);
    return a.float_value();
}
SNAKEHEAD_INLINE bool unbox_bool(const Any& a)
{
    if (a.type() != &bool_type) [[unlikely]]
        detail::unbox_fault(a);
    return a.bool_value();
}
SNAKEHEAD_INLINE str unbox_str(const Any& a)
{
    if (a.type() != &StrObject::descriptor) [[unlikely]]
        detail::unbox_fault(a);
    return str::of_object(static_cast<StrObject*>(a.object()));
}
SNAKEHEAD_INLINE list<Any> unbox_list(const Any& a)
{
    if (a.type() != &ListObject<Any>::descriptor) [[unlikely]]
        detail::unbox_fault(a);
    return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
}
SNAKEHEAD_INLINE dict<str, Any> unbox_dict(const Any& a)
{
    if (a.type() != &DictObject<str, Any>::descriptor) [[unlikely]]
        detail::unbox_fault(a);
    return dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(a.object()));
}
template <class T>
SNAKEHEAD_INLINE T* unbox_object(const Any& a)
{
    if (!any_is_object<T>(a)) [[unlikely]]
        detail::unbox_fault(a);
    return static_cast<T*>(a.object());
}

// dict.hpp's key_args: a KeyError's (key,), boxed.
template <class K>
Object* key_args(const K& key)
{
    if constexpr (requires { box(key); }) {
        tuple_of<Any> args;
        args.append(box(key));
        return args.object();
    } else {
        return nullptr;
    }
}

// E(a, b, ...) of a built-in exception class E (the compiler's `raise ValueError("bad")` and
// `KeyError(k)`): args are the arguments, boxed by the compiler; E() has args ().
template <class E, class... A>
E* exception_with(const A&... a)
{
    E* e = make<E>();
    if constexpr (sizeof...(A) > 0) {
        tuple_of<Any> args;
        (args.append(box(a)), ...);
        e->args_ = shaded(static_cast<Object*>(args.object()));
    }
    return e;
}

}  // namespace snakehead
