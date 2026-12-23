// SPDX-License-Identifier: MIT
// Reflection, step 1 (SPEC.md 3.6, COMPILER.md "Reflection"): fields by name.
//
// Once a program reflects at all, every class has a constant member table (TypeTable), which
// its descriptor's `members` points to: its own members by name and kind (fields, InitVars,
// ClassVars, methods), each field with its type, its offset from the object's snakehead::Object
// part, its flags, its Annotated extras (tags) and its field(metadata=...). Lookup walks the
// bases. Names are offsets into the defining module's string pool (N6).
//
// The operations come in two layers:
//   - status functions (reflect.cpp), which read and write through the table and never raise:
//     they return a Status;
//   - the force-inlined wrappers below, which generated code calls: they raise on a bad status
//     there, so that the report names the Python line of the reflective call (P6, M10).
//
// What each name gives is SPEC.md 4.3's table, rows 14 to 23: a value answer (hasattr's False,
// getattr's default) only where CPython would give it (P2): an absent name of a `closed` class.
// Everything else the table cannot answer raises an ordinary exception (AttributeError,
// TypeError, OverflowError, dataclasses.FrozenInstanceError), with CPython's text where CPython
// has one; only the steps of 3.6 not built yet (a property or a method by name, a field kind not
// read or written by name yet: rows 17 and 18) are the fatal error "a value the subset cannot
// represent", and that only for the raw getattr/hasattr/setattr/vars (snakehead.reflect's
// get/set raise TypeError there, as they do under CPython: P3).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <array>
#include <cstdint>
#include <string>
#include <string_view>
#include <variant>
#endif

#include "any.hpp"
#include "core.hpp"
#include "dict.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// -- the table ------------------------------------------------------------------------------

enum class MemberKind : std::uint8_t { Field, ClassVar, Property, Method, InitVar };

struct MemberFlags {
    static constexpr std::uint16_t annotated = 1 << 0;    // a class-body annotation (a dataclass field)
    static constexpr std::uint16_t init = 1 << 1;
    static constexpr std::uint16_t repr = 1 << 2;
    static constexpr std::uint16_t compare = 1 << 3;
    static constexpr std::uint16_t hash = 1 << 4;         // field(hash=True)
    static constexpr std::uint16_t kw_only = 1 << 5;
    static constexpr std::uint16_t frozen = 1 << 6;       // a field of a frozen dataclass
    static constexpr std::uint16_t maybe_unset = 1 << 7;  // an instance may lack it (4.4)
    static constexpr std::uint16_t exported = 1 << 8;     // step 6
    static constexpr std::uint16_t stripped = 1 << 9;     // step 5
    static constexpr std::uint16_t hash_none = 1 << 10;   // field(hash=None), the default
    static constexpr std::uint16_t has_default = 1 << 11; // an InitVar with a class default
};

// A field's type, as far as step 1 reads it. `width` is a Fixed type's (i8 ... u64 are 0 ... 7,
// f32 8, f64 9) or an Enum's underlying size in bytes; `cls` the class's or the Enum's
// descriptor.
struct FieldType {
    static constexpr std::uint8_t any_elems = 1;   // list[Any] or dict[str, Any]: boxes
    static constexpr std::uint8_t literal = 2;     // a Literal: stored as its type
    static constexpr std::uint8_t opaque = 4;      // listed; its value is read from step 2 on
    Kind kind;
    std::uint8_t width;
    bool optional;   // T | None
    std::uint8_t flags;
    const Descriptor* cls;   // a Class's, Enum's or Value's type; a List's or Dict's container (container_descriptor)
    const void* access;   // a per-type accessor pair (step 2: unions, tuples, value structs)
};

// A constant: an Annotated extra or a metadata value (N5). `type` is its type's
// descriptor; an int, a bool or an Enum member's value is in `i`, a float in `f`, a str in the
// pool (`p`, `len`), a value struct at `p`.
struct Tag {
    const Descriptor* type;
    std::int64_t i;
    double f;
    const void* p;
    std::uint32_t len;
};

struct Meta {
    std::uint32_t key;   // the pool's offset of the key
    Tag value;
};

// A Property member's value (step 2): its getter, which calls the class's method on the object and
// boxes the result; `readable` false where the result's type is not read by name yet (the
// getter still runs it, for hasattr(), and gives None).
struct PropertyAccess {
    Any (*get)(const Object*);
    bool readable;
};

struct Member {
    std::uint32_t name;   // the pool's offset of its name (NUL-terminated)
    MemberKind kind;
    std::uint16_t flags;
    const FieldType* type;   // Field, ClassVar, InitVar
    std::uint32_t offset;    // Field: from the object's snakehead::Object part
    std::uint16_t first_tag, ntags;
    std::uint16_t first_meta, nmeta;
    const void* value;   // ClassVar: its constant; InitVar: its class default as a Tag, if a constant
    // A field that may be read before it is set (its class's fields_set_): the offset of
    // fields_set_ from the object's snakehead::Object part and the field's bit there, which a write
    // sets; -1 for every other member.
    std::uint32_t set_offset = 0;
    std::int16_t set_bit = -1;
    // A field of an object that records the order its fields were first set in (snakehead::FieldOrder):
    // its index there (below 65534, the record's limit); no_order for every
    // other member.
    static constexpr std::uint16_t no_order = 0xFFFF;
    std::uint16_t order = no_order;
    // A field some class gives a class default: how many words after its set
    // bit's word its default bit is (set where the object's own class gives one); 0 for every
    // other member. A read finds the field where either bit is set; vars() reads the set bit.
    std::uint16_t default_words = 0;
};

// A member of the class at `depth` in a descriptor's display (the class itself at its own
// depth): what the fields() and vars() orders list.
struct MemberRef {
    std::uint16_t depth, index;
};

struct TypeTable {
    static constexpr std::uint16_t vars_ordered = 1;   // vars() has CPython's order
    static constexpr std::uint16_t slots = 2;          // @dataclass(slots=True): no __dict__
    static constexpr std::uint16_t dataclass = 4;      // it or a class above it is a dataclass
    static constexpr std::uint16_t frozen = 8;         // a frozen dataclass itself: its __setattr__ refuses every name
    const char* pool;
    const Member* members;   // declaration order
    const std::uint16_t* by_name;   // indexes of members, sorted by name
    std::uint16_t nmembers;
    const Tag* tags;
    const Meta* meta;
    const MemberRef* fields;   // fields(): the annotated fields, base classes' first
    std::uint16_t nfields;
    const MemberRef* vars;     // vars(): every field, as __init__ first assigns them
    std::uint16_t nvars;
    std::uint16_t flags;
    // Where an object of the class holds the order its fields were first set in (its order root's
    // fields_order_, from the object's snakehead::Object part), or -1: vars() of an object not
    // complete lists its set fields in that order.
    std::int32_t order_offset = -1;
};

// dataclasses.FrozenInstanceError: what setattr() of a frozen dataclass raises (an AttributeError).
struct FrozenInstanceError : AttributeError {
    static const GcType gc_type;
    static const Descriptor descriptor;
};

namespace reflect {

// reflect.Kind: one member per snakehead::Kind, in its order (generated code names it as an Enum).
enum class Kind { NONE, BOOL, INT, FLOAT, STR, FIXED, ENUM, CLASS, VALUE, LIST, DICT, SET, TUPLE, TYPE, FUNCTION, ANY };
inline constexpr Descriptor Kind_type_{"Kind", nullptr, nullptr, "snakehead.reflect", type_id("snakehead.reflect", "Kind"), snakehead::Kind::Enum};

// What a reflective operation found.
enum class Status : std::uint8_t {
    ok,
    absent,          // AttributeError: a closed class has no such attribute (CPython's answer)
    cannot_add,      // AttributeError: setattr() of a name that is no field (row 20, as a slots=True class)
    absent_open,     // AttributeError: the class is not closed, CPython may have it (row 14)
    dunder,          // AttributeError: a dunder name by name (row 15)
    maybe_unset,     // TypeError: a field without set bits that may not be set yet (4.4)
    property,        // a property: the wrapper runs its getter (fatal where its type is not read by name yet, row 17)
    no_setter,       // AttributeError: setattr() of a read-only property (CPython's text)
    method,          // fatal until step 3: getattr of a method gives the bound method (row 17)
    read_only,       // AttributeError: setattr() of a ClassVar, a method or an InitVar default (row 20)
    frozen,          // dataclasses.FrozenInstanceError (row 20)
    unreadable,      // a field kind not read by name yet: fatal for getattr/vars, TypeError for reflect.get (row 18)
    unwritable,      // a field kind not written by name yet: fatal for setattr, TypeError for reflect.set (row 18)
    wrong_type,      // TypeError: a value of another type (row 21)
    not_wanted,      // TypeError: reflect.get() of a field that holds another type than asked
    overflow,        // OverflowError: a u64 no int holds, a float beyond f32's range (row 21)
    not_float32,     // TypeError: a float a f32 field would round (row 21)
    unannotated,     // reflect.get/set of a field without a class-body annotation
    not_field,       // reflect.get/set of a member that is not a field
    is_none,         // reflect.get of a field holding None (get_optional reads it)
    no_vars,         // vars() of a class whose __dict__ the table cannot give
    slots,           // vars() of a slots=True dataclass: TypeError
    not_dataclass,   // dataclasses.fields() of a class that is none: TypeError
    no_table,        // a class (or one above it) without a member table: a host class's
    open_class,      // TypeError: hasattr()/getattr() of a name a class that is not closed may have (row 14)
    dunder_name,     // TypeError: hasattr()/getattr() of a dunder name (row 15)
    not_container,   // TypeError: reflect.get_list()/get_dict() of a field not declared as the container asked for
    container_none,  // TypeError: reflect.get_list()/get_dict() of a field holding None
};

// A FieldInfo: what reflect.fields() lists (4.2).
struct FieldInfo final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    str name;
    Kind kind = Kind::NONE;
    bool optional = false;
    dict<str, Any> metadata;
    const Descriptor* cls = nullptr;   // the class of a Class, Value or Enum field (a type object), else None
    // not read by script code: where its tags are
    const TypeTable* table = nullptr;
    const Member* member = nullptr;
    inline void trace_fields(Tracer& t) const
    {
        trace(t, name);
        trace(t, metadata);
    }
};

// A dataclasses.Field: what dataclasses.fields() gives.
struct DcField final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    str name;
    bool init = true;
    bool repr = true;
    bool compare = true;
    std::variant<bool, std::monostate> hash = std::monostate{};
    bool kw_only = false;
    dict<str, Any> metadata;
    inline void trace_fields(Tracer& t) const
    {
        trace(t, name);
        trace(t, metadata);
    }
};

// -- the status functions (reflect.cpp) ----------------------------------------------------

// A requested type (reflect.get's T): its kind, a Fixed type's width, its descriptor.
struct Want {
    snakehead::Kind kind;
    std::uint8_t width;
    const Descriptor* type;
};

Status hasattr_status(const Object* o, const str& name, bool* out);
// The getter of a property, after a status said Status::property (null for another member)
const PropertyAccess* property_of(const Object* o, const str& name);
Status getattr_status(const Object* o, const str& name, Any* out);
Status setattr_status(Object* o, const str& name, const Any& v, bool convert);
// reflect.get: the field read as `want` (an int as a float converts), in a box (an Enum's
// value as an int); with `optional`, None is an answer.
Status get_status(const Object* o, const str& name, Want want, bool optional, Any* out);
Status vars_status(const Object* o, dict<str, Any>* out);
// reflect.get_list/get_dict (step 2): the list or dict object of an annotated field declared as
// exactly the container `type` (its FieldType's cls), or `T | None` of it. `want` names that type
// for the error ("list[int]").
Status container_status(const Object* o, const str& name, const Descriptor* type, const char* want, const Object** out);
Status dc_fields_status(const Descriptor* d, tuple_of<DcField*>* out);
Status fields_status(const Descriptor* d, list<FieldInfo*>* out);
// The tags of a field whose type is `t` (exactly: tag(f, int) is not a bool's).
const Tag* tag_find(const FieldInfo* f, const Descriptor* t, std::uint16_t* index);

namespace detail {
// What a bad status becomes.
enum class Outcome : std::uint8_t { raise, frozen, fatal };

// The exception of a bad status: its message staged (fault_stage), and what to raise. Not
// inlined; the wrappers below call it, then raise from the generated function, so that the
// report names the Python line of the call (P6). `raw`: the call is getattr, hasattr, setattr
// or vars(), whose steps not built yet are the fatal error (rows 17 and 18); snakehead.reflect's
// functions raise TypeError there, as under CPython.
Outcome stage(Status s, const Object* o, const str& name, bool raw, FaultKind* kind);
// The staged message (for the fatal error and FrozenInstanceError)
const std::string& staged();
// A new dataclasses.FrozenInstanceError with the staged message
BaseException* frozen_error();

[[noreturn]] SNAKEHEAD_INLINE void fail(Status s, const Object* o, const str& name, bool raw = true)
{
    FaultKind kind = FaultKind::TypeError;
    switch (stage(s, o, name, raw, &kind)) {
    case Outcome::fatal: fatal(Fatal::value, staged().c_str());
    case Outcome::frozen: fault_again(FaultKind::AttributeError, staged().data(), staged().size(), frozen_error());
    case Outcome::raise: break;
    }
    fault_staged(kind);
}

// A Fixed type's width code (as FieldType::width) of a C++ type, -1 for another.
template <class T>
constexpr int fixed_width()
{
    if constexpr (std::is_same_v<T, std::int8_t>) return 0;
    else if constexpr (std::is_same_v<T, std::int16_t>) return 1;
    else if constexpr (std::is_same_v<T, std::int32_t>) return 2;
    else if constexpr (std::is_same_v<T, std::int64_t>) return 3;
    else if constexpr (std::is_same_v<T, std::uint8_t>) return 4;
    else if constexpr (std::is_same_v<T, std::uint16_t>) return 5;
    else if constexpr (std::is_same_v<T, std::uint32_t>) return 6;
    else if constexpr (std::is_same_v<T, std::uint64_t>) return 7;
    else if constexpr (std::is_same_v<T, float>) return 8;
    else return -1;
}

template <class T>
constexpr Want want(const Descriptor* t)
{
    if constexpr (std::is_same_v<T, Int>) return {snakehead::Kind::Int, 0, t};
    else if constexpr (std::is_same_v<T, double>) return {snakehead::Kind::Float, 0, t};
    else if constexpr (std::is_same_v<T, bool>) return {snakehead::Kind::Bool, 0, t};
    else if constexpr (std::is_same_v<T, str>) return {snakehead::Kind::Str, 0, t};
    else if constexpr (std::is_enum_v<T>) return {snakehead::Kind::Enum, 0, t};
    else if constexpr (fixed_width<T>() >= 0) return {snakehead::Kind::Fixed, static_cast<std::uint8_t>(fixed_width<T>()), t};
    else return {snakehead::Kind::Class, 0, t};
}

// A box get_status filled, as a T.
template <class T>
SNAKEHEAD_INLINE T unbox_as(const Any& v)
{
    if constexpr (std::is_same_v<T, Int>) return Int(v.int_value());
    else if constexpr (std::is_same_v<T, double>) return v.float_value();
    else if constexpr (std::is_same_v<T, bool>) return v.bool_value();
    else if constexpr (std::is_same_v<T, str>) return str::of_object(static_cast<StrObject*>(v.object()));
    else if constexpr (std::is_enum_v<T>) return static_cast<T>(v.int_value().value());
    else if constexpr (std::is_floating_point_v<T>) return static_cast<T>(v.float_value());
    else if constexpr (std::is_integral_v<T>) return static_cast<T>(v.int_value());
    else return static_cast<T>(v.object());   // T* of a class: from its Object part
}

// A tag's value as a T.
template <class T>
T tag_as(const TypeTable* table, const Tag& g)
{
    (void)table;
    if constexpr (std::is_same_v<T, Int>) return Int(g.i);
    else if constexpr (std::is_same_v<T, double>) return g.f;
    else if constexpr (std::is_same_v<T, bool>) return g.i != 0;
    else if constexpr (std::is_same_v<T, str>) return str(std::string_view(static_cast<const char*>(g.p), g.len));
    else if constexpr (std::is_enum_v<T>) return static_cast<T>(g.i);
    else return *static_cast<const T*>(g.p);   // a value struct's constant
}
}  // namespace detail

// -- what generated code calls ---------------------------------------------------------------

namespace detail {
// hasattr() and getattr() raise AttributeError only where CPython does: a name a class that is
// not closed may have, or a dunder name, is a TypeError that says it cannot be answered
SNAKEHEAD_INLINE Status unanswered(Status s)
{
    return s == Status::absent_open ? Status::open_class : s == Status::dunder ? Status::dunder_name : s;
}
}  // namespace detail

namespace detail {
// A property's getter run here, in the generated function (inlined), so that what it raises is
// pending after the reflective call, which the generated code tests, as after any call. With
// `catch_attribute`, an AttributeError it raises is taken (true), as hasattr() and getattr() with
// a default take it under CPython.
SNAKEHEAD_INLINE bool run_getter(const PropertyAccess* p, const Object* o, Any* out, bool catch_attribute)
{
    if (!catch_attribute) {
        *out = p->get(o);
        return false;
    }
    bool caught = false;
    try_([&] { *out = p->get(o); }, except<AttributeError>([&](AttributeError*) { caught = true; }));
    return caught;
}
}  // namespace detail

// hasattr(o, name) with a computed name: True, False, or a TypeError, never AttributeError; a
// property's getter runs (False where it raises AttributeError, as CPython's)
SNAKEHEAD_INLINE bool hasattr(const Object* o, const str& name)
{
    bool out = false;
    const Status s = hasattr_status(o, name, &out);
    if (s == Status::property) {
        Any v;
        return !detail::run_getter(property_of(o, name), o, &v, true);
    }
    if (s != Status::ok) [[unlikely]]
        detail::fail(detail::unanswered(s), o, name);
    return out;
}

// getattr(o, name): AttributeError where CPython raises it (a closed class without the name, a
// field not set, an InitVar without a class default); a property's getter's value
SNAKEHEAD_INLINE Any getattr(const Object* o, const str& name)
{
    Any out;
    const Status s = getattr_status(o, name, &out);
    if (s == Status::property) {
        const PropertyAccess* p = property_of(o, name);
        if (!p->readable) [[unlikely]]
            detail::fail(s, o, name);
        detail::run_getter(p, o, &out, false);
        return out;
    }
    if (s != Status::ok) [[unlikely]]
        detail::fail(detail::unanswered(s), o, name);
    return out;
}

// getattr(o, name, default): the default only where a closed class has no such attribute (or
// an InitVar without a class default: CPython's AttributeError too), or a property's getter
// raised AttributeError
SNAKEHEAD_INLINE Any getattr_or(const Object* o, const str& name, const Any& otherwise)
{
    Any out;
    const Status s = getattr_status(o, name, &out);
    if (s == Status::absent)
        return otherwise;
    if (s == Status::property) {
        const PropertyAccess* p = property_of(o, name);
        if (!p->readable) [[unlikely]]
            detail::fail(s, o, name);
        return detail::run_getter(p, o, &out, true) ? otherwise : out;
    }
    if (s != Status::ok) [[unlikely]]
        detail::fail(detail::unanswered(s), o, name);
    return out;
}

// setattr(o, name, value): a strict store (R4)
SNAKEHEAD_INLINE void setattr(Object* o, const str& name, const Any& v)
{
    const Status s = setattr_status(o, name, v, false);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, name);
}

// reflect.set(o, name, value): converts an int into a float field, a float into f32 (R4)
SNAKEHEAD_INLINE void set(Object* o, const str& name, const Any& v)
{
    const Status s = setattr_status(o, name, v, true);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, name, false);
}

// reflect.get(o, name, T)
template <class R, class T>
SNAKEHEAD_INLINE R get(const Object* o, const str& name, const Descriptor* t)
{
    Any v;
    const Status s = get_status(o, name, detail::want<T>(t), false, &v);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, name, false);
    return detail::unbox_as<T>(v);
}

// reflect.get_optional(o, name, T): R is T | None (a pointer, or a std::variant<T, monostate>)
template <class R, class T>
SNAKEHEAD_INLINE R get_optional(const Object* o, const str& name, const Descriptor* t)
{
    Any v;
    const Status s = get_status(o, name, detail::want<T>(t), true, &v);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, name, false);
    if constexpr (std::is_pointer_v<R>)
        return v.is_none() ? nullptr : detail::unbox_as<T>(v);
    else
        return v.is_none() ? R{std::monostate{}} : R{detail::unbox_as<T>(v)};
}

// reflect.get_list(o, name, T) and reflect.get_dict(o, name, K, V) (step 2): the field's own list or
// dict, not a copy (CPython's object), where the field is declared as exactly that container;
// R is list<T> or dict<K, V>, `want` its Python text
// A list<T>'s or dict<K, V>'s heap object's descriptor (a list or dict field's FieldType::cls)
template <class C>
constexpr const Descriptor* container_descriptor()
{
    return &std::remove_pointer_t<decltype(std::declval<const C&>().object())>::descriptor;
}

// reflect.get_list(o, name, T) and reflect.get_dict(o, name, K, V) (step 2): the field's own list or
// dict, not a copy (CPython's object), where the field is declared as exactly that container;
// R is list<T> or dict<K, V>, `want` its Python text
template <class R>
SNAKEHEAD_INLINE R get_container(const Object* o, const str& name, const char* want)
{
    using O = std::remove_pointer_t<decltype(std::declval<const R&>().object())>;
    const Object* v = nullptr;
    const Status s = container_status(o, name, &O::descriptor, want, &v);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, name, false);
    return R::of_object(static_cast<O*>(const_cast<Object*>(v)));
}
template <class R>
SNAKEHEAD_INLINE R get_list(const Object* o, const str& name, const char* want) { return get_container<R>(o, name, want); }
template <class R>
SNAKEHEAD_INLINE R get_dict(const Object* o, const str& name, const char* want) { return get_container<R>(o, name, want); }

// vars(o): a new dict of its fields, in __dict__'s order
SNAKEHEAD_INLINE dict<str, Any> vars(const Object* o)
{
    dict<str, Any> out;
    const Status s = vars_status(o, &out);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, o, str());
    return out;
}

// reflect.fields(x) of a class, or of an object (its class's)
SNAKEHEAD_INLINE list<FieldInfo*> fields_of(const Descriptor* d)
{
    list<FieldInfo*> out;
    const Status s = fields_status(d, &out);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, nullptr, str(d->name), false);
    return out;
}
SNAKEHEAD_INLINE list<FieldInfo*> fields(const Object* o) { return fields_of(descriptor_of(o)); }

// dataclasses.fields(x) of an object, or of a class
SNAKEHEAD_INLINE tuple_of<DcField*> dc_fields_of(const Descriptor* d)
{
    tuple_of<DcField*> out;
    const Status s = dc_fields_status(d, &out);
    if (s != Status::ok) [[unlikely]]
        detail::fail(s, nullptr, str(d->name), false);
    return out;
}
SNAKEHEAD_INLINE tuple_of<DcField*> dc_fields(const Object* o) { return dc_fields_of(descriptor_of(o)); }

// reflect.tag(f, T): its first Annotated extra of type T, or None
template <class R, class T>
R tag(const FieldInfo* f, const Descriptor* t)
{
    std::uint16_t at = 0;
    const Tag* g = tag_find(f, t, &at);
    if constexpr (std::is_pointer_v<R>)
        return g == nullptr ? nullptr : detail::tag_as<T>(f->table, *g);
    else
        return g == nullptr ? R{std::monostate{}} : R{detail::tag_as<T>(f->table, *g)};
}

// reflect.tags(f, T): all its Annotated extras of type T
template <class R, class T>
R tags(const FieldInfo* f, const Descriptor* t)
{
    R out;
    if (f->member == nullptr)
        return out;
    for (std::uint16_t i = 0; i < f->member->ntags; ++i) {
        const Tag& g = f->table->tags[f->member->first_tag + i];
        if (g.type == t)
            out.append(detail::tag_as<T>(f->table, g));
    }
    return out;
}

// -- reflect.Kind as an Enum (what the compiler writes next to one: Enum_cpp) ------------------

inline constexpr const char* kind_names_[] = {"NONE", "BOOL", "INT", "FLOAT", "STR", "FIXED", "ENUM", "CLASS",
                                              "VALUE", "LIST", "DICT", "SET", "TUPLE", "TYPE", "FUNCTION", "ANY"};

inline constexpr std::array<Kind, 16> enum_members_(Kind)
{
    return {Kind::NONE, Kind::BOOL, Kind::INT, Kind::FLOAT, Kind::STR, Kind::FIXED, Kind::ENUM, Kind::CLASS,
            Kind::VALUE, Kind::LIST, Kind::DICT, Kind::SET, Kind::TUPLE, Kind::TYPE, Kind::FUNCTION, Kind::ANY};
}
inline const char* enum_name_(Kind c) { return kind_names_[static_cast<int>(c)]; }
inline Int enum_value_(Kind c) { return static_cast<std::int64_t>(c); }
inline int enum_index_(Kind, Int value)
{
    return value.value() >= 0 && value.value() < 16 ? static_cast<int>(value.value()) : -1;
}
const char* enum_missing_(Kind, Int value, int);
inline int enum_name_index_(Kind, const str& name)
{
    for (int i = 0; i < 16; ++i)
        if (name == kind_names_[i])
            return i;
    return -1;
}
inline std::string to_text(Kind c) { return std::string("Kind.") + enum_name_(c); }
inline std::string repr_text(Kind c) { return std::string("<Kind.") + enum_name_(c) + ": " + std::to_string(static_cast<int>(c)) + ">"; }
inline std::uint64_t hash_key(Kind c) { return snakehead::hash_key(Int(static_cast<int>(c))); }
inline bool key_equal(Kind a, Kind b) { return a == b; }

}  // namespace reflect

}  // namespace snakehead
