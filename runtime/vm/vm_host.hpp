// SPDX-License-Identifier: MIT
// Host calls from the register VM (docs/design/microcontroller.md, 9.13): `snakehead vm` writes,
// beside a program's image, the C++ glue of the host functions it calls (<image>.host.cpp), and
// shvm is built with it and the hosts' sources. The glue's natives take the VM's words and give
// one back, converting them to and from the types generated code passes the host, and call the
// host as generated code does (snakehead::host_call): the same conversions at the boundary, the
// same faults.
//
// Included by the glue after the runtime (its headers, or `import snakehead;`): this header
// names only the runtime's public types, and the words' encoding, which vm.cpp defines too.
#pragma once

#include <bit>
#include <concepts>
#include <cstddef>
#include <cstdint>
#include <variant>
#include <tuple>
#include <type_traits>
#include <utility>

namespace snakehead::vm::host {

// A native of the glue: its arguments' words, their count, where its result's word goes.
using Native = void (*)(std::uint64_t* a, std::uint32_t n, std::uint64_t* r);

// A host's exception class the program raises, catches or derives from, as the image names it
// ("host:" and its C++ name): its descriptor, its object's size, and how to make one.
struct Class {
    const char* name;
    const snakehead::Descriptor* desc;
    std::size_t size;
    snakehead::BaseException* (*make)();
    // a script class deriving from a host class ("hostsub:" and the class as the image names it):
    // the glue's C++ class of its objects (the host's, its overrides, the script's fields after
    // it): its collector type, where the fields start from its snakehead::Object part, and where
    // that part is
    const snakehead::GcType* gctype = nullptr;
    std::size_t (*field_offset)() = nullptr;
    std::uint32_t object_offset = 0;
};
struct Entry {
    const char* name;   // "host:" and the host function's C++ name, as the image names it
    Native fn;
};

// The VM's words (vm.cpp's Word): an int, a bool or a fixed-width integer as its snakehead::Int's
// word (with big integers, twice a small value or a Big's address + 1; else the value itself), a
// float or an f32 as a double's bits, a reference (a str, a host object, None) as its address.
template <class T>
T from_word(std::uint64_t w);

#ifndef SNAKEHEAD_BIGINT   // (int.hpp's default, which a module does not carry)
#define SNAKEHEAD_BIGINT 1
#endif

inline snakehead::Int int_of_word(std::uint64_t w)
{
#if SNAKEHEAD_BIGINT
    return snakehead::Int::of_word(static_cast<std::int64_t>(w));
#else
    return snakehead::Int(static_cast<std::int64_t>(w));
#endif
}

inline std::uint64_t word_of_int(snakehead::Int v)
{
#if SNAKEHEAD_BIGINT
    return static_cast<std::uint64_t>(v.word());
#else
    return static_cast<std::uint64_t>(v.value());
#endif
}

template <>
inline snakehead::Int from_word<snakehead::Int>(std::uint64_t w) { return int_of_word(w); }
template <>
inline double from_word<double>(std::uint64_t w) { return std::bit_cast<double>(w); }
template <>
inline float from_word<float>(std::uint64_t w) { return static_cast<float>(std::bit_cast<double>(w)); }
template <>
inline bool from_word<bool>(std::uint64_t w) { return int_of_word(w) != snakehead::Int(std::int64_t{0}); }
template <>
inline snakehead::str from_word<snakehead::str>(std::uint64_t w)
{
    return snakehead::str::of_object(reinterpret_cast<snakehead::StrObject*>(static_cast<std::uintptr_t>(w)));
}

// a fixed-width integer: the int's value, which the VM keeps within the type's range
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool>)
T fixed_from_word(std::uint64_t w)
{
    return static_cast<T>(int_of_word(w).low_bits());
}

// a host object (or None: null)
// A word holds an object as the address of its snakehead::Object (its header): a host class with
// a vtable of its own (an Awaitable, a class with a virtual method) has its pointers elsewhere,
// so each conversion goes through snakehead::Object*.
template <class T>
    requires std::is_pointer_v<T>
T pointer_from_word(std::uint64_t w)
{
    auto* o = reinterpret_cast<snakehead::Object*>(static_cast<std::uintptr_t>(w));
    if constexpr (std::is_base_of_v<snakehead::Object, std::remove_cv_t<std::remove_pointer_t<T>>>)
        return static_cast<T>(o);
    else
        return reinterpret_cast<T>(o);
}

inline std::uint64_t to_word(snakehead::Int v) { return word_of_int(v); }
inline std::uint64_t to_word(bool b) { return word_of_int(snakehead::Int(std::int64_t{b ? 1 : 0})); }
inline std::uint64_t to_word(double d) { return std::bit_cast<std::uint64_t>(d); }
inline std::uint64_t to_word(float f) { return std::bit_cast<std::uint64_t>(static_cast<double>(f)); }
inline std::uint64_t to_word(const snakehead::str& s)
{
    return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(s.object()));
}
template <class T>
    requires(std::is_integral_v<T> && !std::is_same_v<T, bool>)
std::uint64_t to_word(T v)
{
    if constexpr (std::is_same_v<T, std::uint64_t>)
        return word_of_int(snakehead::Int::from_u64(v));
    else
        return word_of_int(snakehead::Int(static_cast<std::int64_t>(v)));
}
template <class T>
std::uint64_t to_word(T* p)
{
    if constexpr (std::is_base_of_v<snakehead::Object, std::remove_cv_t<T>>)
        return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(static_cast<const snakehead::Object*>(p)));
    else
        return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(p));
}

}  // namespace snakehead::vm::host

namespace snakehead::vm {
int resume(std::uint64_t gen, std::uint64_t* out);   // (vm.hpp)
// (vm.cpp) an object the glue made of a script class deriving from a host class (its link):
// the VM's from now on (its type the class's)
void adopt(snakehead::Object* o, const char* link);
// the method `name` of self's class (a script override of a host's virtual method), with
// self first, then args
std::uint64_t call_method(const snakehead::Object* self, const char* name, const std::uint64_t* args, std::uint32_t n);
// the script's fields of such an object, traced by their types
void trace_script_fields(snakehead::Tracer& t, const snakehead::Object* o);
// (vm.cpp) an int, a float, a bool or a str (kind 0 to 3) as the Any word an `X | None` of the
// VM is, and back (false: None)
std::uint64_t box_value(std::uint64_t w, int kind);
bool unbox_value(std::uint64_t any, int kind, std::uint64_t* out);
// (vm.cpp) a tuple of the image's type `type` (the word of its index, a native's argument) with
// these items' words; an item's word of one
std::uint64_t make_tuple(const std::uint64_t* items, std::uint32_t n, std::uint64_t type);
std::uint64_t tuple_item(std::uint64_t tuple, std::uint32_t i);
}

namespace snakehead::vm::host {

template <class T>
constexpr int optional_kind()
{
    if constexpr (std::is_same_v<T, double>)
        return 1;
    else if constexpr (std::is_same_v<T, bool>)
        return 2;
    else if constexpr (std::is_same_v<T, snakehead::str>)
        return 3;
    else
        return 0;
}

// An `X | None` of a value type, as generated code holds it (std::variant<T, std::monostate>,
// which snakehead::host_optional makes the host's std::optional): the VM's Any word.
template <class T>
std::variant<T, std::monostate> union_from_word(std::uint64_t w)
{
    std::uint64_t v = 0;
    if (!snakehead::vm::unbox_value(w, optional_kind<T>(), &v))
        return std::monostate{};
    if constexpr (std::is_integral_v<T> && !std::is_same_v<T, bool>)
        return fixed_from_word<T>(v);
    else
        return from_word<T>(v);
}
template <class T>
std::uint64_t to_word(const std::variant<T, std::monostate>& v)
{
    return v.index() == 0 ? snakehead::vm::box_value(to_word(std::get<0>(v)), optional_kind<T>()) : 0;
}


}  // namespace snakehead::vm::host

namespace snakehead::vm::host {

// A list of the VM's (of objects: snakehead::Object* each) as a list of T, a pointer type: a copy.
template <class T>
    requires std::is_pointer_v<T>
snakehead::list<T> list_from_word(std::uint64_t w)
{
    snakehead::list<T> out;
    const auto* l = reinterpret_cast<const snakehead::ListObject<snakehead::Object*>*>(static_cast<std::uintptr_t>(w));
    if (l == nullptr)
        return out;
    for (std::size_t i = 0; i < l->items.size(); i++)
        out.append(pointer_from_word<T>(static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(l->items[i]))));
    return out;
}

// A value of type T in word w: any of the conversions above, by T (a pointer: an object; None).
template <class T>
T value_of_word(std::uint64_t w)
{
    if constexpr (std::is_pointer_v<T>)
        return pointer_from_word<T>(w);
    else if constexpr (std::is_same_v<T, snakehead::NoneType>)
        return T{};
    else if constexpr (std::is_integral_v<T> && !std::is_same_v<T, bool>)
        return fixed_from_word<T>(w);
    else
        return from_word<T>(w);
}

// A tuple of the VM's as the host's std::pair or std::tuple (P), item by item, and back: made with
// the image's type the VM gives the native (its word)
template <class P>
P tuple_from_word(std::uint64_t w)
{
    return [&]<std::size_t... I>(std::index_sequence<I...>) {
        return P{value_of_word<std::tuple_element_t<I, P>>(snakehead::vm::tuple_item(w, I))...};
    }(std::make_index_sequence<std::tuple_size_v<P>>{});
}
template <class P>
std::uint64_t tuple_to_word(const P& v, std::uint64_t type)
{
    return [&]<std::size_t... I>(std::index_sequence<I...>) {
        const std::uint64_t items[] = {to_word(std::get<I>(v))...};
        return snakehead::vm::make_tuple(items, sizeof...(I), type);
    }(std::make_index_sequence<std::tuple_size_v<P>>{});
}

namespace detail {
template <class Y>
Y yield_of(snakehead::Iterator<Y>*);
}

// A generator of the program (a VM generator) as the host takes one: G, the runtime's
// snakehead::Generator<Y, S, R> (a Coroutine<T> too), which the host resumes with next(). Each
// next() resumes the VM's generator, which gives its next value (or, a coroutine, what it waits
// on), or ends (its result in `returned`); an exception pending at next() (a cancel) is thrown in
// where it is suspended, and one leaving it is pending when next() returns false. D is the final
// class, whose gc_type the collector reads; the VM's generator is closed by the collector once
// it and this object are dropped.
template <class D, class G>
struct VmGenerator : G {
    using Y = decltype(detail::yield_of(static_cast<G*>(nullptr)));

    snakehead::Object* gen = nullptr;

    void trace_fields(snakehead::Tracer& t) const
    {
        G::trace_fields(t);
        t.edge(gen);
    }

    bool next(Y& out) override
    {
        if (this->state < 0)
            return false;
        std::uint64_t w = 0;
        const int r = snakehead::vm::resume(to_word(gen), &w);
        if (r == 1) {
            this->state = 1;
            out = value_of_word<Y>(w);
            return true;
        }
        this->state = -1;
        using R = decltype(this->returned);
        if constexpr (!std::is_same_v<R, snakehead::NoneType>)
            if (r == 0)
                this->returned = value_of_word<R>(w);
        return false;
    }
};

// A coroutine of the program (an async def's generator in the VM) as the host takes one,
// snakehead::Coroutine<T> (C).
template <class C>
struct VmCoroutine final : VmGenerator<VmCoroutine<C>, C> {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;
};
template <class C>
const snakehead::GcType VmCoroutine<C>::gc_type = snakehead::heap_type<VmCoroutine<C>>();
template <class C>
const snakehead::Descriptor VmCoroutine<C>::descriptor = snakehead::describe<VmCoroutine<C>>("coroutine", "builtins");

// The host's coroutine of the VM's generator in word w.
template <class P>
    requires std::is_pointer_v<P>
P coroutine_from_word(std::uint64_t w)
{
    using C = std::remove_pointer_t<P>;
    auto* c = snakehead::make<VmCoroutine<C>>();
    c->gen = snakehead::shaded(reinterpret_cast<snakehead::Object*>(static_cast<std::uintptr_t>(w)));
    return c;
}

}  // namespace snakehead::vm::host
