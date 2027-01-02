// SPDX-License-Identifier: MIT
// Snakehead runtime, reflection step 1 (reflect.hpp): lookup through the member tables,
// reading and writing fields by name, and the messages of the exceptions the wrappers raise
// (SPEC.md 4.3, rows 14 to 23). Nothing here raises: every function returns a Status, and the
// force-inlined wrapper in the generated function raises there (P6).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <optional>
#include <string>
#include <string_view>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/reflect.hpp"
#endif

namespace snakehead {

namespace reflect {

const GcType FieldInfo::gc_type = heap_type<FieldInfo>();
const Descriptor FieldInfo::descriptor = describe<FieldInfo>("FieldInfo", "snakehead.reflect", 0);
const GcType DcField::gc_type = heap_type<DcField>();
const Descriptor DcField::descriptor = describe<DcField>("Field", "dataclasses", 0);

}  // namespace reflect

const GcType FrozenInstanceError::gc_type = heap_type<FrozenInstanceError>();
const Descriptor FrozenInstanceError::descriptor =
    describe<FrozenInstanceError, BaseException, Exception, AttributeError>("dataclasses.FrozenInstanceError", "dataclasses", 0);

namespace reflect {

namespace {

struct Found {
    const Descriptor* owner = nullptr;
    const TypeTable* table = nullptr;
    const Member* m = nullptr;
};

// the value a failed store was given, for the exception's message (each thread's own: two
// threads may fail a store at once)
thread_local const Descriptor* last_value_type = nullptr;
thread_local double last_float = 0.0;   // the float an f32 field could not hold
thread_local std::string_view last_vars_field;
thread_local const char* last_want = "";   // the container reflect.get_list()/get_dict() asked for   // the field vars() could not read (a table's pool)

bool is_dunder(std::string_view n)
{
    return n.size() > 4 && n.substr(0, 2) == "__" && n.substr(n.size() - 2) == "__";
}

std::string_view name_of(const TypeTable* t, const Member& m) { return std::string_view(t->pool + m.name); }

// The member named [name] of [d] or of a class above it.
bool find(const Descriptor* d, std::string_view name, Found* out)
{
    for (const Descriptor* k = d; k != nullptr; k = k->base) {
        const TypeTable* t = k->members;
        if (t == nullptr)
            continue;
        std::size_t lo = 0, hi = t->nmembers;
        while (lo < hi) {
            const std::size_t mid = lo + (hi - lo) / 2;
            const Member& m = t->members[t->by_name[mid]];
            const int c = name.compare(name_of(t, m));
            if (c == 0) {
                *out = Found{k, t, &m};
                return true;
            }
            if (c < 0)
                hi = mid;
            else
                lo = mid + 1;
        }
    }
    return false;
}

// Whether every class from [d] up has a table (a host or built-in base has none).
bool tables_up(const Descriptor* d)
{
    for (const Descriptor* k = d; k != nullptr; k = k->base)
        if (k->members == nullptr)
            return false;
    return true;
}

// The member a MemberRef names, from the object's class [d].
Found deref(const Descriptor* d, MemberRef r)
{
    const Descriptor* owner = r.depth == d->depth ? d : d->display[r.depth];
    return Found{owner, owner->members, &owner->members->members[r.index]};
}

// The absent answer: CPython's AttributeError only where the class is closed.
Status absent(const Descriptor* d) { return (d->flags & DescFlags::closed) != 0 ? Status::absent : Status::absent_open; }

const char* at(const Object* o, const Member& m) { return reinterpret_cast<const char*>(o) + m.offset; }
char* at(Object* o, const Member& m) { return reinterpret_cast<char*>(o) + m.offset; }

// Whether field m of o is set: always, but for a field that may be read before it is set, whose
// bit in fields_set_ says (item 6: each object's own, so an object whose
// __init__ ran is read as any other).
bool is_set(const Object* o, const Member& m)
{
    if (m.set_bit < 0)
        return true;
    std::uint64_t bits;
    std::memcpy(&bits, reinterpret_cast<const char*>(o) + m.set_offset, sizeof bits);
    return (bits & (std::uint64_t(1) << m.set_bit)) != 0;
}

// The answer for a field an instance may lack: its own bit where it has one (CPython's
// AttributeError, `absent`, when it is not set), else 4.4's fault.
// Whether a read finds field m of o: set, or, for a field some class gives a class default, its
// default bit set by the object's own class.
bool is_readable(const Object* o, const Member& m)
{
    if (is_set(o, m))
        return true;
    if (m.default_words == 0)
        return false;
    std::uint64_t bits;
    std::memcpy(&bits, reinterpret_cast<const char*>(o) + m.set_offset + 8 * m.default_words, sizeof bits);
    return (bits & (std::uint64_t(1) << m.set_bit)) != 0;
}

Status unset_status(const Object* o, const Member& m)
{
    if (m.set_bit >= 0)
        return is_readable(o, m) ? Status::ok : Status::absent;
    return (m.flags & MemberFlags::maybe_unset) != 0 ? Status::maybe_unset : Status::ok;
}

// The stamp field m has in o's order of first assignments, 0 where it has none (or o keeps no
// such record: its table's order_offset is -1).
std::uint16_t order_stamp(const Object* o, const TypeTable* t, const Member& m)
{
    if (t->order_offset < 0 || m.order == Member::no_order)
        return 0;
    std::uint16_t stamp;
    std::memcpy(&stamp, reinterpret_cast<const char*>(o) + t->order_offset + 2 * (1 + m.order), sizeof stamp);
    return stamp;
}

// A write of a field that may be read before it is set records it, as snakehead::set_field does,
// and a write of any field of an object that keeps the order of first assignments stamps it
// there, as the generated writes do.
// (In a program with threads the words are read without the lock: load() and store().)
void mark_set(Object* o, const Member& m)
{
    const Locked hold(o);
    const TypeTable* t = descriptor_of(o)->members;
    if (t != nullptr && t->order_offset >= 0 && m.order != Member::no_order) {
        const auto word = [](char* at) -> std::uint16_t& { return *reinterpret_cast<std::uint16_t*>(at); };
        char* at_order = reinterpret_cast<char*>(o) + t->order_offset;
        char* at_stamp = at_order + 2 * (1 + m.order);
        if (::snakehead::detail::load_word(word(at_stamp)) == 0) {
            const auto next = static_cast<std::uint16_t>(::snakehead::detail::load_word(word(at_order)) + 1);
            ::snakehead::detail::store_word(word(at_order), next);
            ::snakehead::detail::store_word(word(at_stamp), next);
        }
    }
    if (m.set_bit < 0)
        return;
    std::uint64_t& bits = *reinterpret_cast<std::uint64_t*>(reinterpret_cast<char*>(o) + m.set_offset);
    ::snakehead::detail::store_word(bits, ::snakehead::detail::load_word(bits) | std::uint64_t(1) << m.set_bit);
}

// An int as a fixed-width integer of this width reads it back: modulo the width, as i32(x) keeps it.
// A u64 above 2**63 - 1 (a negative x) is no int.
static bool wrapped_int(std::int64_t x, std::uint8_t width, std::int64_t* out)
{
    switch (width) {
    case 0: *out = static_cast<std::int8_t>(x); return true;
    case 1: *out = static_cast<std::int16_t>(x); return true;
    case 2: *out = static_cast<std::int32_t>(x); return true;
    case 4: *out = static_cast<std::uint8_t>(x); return true;
    case 5: *out = static_cast<std::uint16_t>(x); return true;
    case 6: *out = static_cast<std::uint32_t>(x); return true;
    case 7: *out = x; return x >= 0;
    default: *out = x; return true;
    }
}

// A field's (or a ClassVar's, at p) value, boxed: an Enum's as its underlying int when
// [enum_value], otherwise unreadable, since an Enum in an Any is step 2.
Status read_value(const FieldType* t, const char* p, bool enum_value, Any* out)
{
    if ((t->flags & FieldType::opaque) != 0)
        return Status::unreadable;
    switch (t->kind) {
    case snakehead::Kind::None: *out = Any(); return Status::ok;
    case snakehead::Kind::Bool: *out = Any::of_bool(load(*reinterpret_cast<const bool*>(p))); return Status::ok;
    case snakehead::Kind::Int: *out = Any::of_int(load(*reinterpret_cast<const Int*>(p))); return Status::ok;
    case snakehead::Kind::Float: *out = Any::of_float(load(*reinterpret_cast<const double*>(p))); return Status::ok;
    case snakehead::Kind::Str: *out = box(load(*reinterpret_cast<const str*>(p))); return Status::ok;
    case snakehead::Kind::Fixed:
        switch (t->width) {
        case 0: *out = Any::of_int(load(*reinterpret_cast<const std::int8_t*>(p))); return Status::ok;
        case 1: *out = Any::of_int(load(*reinterpret_cast<const std::int16_t*>(p))); return Status::ok;
        case 2: *out = Any::of_int(std::int64_t{load(*reinterpret_cast<const std::int32_t*>(p))}); return Status::ok;
        case 3: *out = Any::of_int(load(*reinterpret_cast<const std::int64_t*>(p))); return Status::ok;
        case 4: *out = Any::of_int(load(*reinterpret_cast<const std::uint8_t*>(p))); return Status::ok;
        case 5: *out = Any::of_int(load(*reinterpret_cast<const std::uint16_t*>(p))); return Status::ok;
        case 6: *out = Any::of_int(static_cast<std::int64_t>(load(*reinterpret_cast<const std::uint32_t*>(p)))); return Status::ok;
        case 7: {
            const std::uint64_t v = load(*reinterpret_cast<const std::uint64_t*>(p));
            if (v > static_cast<std::uint64_t>(INT64_MAX)) {
                last_value_type = nullptr;
                return Status::overflow;   // no int holds it (a u64 read as an int: OverflowError)
            }
            *out = Any::of_int(static_cast<std::int64_t>(v));
            return Status::ok;
        }
        case 8: *out = Any::of_float(load(*reinterpret_cast<const float*>(p))); return Status::ok;
        default: *out = Any::of_float(load(*reinterpret_cast<const double*>(p))); return Status::ok;
        }
    case snakehead::Kind::Enum:
        if (!enum_value)
            return Status::unreadable;
        *out = Any::of_int(t->width == 8 ? load(*reinterpret_cast<const std::int64_t*>(p)) : load(*reinterpret_cast<const int*>(p)));
        return Status::ok;
    case snakehead::Kind::Class: {
        // a member<C>: the C* (C the field's class), whose Object part is at C's offset
        const char* c = load(*reinterpret_cast<const char* const*>(p));
        *out = c == nullptr ? Any() : box(reinterpret_cast<const Object*>(c + t->cls->object_offset));
        return Status::ok;
    }
    case snakehead::Kind::List:
        if ((t->flags & FieldType::any_elems) == 0)
            return Status::unreadable;
        *out = box(load(*reinterpret_cast<const list<Any>*>(p)));
        return Status::ok;
    case snakehead::Kind::Dict:
        if ((t->flags & FieldType::any_elems) == 0)
            return Status::unreadable;
        *out = box(load(*reinterpret_cast<const dict<str, Any>*>(p)));
        return Status::ok;
    case snakehead::Kind::Any: *out = load(*reinterpret_cast<const Any*>(p)); return Status::ok;
    default: return Status::unreadable;
    }
}

bool is_int(const Any& v) { return v.type() == &int_type; }
bool is_float(const Any& v) { return v.type() == &float_type; }

// Store [v] into the field at p (of type t): strict (setattr), or converting
// (reflect.set: an int into a float field, a float into f32 by rounding). The store is the
// field's own: the write barrier for references, the range check for fixed-width ints.
Status write_value(const FieldType* t, char* p, const Any& v, bool convert)
{
    // (a member<C>: the C*, whose Object part is at C's offset)
    const auto store_object = [&](char* at, char* c) {
#if defined(SNAKEHEAD_THREADS)
        const char* const old = ::snakehead::detail::word_ref(*reinterpret_cast<char**>(at)).exchange(c, std::memory_order_acq_rel);
        if (old != nullptr)
            ::snakehead::detail::dropping(reinterpret_cast<const Object*>(old + t->cls->object_offset));
#else
        *reinterpret_cast<char**>(at) = c;
#endif
    };
    last_value_type = v.type();
    if ((t->flags & (FieldType::opaque | FieldType::literal)) != 0)
        return Status::unwritable;
    switch (t->kind) {
    case snakehead::Kind::None:
        if (!v.is_none())
            return Status::wrong_type;
        return Status::ok;
    case snakehead::Kind::Bool:
        if (v.type() != &bool_type)
            return Status::wrong_type;
        store(*reinterpret_cast<bool*>(p), v.bool_value());
        return Status::ok;
    case snakehead::Kind::Int:
        if (!is_int(v))
            return Status::wrong_type;
        store(*reinterpret_cast<Int*>(p), stored(p, Int(v.int_value())));
        return Status::ok;
    case snakehead::Kind::Float:
        if (is_float(v))
            store(*reinterpret_cast<double*>(p), v.float_value());
        else if (convert && is_int(v))
            store(*reinterpret_cast<double*>(p), to_float(v.int_value()));
        else
            return Status::wrong_type;
        return Status::ok;
    case snakehead::Kind::Str:
        if (v.type() != &StrObject::descriptor)
            return Status::wrong_type;
        store(*reinterpret_cast<str*>(p), stored(p, str::of_object(static_cast<StrObject*>(v.object()))));
        return Status::ok;
    case snakehead::Kind::Fixed: {
        if (t->width >= 8) {
            double x;
            if (is_float(v))
                x = v.float_value();
            else if (convert && is_int(v))
                x = to_float(v.int_value());
            else
                return Status::wrong_type;
            if (t->width == 9) {
                store(*reinterpret_cast<double*>(p), x);
                return Status::ok;
            }
            const float f = static_cast<float>(x);
            if (std::isfinite(x) && !std::isfinite(f)) {
                last_value_type = &float_type;
                last_float = x;
                return Status::overflow;      // f32(x) of a double beyond float32 (OverflowError)
            }
            if (!convert && static_cast<double>(f) != x && !std::isnan(x))
                return Status::not_float32;   // CPython would keep the double; compiled would round
            store(*reinterpret_cast<float*>(p), f);
            return Status::ok;
        }
        if (!is_int(v))
            return Status::wrong_type;
        const auto x = static_cast<std::int64_t>(v.int_value().low_bits());   // stored modulo the width, as i32(x) is
        switch (t->width) {
        case 0: store(*reinterpret_cast<std::int8_t*>(p), static_cast<std::int8_t>(x)); break;
        case 1: store(*reinterpret_cast<std::int16_t*>(p), static_cast<std::int16_t>(x)); break;
        case 2: store(*reinterpret_cast<std::int32_t*>(p), static_cast<std::int32_t>(x)); break;
        case 3: store(*reinterpret_cast<std::int64_t*>(p), x); break;
        case 4: store(*reinterpret_cast<std::uint8_t*>(p), static_cast<std::uint8_t>(x)); break;
        case 5: store(*reinterpret_cast<std::uint16_t*>(p), static_cast<std::uint16_t>(x)); break;
        case 6: store(*reinterpret_cast<std::uint32_t*>(p), static_cast<std::uint32_t>(x)); break;
        default: store(*reinterpret_cast<std::uint64_t*>(p), static_cast<std::uint64_t>(x)); break;
        }
        return Status::ok;
    }
    case snakehead::Kind::Class: {
        Object* o = v.object();
        if (v.is_none()) {
            if (!t->optional)
                return Status::wrong_type;
            store_object(p, nullptr);
            return Status::ok;
        }
        if (o == nullptr || v.kind() != snakehead::Kind::Class || !is_subtype(v.type(), t->cls))
            return Status::wrong_type;
        (void)stored(p, o);
        store_object(p, reinterpret_cast<char*>(o) - t->cls->object_offset);
        return Status::ok;
    }
    case snakehead::Kind::List:
        if ((t->flags & FieldType::any_elems) == 0)
            return Status::unwritable;
        if (!any_is_list(v))
            return Status::wrong_type;
        store(*reinterpret_cast<list<Any>*>(p), stored(p, unbox_list(v)));
        return Status::ok;
    case snakehead::Kind::Dict:
        if ((t->flags & FieldType::any_elems) == 0)
            return Status::unwritable;
        if (v.type() != &DictObject<str, Any>::descriptor)
            return Status::wrong_type;
        store(*reinterpret_cast<dict<str, Any>*>(p), stored(p, dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(v.object()))));
        return Status::ok;
    case snakehead::Kind::Any:
        store(*reinterpret_cast<Any*>(p), stored(p, v));
        return Status::ok;
    default:
        return Status::unwritable;
    }
}

// A ClassVar's constant (a static constexpr member of its struct).
Status read_classvar(const Member& m, Any* out)
{
    return read_value(m.type, static_cast<const char*>(m.value), false, out);
}

// An InitVar read by name (row 19): CPython finds the class default, a plain class attribute,
// or has no attribute. A default that is not a constant the table holds (an int, a float, a bool,
// a str or None) is not read by name yet.
Status read_initvar(const Member& m, Any* out)
{
    if ((m.flags & MemberFlags::has_default) == 0)
        return Status::absent;
    const Tag* g = static_cast<const Tag*>(m.value);
    if (g == nullptr)
        return Status::unreadable;
    if (g->type == &int_type)
        *out = Any::of_int(g->i);
    else if (g->type == &float_type)
        *out = Any::of_float(g->f);
    else if (g->type == &bool_type)
        *out = Any::of_bool(g->i != 0);
    else if (g->type == &StrObject::descriptor)
        *out = box(str(std::string_view(static_cast<const char*>(g->p), g->len)));
    else if (g->type == &none_type)
        *out = Any();
    else
        return Status::unreadable;
    return Status::ok;
}

// `__dict__` of a closed class with a table: absent for a slots=True class, else there (vars()
// gives its value); -1 where the table cannot say
int has_dict(const Descriptor* d, std::string_view n)
{
    if (n != "__dict__" || d->members == nullptr || (d->flags & DescFlags::closed) == 0)
        return -1;
    return (d->members->flags & TypeTable::slots) != 0 ? 0 : 1;
}

}  // namespace

// The attributes o was given after its __init__ by dynamic code, or None (any.hpp)
static Any extras_of(const Object* o)
{
    const auto hook = dyn_extras_hook.load(std::memory_order_acquire);
    return hook == nullptr ? Any() : hook(o, nullptr, nullptr);
}
// ... and the attribute of its class there, which the class's table does not list
static bool find_class_attr(const Object* o, const str& name, Any* out)
{
    const auto hook = dyn_extras_hook.load(std::memory_order_acquire);
    bool found = false;
    if (hook != nullptr)
        *out = hook(o, &name, &found);
    return found;
}
static bool find_extra(const Object* o, const str& name, Any* out)
{
    const Any held = extras_of(o);
    if (held.is_none())
        return false;
    const std::optional<Any> v = dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(held.object())).found(name);
    if (v)
        *out = *v;
    return v.has_value();
}
// (found in the class, a field and a property come before them, as in CPython)
static bool before_extras(const Found& f) { return f.m->kind == MemberKind::Field || f.m->kind == MemberKind::Property; }

Status hasattr_status(const Object* o, const str& name, bool* out)
{
    const std::string_view n = name.view();
    const Descriptor* d = descriptor_of(o);
    if (is_dunder(n)) {
        const int h = has_dict(d, n);
        if (h < 0)
            return Status::dunder;
        *out = h == 1;
        return Status::ok;
    }
    Found f;
    const bool found = find(d, n, &f);
    if (Any v; ((!found || !before_extras(f)) && find_extra(o, name, &v)) || (!found && find_class_attr(o, name, &v))) {
        *out = true;
        return Status::ok;
    }
    if (!found) {
        const Status s = absent(d);
        if (s == Status::absent)
            *out = false;
        return s == Status::absent ? Status::ok : s;
    }
    switch (f.m->kind) {
    case MemberKind::Field: {
        const Status s = unset_status(o, *f.m);
        if (s == Status::absent) {
            *out = false;   // not set yet: CPython's hasattr() says False
            return Status::ok;
        }
        if (s != Status::ok)
            return s;
        break;
    }
    case MemberKind::Property: return Status::property;   // CPython runs the getter: the wrapper does (step 2)
    case MemberKind::InitVar:
        *out = (f.m->flags & MemberFlags::has_default) != 0;   // the class default, or none (row 19)
        return Status::ok;
    case MemberKind::ClassVar:
    case MemberKind::Method: break;
    }
    *out = true;
    return Status::ok;
}

Status getattr_status(const Object* o, const str& name, Any* out)
{
    const std::string_view n = name.view();
    const Descriptor* d = descriptor_of(o);
    if (is_dunder(n))
        return has_dict(d, n) == 0 ? Status::absent : Status::dunder;   // a slots=True class has no __dict__
    Found f;
    const bool found = find(d, n, &f);
    if (((!found || !before_extras(f)) && find_extra(o, name, out)) || (!found && find_class_attr(o, name, out)))
        return Status::ok;
    if (!found)
        return absent(d);
    switch (f.m->kind) {
    case MemberKind::Field: {
        const Status s = unset_status(o, *f.m);
        if (s != Status::ok)
            return s;
        return read_value(f.m->type, at(o, *f.m), false, out);
    }
    case MemberKind::ClassVar: return read_classvar(*f.m, out);
    case MemberKind::Property: return Status::property;
    case MemberKind::Method: return Status::method;
    case MemberKind::InitVar: return read_initvar(*f.m, out);
    }
    return Status::unreadable;
}

Status setattr_status(Object* o, const str& name, const Any& v, bool convert)
{
    const std::string_view n = name.view();
    const Descriptor* d = descriptor_of(o);
    // a frozen dataclass's own __setattr__ refuses every name, before anything else (row 20)
    if (d->members != nullptr && (d->members->flags & TypeTable::frozen) != 0)
        return Status::frozen;
    if (is_dunder(n))
        return Status::dunder;
    Found f;
    if (!find(d, n, &f))
        return Status::cannot_add;   // CPython adds it, or refuses it as a slots=True class does (row 20)
    switch (f.m->kind) {
    case MemberKind::Field:
        if ((f.m->flags & MemberFlags::frozen) != 0)
            return Status::frozen;   // a field of a frozen dataclass above it (its __setattr__)
        if (convert && (f.m->flags & MemberFlags::annotated) == 0)
            return Status::unannotated;
        {
            const Status s = write_value(f.m->type, at(o, *f.m), v, convert);
            if (s == Status::ok)
                mark_set(o, *f.m);
            return s;
        }
    case MemberKind::ClassVar: return convert ? Status::not_field : Status::read_only;
    case MemberKind::Property: return convert ? Status::not_field : Status::no_setter;
    case MemberKind::Method: return convert ? Status::not_field : Status::read_only;
    case MemberKind::InitVar:
        if (convert)
            return Status::not_field;
        return (f.m->flags & MemberFlags::has_default) != 0 ? Status::read_only : Status::cannot_add;
    }
    return Status::unwritable;
}

const PropertyAccess* property_of(const Object* o, const str& name)
{
    Found f;
    if (!find(descriptor_of(o), name.view(), &f) || f.m->kind != MemberKind::Property)
        return nullptr;
    return static_cast<const PropertyAccess*>(f.m->value);
}

Status container_status(const Object* o, const str& name, const Descriptor* type, const char* want, const Object** out)
{
    last_want = want;
    const std::string_view n = name.view();
    if (is_dunder(n))
        return Status::dunder;
    const Descriptor* d = descriptor_of(o);
    Found f;
    if (!find(d, n, &f))
        return absent(d);
    if (f.m->kind != MemberKind::Field)
        return Status::not_field;
    if ((f.m->flags & MemberFlags::annotated) == 0)
        return Status::unannotated;
    {
        const Status s = unset_status(o, *f.m);
        if (s != Status::ok)
            return s;
    }
    const FieldType* t = f.m->type;
    if ((t->kind != snakehead::Kind::List && t->kind != snakehead::Kind::Dict) || t->cls != type)
        return Status::not_container;
    // a list<T> or dict<K, V>: the heap object's pointer (null: None, of `T | None`)
    const Object* v = *reinterpret_cast<const Object* const*>(at(o, *f.m));
    if (v == nullptr)
        return Status::container_none;
    *out = v;
    return Status::ok;
}

Status get_status(const Object* o, const str& name, Want want, bool optional, Any* out)
{
    const std::string_view n = name.view();
    if (is_dunder(n))
        return Status::dunder;
    const Descriptor* d = descriptor_of(o);
    Found f;
    if (!find(d, n, &f))
        return absent(d);
    if (f.m->kind != MemberKind::Field)
        return Status::not_field;
    if ((f.m->flags & MemberFlags::annotated) == 0)
        return Status::unannotated;
    {
        const Status s = unset_status(o, *f.m);
        if (s != Status::ok)
            return s;
    }
    const FieldType* t = f.m->type;
    Any v;
    const Status s = read_value(t, at(o, *f.m), want.kind == snakehead::Kind::Enum, &v);
    if (s != Status::ok)
        return s;
    last_value_type = v.type();
    if (v.is_none()) {
        if (!optional || (t->kind != snakehead::Kind::Class && t->kind != snakehead::Kind::Any && t->kind != snakehead::Kind::None))
            return Status::is_none;
        *out = v;
        return Status::ok;
    }
    // the field's declared kind must give a T (an Any field: its value's type)
    const bool any = t->kind == snakehead::Kind::Any;
    switch (want.kind) {
    case snakehead::Kind::Int:
        if (!(is_int(v) && (any || t->kind == snakehead::Kind::Int || (t->kind == snakehead::Kind::Fixed && t->width < 8))))
            return Status::not_wanted;
        *out = v;
        return Status::ok;
    case snakehead::Kind::Float:
        if (is_float(v) && (any || t->kind == snakehead::Kind::Float || t->kind == snakehead::Kind::Fixed))
            *out = v;
        else if (is_int(v) && (any || t->kind == snakehead::Kind::Int || t->kind == snakehead::Kind::Fixed))
            *out = Any::of_float(to_float(v.int_value()));   // float(x), on both sides
        else
            return Status::not_wanted;
        return Status::ok;
    case snakehead::Kind::Bool:
        if (v.type() != &bool_type)
            return Status::not_wanted;
        *out = v;
        return Status::ok;
    case snakehead::Kind::Str:
        if (v.type() != &StrObject::descriptor)
            return Status::not_wanted;
        *out = v;
        return Status::ok;
    case snakehead::Kind::Enum:
        if (t->kind != snakehead::Kind::Enum || t->cls != want.type)
            return Status::not_wanted;
        *out = v;
        return Status::ok;
    case snakehead::Kind::Fixed:
        if (want.width >= 8) {
            double x;
            if (is_float(v))
                x = v.float_value();
            else if (is_int(v) && t->kind != snakehead::Kind::Bool)
                x = to_float(v.int_value());
            else
                return Status::not_wanted;
            if (want.width == 8) {
                const float r = static_cast<float>(x);   // f32(x): rounded, as on CPython
                if (std::isfinite(x) && !std::isfinite(r)) {
                    last_value_type = &float_type;
                    last_float = x;
                    return Status::overflow;
                }
                x = static_cast<double>(r);
            }
            *out = Any::of_float(x);
            return Status::ok;
        }
        if (!is_int(v))
            return Status::not_wanted;
        {
            std::int64_t x;
            if (!wrapped_int(static_cast<std::int64_t>(v.int_value().low_bits()), want.width, &x)) {
                last_value_type = nullptr;
                return Status::overflow;
            }   // a u64 above 2**63 - 1, which no int holds
            *out = Any::of_int(x);
        }
        return Status::ok;
    default:   // a class
        if (v.object() == nullptr || v.kind() != snakehead::Kind::Class || !is_subtype(v.type(), want.type))
            return Status::not_wanted;
        *out = v;
        return Status::ok;
    }
}

static Status class_vars_status(const Object* o, VarsPut put, void* to, VarsRead read);
Status vars_into(const Object* o, VarsPut put, void* to, VarsRead read)
{
    const Status s = class_vars_status(o, put, to, read);
    if (s == Status::ok)
        if (const Any held = extras_of(o); !held.is_none())
            for (auto [k, v] : dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(held.object())).items())
                put(to, k, v);
    return s;
}
Status vars_status(const Object* o, dict<str, Any>* out)
{
    return vars_into(o, [](void* to, const str& k, const Any& v) { static_cast<dict<str, Any>*>(to)->set(k, v); }, out);
}

static Status class_vars_status(const Object* o, VarsPut put, void* to, VarsRead read)
{
    const Descriptor* d = descriptor_of(o);
    const TypeTable* t = d->members;
    if (t == nullptr || (d->flags & DescFlags::closed) == 0)
        return Status::no_vars;
    if ((t->flags & TypeTable::slots) != 0)
        return Status::slots;
    // an object some of whose fields may not be set (a class whose construction may skip a
    // base's __init__, or with a late field): the fields set on it, from their bits, as CPython's
    // __dict__ has only those (item 6), in the order they were first set
    //
    const bool by_bits = (d->flags & DescFlags::complete) == 0;
    if ((t->flags & TypeTable::vars_ordered) == 0)
        return Status::no_vars;
    Status result = Status::ok;
    last_vars_field = {};
    auto list = [&](std::uint16_t i) {
        const Found f = deref(d, t->vars[i]);
        Any v;
        result = read_value(f.m->type, at(o, *f.m), false, &v);
        if (result == Status::unreadable && read != nullptr && read(o, name_of(f.table, *f.m), &v))
            result = Status::ok;
        if (result == Status::ok)
            put(to, str::of_literal(name_of(f.table, *f.m).data(), name_of(f.table, *f.m).size()), v);
        else
            last_vars_field = name_of(f.table, *f.m);   // for the message
    };
    if (!by_bits || t->order_offset < 0) {
        for (std::uint16_t i = 0; i < t->nvars && result == Status::ok; ++i)
            if (!by_bits || is_set(o, *deref(d, t->vars[i]).m))
                list(i);
        return result;
    }
    // by the stamps 1, 2, ... the object gave its fields as it first set them, then any set field
    // without one in the table's order; nothing is allocated
    std::uint16_t count;
    std::memcpy(&count, reinterpret_cast<const char*>(o) + t->order_offset, sizeof count);
    for (unsigned stamp = 1; stamp <= count && result == Status::ok; ++stamp)
        for (std::uint16_t i = 0; i < t->nvars; ++i) {
            const Member& m = *deref(d, t->vars[i]).m;
            if (order_stamp(o, t, m) == stamp) {
                if (is_set(o, m))
                    list(i);
                break;
            }
        }
    for (std::uint16_t i = 0; i < t->nvars && result == Status::ok; ++i) {
        const Member& m = *deref(d, t->vars[i]).m;
        if (order_stamp(o, t, m) == 0 && is_set(o, m))
            list(i);
    }
    return result;
}

namespace {

dict<str, Any> metadata_of(const TypeTable* t, const Member& m)
{
    dict<str, Any> md;
    for (std::uint16_t i = 0; i < m.nmeta; ++i) {
        const Meta& e = t->meta[m.first_meta + i];
        const Tag& g = e.value;
        Any v;
        if (g.type == &int_type)
            v = Any::of_int(g.i);
        else if (g.type == &float_type)
            v = Any::of_float(g.f);
        else if (g.type == &bool_type)
            v = Any::of_bool(g.i != 0);
        else if (g.type == &StrObject::descriptor)
            v = box(str(std::string_view(static_cast<const char*>(g.p), g.len)));
        md.set(str(std::string_view(t->pool + e.key)), v);
    }
    return md;
}

reflect::Kind kind_of(const FieldType* t) { return static_cast<reflect::Kind>(static_cast<int>(t->kind)); }

}  // namespace

namespace {

list<FieldInfo*> fields_list(const Descriptor* d)
{
    list<FieldInfo*> out;
    const TypeTable* t = d->members;
    if (t == nullptr)
        return out;
    for (std::uint16_t i = 0; i < t->nfields; ++i) {
        const Found f = deref(d, t->fields[i]);
        FieldInfo* fi = make<FieldInfo>();
        fi->name = stored(fi, str(name_of(f.table, *f.m)));
        fi->kind = kind_of(f.m->type);
        fi->optional = f.m->type->optional;
        if (const snakehead::Kind k = f.m->type->kind; k == snakehead::Kind::Class || k == snakehead::Kind::Value || k == snakehead::Kind::Enum)
            fi->cls = f.m->type->cls;
        fi->metadata = stored(fi, metadata_of(f.table, *f.m));
        fi->table = f.table;
        fi->member = f.m;
        out.append(fi);
    }
    return out;
}

}  // namespace

Status fields_status(const Descriptor* d, list<FieldInfo*>* out)
{
    if (!tables_up(d))
        return Status::no_table;
    *out = fields_list(d);
    return Status::ok;
}

Status dc_fields_status(const Descriptor* d, tuple_of<DcField*>* out)
{
    const TypeTable* t = d->members;
    if (t == nullptr || !tables_up(d))
        return Status::no_table;
    if ((t->flags & TypeTable::dataclass) == 0)
        return Status::not_dataclass;
    for (std::uint16_t i = 0; i < t->nfields; ++i) {
        const Found f = deref(d, t->fields[i]);
        const std::uint16_t fl = f.m->flags;
        DcField* x = make<DcField>();
        x->name = stored(x, str(name_of(f.table, *f.m)));
        x->init = (fl & MemberFlags::init) != 0;
        x->repr = (fl & MemberFlags::repr) != 0;
        x->compare = (fl & MemberFlags::compare) != 0;
        if ((fl & MemberFlags::hash_none) != 0)
            x->hash = std::monostate{};
        else
            x->hash = (fl & MemberFlags::hash) != 0;
        x->kw_only = (fl & MemberFlags::kw_only) != 0;
        x->metadata = stored(x, metadata_of(f.table, *f.m));
        out->append(x);
    }
    return Status::ok;
}

const Tag* tag_find(const FieldInfo* f, const Descriptor* t, std::uint16_t* index)
{
    if (f->member == nullptr)
        return nullptr;
    for (std::uint16_t i = 0; i < f->member->ntags; ++i) {
        const Tag& g = f->table->tags[f->member->first_tag + i];
        if (g.type == t) {
            *index = i;
            return &g;
        }
    }
    return nullptr;
}

namespace detail {

namespace {

// What a bad status becomes.
enum class Outcome : std::uint8_t { raise, frozen };

// A value's type, as type(v).__name__ gives it
std::string type_text(const Descriptor* d)
{
    if (d == nullptr || d == &none_type)
        return "NoneType";
    return type_short_name(d);
}

// A field's type as its annotation spells it (row 21's "takes T")
std::string field_type_text(const FieldType* t)
{
    static constexpr const char* fixed[] = {"i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64"};
    std::string n;
    switch (t->kind) {
    case snakehead::Kind::None: return "None";
    case snakehead::Kind::Bool: n = "bool"; break;
    case snakehead::Kind::Int: n = "int"; break;
    case snakehead::Kind::Float: n = "float"; break;
    case snakehead::Kind::Str: n = "str"; break;
    case snakehead::Kind::Fixed: n = t->width < 10 ? fixed[t->width] : "float"; break;
    case snakehead::Kind::List: n = "list[Any]"; break;
    case snakehead::Kind::Dict: n = "dict[str, Any]"; break;
    case snakehead::Kind::Any: n = "Any"; break;
    default: n = t->cls != nullptr ? type_short_name(t->cls) : "object"; break;
    }
    return t->optional ? n + " | None" : n;
}

// The field [name] of o's class, for the message's type (null where there is none)
const FieldType* field_type_of(const Object* o, std::string_view name)
{
    Found f;
    if (o == nullptr || !find(descriptor_of(o), name, &f) || f.m->kind != MemberKind::Field)
        return nullptr;
    return f.m->type;
}

// What a bad status becomes
enum class Becomes : std::uint8_t { raise, frozen };
// The message of a bad status, its kind, and what to do with them
Becomes message_of(Status s, const Object* o, const str& name, bool raw, FaultKind* kind, std::string& m)
{
    Becomes outcome = Becomes::raise;
    *kind = FaultKind::TypeError;
    {
        const std::string cls = o != nullptr ? std::string(type_short_name(descriptor_of(o))) : std::string(name.view());
        const std::string n(name.view());
        // vars() (no name): the field it could not read, where it names one
        const std::string field = n.empty() && o != nullptr ? std::string(last_vars_field) : n;
        const std::string q = "'" + n + "'";
        switch (s) {
        // CPython's texts (rows 14, 15, 19, 20): every class is answered as a slots=True one
        case Status::absent:
        case Status::absent_open:
        case Status::dunder:
            *kind = FaultKind::AttributeError;
            m = "'" + cls + "' object has no attribute " + q;
            break;
        // hasattr() and getattr() never raise AttributeError where CPython may answer (
        // review): a name the table cannot settle is a TypeError of Snakehead's own
        case Status::open_class:
            m = "cannot answer for " + q + ": '" + cls + "' is not a closed class (SPEC.md 4.3)";
            break;
        case Status::dunder_name:
            m = "cannot answer for " + q + ": a dunder name is not looked up by name (SPEC.md 4.3)";
            break;
        case Status::cannot_add:
            *kind = FaultKind::AttributeError;
            m = "'" + cls + "' object has no attribute " + q + " and no __dict__ for setting new attributes";
            break;
        case Status::read_only:
            *kind = FaultKind::AttributeError;
            m = "'" + cls + "' object attribute " + q + " is read-only";
            break;
        case Status::frozen:
            outcome = Becomes::frozen;
            m = "cannot assign to field " + q;
            break;
        case Status::maybe_unset:
            m = (o != nullptr && n.empty() ? "vars() of a '" + cls + "', some of whose fields"
                                           : "field " + q + " of '" + cls + "'") +
                " may not be set yet where reflection reads it: an __init__ assigns it after super().__init__() or anything that "
                "lets self be seen, or after a return (4.4)" +
                (n.empty() ? std::string(": an override may set it before fields CPython's __dict__ lists first, in an order "
                                         "the compiled object does not record")
                           : std::string());
            break;
        // the steps of 3.6 not built yet (rows 17 and 18)
        case Status::property:
            m = q + " is a property of '" + cls + "' whose type reflection does not read by name yet (reflection's step 2)";
            break;
        case Status::no_setter:
            *kind = FaultKind::AttributeError;
            m = "property " + q + " of '" + cls + "' object has no setter";
            break;
        case Status::method:
            m = q + " is a method of '" + cls + "': getattr() of a method, the bound method, is not supported yet (reflection's step 3)";
            break;
        case Status::unreadable:
            if (raw)
                m = (n.empty() ? "vars() of a '" + cls + "' reaches " + (field.empty() ? std::string("a field") : "field '" + field + "'") + ","
                               : "field " + q + " of '" + cls + "' is") +
                    " of a type reflection does not read by name yet (reflection's step 2)";
            else
                m = "field " + q + " of '" + cls + "' is of a type reflection reads by name from step 2 on (4.3)";
            break;
        case Status::unwritable:
            m = "field " + q + " of '" + cls + "' is of a type reflection " +
                (raw ? std::string("does not write by name yet (reflection's step 2)") : std::string("writes by name from step 2 on (4.3)"));
            break;
        // row 21: the same on both sides (snakehead.reflect's set raises it under CPython)
        case Status::wrong_type: {
            const FieldType* t = field_type_of(o, name.view());
            m = "field " + q + " of '" + cls + "' takes " + (t != nullptr ? field_type_text(t) : std::string("another type")) +
                ", not " + type_text(last_value_type);
            break;
        }
        case Status::not_float32:
            m = "field " + q + " of '" + cls + "' takes f32, not float: storing would round it (reflect.set() rounds, on both sides)";
            break;
        case Status::overflow:
            *kind = FaultKind::OverflowError;
            if (last_value_type == &float_type)
                m = snakehead::to_text(last_float) + " does not fit in f32";
            else
                m = "field '" + field + "' of '" + cls + "' holds a u64 above 2**63 - 1, which an int does not hold here" +
                    (n.empty() ? std::string(" (vars())") : std::string());
            break;
        case Status::not_wanted:
            m = "field " + q + " of '" + cls + "' holds a " + type_text(last_value_type) +
                ", not the type reflect.get() asked for (only an int converts, to a float: 4.2)";
            break;
        case Status::unannotated:
            m = q + " of '" + cls + "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)";
            break;
        case Status::not_field: m = q + " of '" + cls + "' is not a field"; break;
        case Status::is_none: m = "field " + q + " of '" + cls + "' is None: read it with reflect.get_optional()"; break;
        case Status::not_container: m = "field " + q + " of '" + cls + "' is not a " + last_want; break;
        case Status::container_none: m = "field " + q + " of '" + cls + "' is None, not a " + last_want; break;
        // row 22: CPython's text
        case Status::no_vars:
        case Status::slots: m = "vars() argument must have __dict__ attribute"; break;
        case Status::not_dataclass: m = "must be called with a dataclass type or instance"; break;
        case Status::no_table: m = "'" + cls + "' has no member table: reflection reads script classes (3.3)"; break;
        case Status::ok: m = "reflection"; break;
        }
    }
    return outcome;
}

}  // namespace

void raise_status(Status s, const Object* o, const str& name, bool raw)
{
    FaultKind kind;
    std::string message;
    switch (message_of(s, o, name, raw, &kind, message)) {
    case Becomes::frozen: raise(exception_of<FrozenInstanceError>(message.data(), message.size())); break;
    case Becomes::raise: raise_kind(kind, message.data(), message.size()); break;
    }
}

}  // namespace detail

const char* enum_missing_(Kind, Int value, int)
{
    static thread_local std::string message;
    message = snakehead::to_text(value) + " is not a valid Kind";
    return message.c_str();
}

}  // namespace reflect

}  // namespace snakehead
