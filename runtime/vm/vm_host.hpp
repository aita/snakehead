// SPDX-License-Identifier: MIT
// Host calls from the register VM (docs/design/microcontroller.md, 9.13): `snakehead run` writes,
// beside a program's image, the C++ glue of the host functions it calls (<image>.host.cpp), and
// shvm is built with it and the hosts' sources. The glue's natives take the VM's words and give
// one back, converting them to and from the types generated code passes the host, and call the
// host as generated code does (snakehead::host_call): the same conversions at the boundary, the
// same exceptions.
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
    // its descriptor, which the VM fills in when it loads the class: one the glue defines, so
    // that a driver's snakehead::is<T> (the entry module's class T) names it
    snakehead::Descriptor* bound = nullptr;
};
struct Entry {
    const char* name;   // "host:" and the host function's C++ name, as the image names it
    Native fn;
};

// The natives of a standard module over a C library (runtime/native/NAME_vm.cpp, linked into a shvm
// built with --native NAME), named "NAME:function": each table adds itself to the list before main().
struct Natives {
    const Entry* entries;   // ended by a null name
    Natives* next;
    explicit Natives(const Entry* e);
};
// An Any of the VM's (its word) as the runtime's, and back (vm.cpp).
snakehead::Any any_of_word(std::uint64_t w);
std::uint64_t word_of_any(const snakehead::Any& a);

// What a library of the VM's own (std_entry.hpp) made, a list or a dict of Anys in it too, which the VM holds otherwise: as the VM's, copied;
// and a value of the VM's that is none of these containers, for such a library
std::uint64_t word_of_tree(const snakehead::Any& a);
snakehead::Any any_of_plain(std::uint64_t w);

extern Natives* added_natives;   // vm.cpp
inline Natives::Natives(const Entry* e) : entries(e), next(added_natives) { added_natives = this; }

// What the executable is linked with beside the VM (linked.cpp, whose macros the build chooses);
// what it has not is null.
struct Linked {
    const Entry* natives = nullptr;   // the host glue's, up to one with no name
    // the standard library's functions of the system ("sys:" and the name; runtime/vm/system.py): not
    // on a microcontroller
    const Entry* system = nullptr;
    const Class* classes = nullptr;   // the host classes the program uses, so too
    // the program's image, where a host drives the executable (build(main=...))
    const std::uint8_t* (*program)(std::size_t* size) = nullptr;
    // build(runner=...): the host's function, which runs the body (it makes what the program reads
    // of the host first, as the C++ path's generated main hands it the entry)
    int (*runner)(void (*body)(), int argc, char** argv) = nullptr;
    // the bytes left on the C stack where it is called (runtime/mcu/freertos: the program task's);
    // null on a desktop, whose thread's stack outlasts the VM's frames
    std::size_t (*stack_left)() = nullptr;
};

}  // namespace snakehead::vm::host

namespace snakehead::vm {
extern const host::Linked linked;
}

namespace snakehead::vm::host {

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
std::uint64_t make_any_tuple(const std::uint64_t* items, std::uint32_t n);
// (vm.cpp) a container's items, walked (a list's elements; a typed dict's keys and raw values; a
// dict of other keys' and a set's as Anys), emptied, added to; a new one (what: 0 a list, 1 a
// dict of strs, 2 of ints, 3 of other keys, 4 a set; kind: the elements' or values' list kind,
// 0 Anys, 1 ints, 2 floats, 3 bools, 4 references); a list or dict the host made, the VM's type
// from now on
void each_item(std::uint64_t c, void (*f)(void* ctx, std::uint64_t k, std::uint64_t v), void* ctx);
void clear_items(std::uint64_t c);
void add_item(std::uint64_t c, std::uint64_t k, std::uint64_t v);
std::uint64_t new_items(int what, int kind);
void adopt_items(std::uint64_t c, int what, int kind);
// (vm.cpp) a function value of the program called with these arguments' words: its result's
// word (an exception leaving it stays pending)
std::uint64_t call_value_word(std::uint64_t fn, const std::uint64_t* args, std::uint32_t n);
// (vm.cpp) a script field of an object of the program, by name: its word, and a new one
std::uint64_t get_field(const snakehead::Object* o, const char* name);
void set_field(snakehead::Object* o, const char* name, std::uint64_t w);
// (vm.cpp) how many calls of the VM's functions wait
int frames_waiting();
// (vm.cpp) an object of the program's class `link`, its __init__ not run
std::uint64_t make_object(const char* link);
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

// -- containers and functions across the boundary (docs/design/microcontroller.md, 9.13) ----
//
// A list of ints, floats, bools or strs, and a dict of str or int keys whose values are ints,
// floats, strs or such lists, have the layout the host's snakehead::list<T> and
// snakehead::dict<K, V> have: they cross as themselves, and a change either side makes is the
// other's. The others (a dict of other keys or values, a set, a list of a host's objects) the
// VM holds otherwise (Anys, an object's header): they cross as a copy, which the glue writes
// back into the VM's container when the call returns (write_back), so that a change the host
// makes during the call is the script's too; one the host keeps past the call is its own.
// A Callable is the VM's function value, which the host calls through snakehead::fn.

// the image's type of a tuple type the glue names (a native's argument words: tuple_types)
template <class P>
inline std::uint64_t tuple_type_word = 0;

template <class T> struct is_list_t : std::false_type {};
template <class E> struct is_list_t<snakehead::list<E>> : std::true_type { using elem = E; };
template <class T> struct is_dict_t : std::false_type {};
template <class K, class V> struct is_dict_t<snakehead::dict<K, V>> : std::true_type { using key = K; using val = V; };
template <class T> struct is_set_t : std::false_type {};
template <class E> struct is_set_t<snakehead::set<E>> : std::true_type { using elem = E; };
template <class T> struct is_tuple_t : std::false_type {};
template <class... Ts> struct is_tuple_t<std::tuple<Ts...>> : std::true_type {};
template <class A, class B> struct is_tuple_t<std::pair<A, B>> : std::true_type {};
template <class T> struct is_variant_t : std::false_type {};
template <class T> struct is_variant_t<std::variant<T, std::monostate>> : std::true_type { using alt = T; };
template <class T> struct is_fn_t : std::false_type {};
template <class R, class... A> struct is_fn_t<snakehead::fn<R(A...)>> : std::true_type {};

// the VM's list kind of values of C++ type T (vm.cpp's K_W ... K_R)
template <class T>
constexpr int list_kind()
{
    if constexpr (std::is_same_v<T, bool>)
        return 3;
    else if constexpr (std::is_same_v<T, snakehead::Int> || std::is_integral_v<T>)
        return 1;
    else if constexpr (std::is_floating_point_v<T>)
        return 2;
    else if constexpr (is_variant_t<T>::value)
        return 0;
    else
        return 4;
}

template <class E>
constexpr bool list_shared = std::is_same_v<E, snakehead::Int> || std::is_same_v<E, double> || std::is_same_v<E, bool>
                             || std::is_same_v<E, snakehead::str>;
template <class V>
constexpr bool dict_value_shared()
{
    if constexpr (is_list_t<V>::value)
        return list_shared<typename is_list_t<V>::elem>;
    else
        return std::is_same_v<V, snakehead::Int> || std::is_same_v<V, double> || std::is_same_v<V, snakehead::str>;
}
// (a dict's entries hold the VM's values as 8-byte words: a value of another width, a str or a
// list on a 32-bit target, makes another layout, which crosses as a copy)
template <class K, class V>
constexpr bool dict_shared = (std::is_same_v<K, snakehead::str> || std::is_same_v<K, snakehead::Int>) && dict_value_shared<V>()
                             && sizeof(typename snakehead::detail::Table<K, V>::Entry)
                                    == sizeof(typename snakehead::detail::Table<K, std::uint64_t>::Entry)
                             && alignof(V) == alignof(std::uint64_t);
// the VM's dict of keys K: 1 of strs, 2 of ints (an int, a bool, a fixed-width int: its Int's
// word), 3 of other keys (Anys)
template <class K>
constexpr int dict_what()
{
    if constexpr (std::is_same_v<K, snakehead::str>)
        return 1;
    else if constexpr (std::is_same_v<K, snakehead::Int> || std::is_integral_v<K>)
        return 2;
    else
        return 3;
}

template <class T> T cross_from(std::uint64_t w);
template <class T> std::uint64_t cross_to(const T& v);
template <class T> T any_from(std::uint64_t w);
template <class T> std::uint64_t any_to(const T& v);

template <class F>
void each_word(std::uint64_t c, F f)
{
    snakehead::vm::each_item(c, [](void* ctx, std::uint64_t k, std::uint64_t v) { (*static_cast<F*>(ctx))(k, v); }, &f);
}

// a VM function value as the host calls it
template <class R, class... A>
struct VmFn {
    snakehead::Object* f;
    R operator()(A... a) const
    {
        const std::uint64_t args[sizeof...(A) + 1] = {cross_to(a)..., 0};
        const std::uint64_t r = snakehead::vm::call_value_word(to_word(f), args, sizeof...(A));
        if constexpr (!std::is_void_v<R>)
            return cross_from<R>(r);
        else
            (void)r;
    }
    void trace_fields(snakehead::Tracer& t) const { t.edge(f); }
};
template <class R, class... A>
snakehead::fn<R(A...)> fn_from(std::uint64_t w, snakehead::fn<R(A...)>*)
{
    if (w == 0)
        return nullptr;
    return snakehead::fn<R(A...)>(VmFn<R, A...>{pointer_from_word<snakehead::Object*>(w)});
}

// a container's word as the host's type, shared or copied
template <class T>
T cross_from(std::uint64_t w)
{
    if constexpr (is_list_t<T>::value) {
        using E = typename is_list_t<T>::elem;
        if constexpr (list_shared<E>)
            return T::of_object(reinterpret_cast<snakehead::ListObject<E>*>(static_cast<std::uintptr_t>(w)));
        else {
            T out;
            if (w != 0)
                each_word(w, [&](std::uint64_t k, std::uint64_t) { out.append(cross_from<E>(k)); });
            return out;
        }
    } else if constexpr (is_dict_t<T>::value) {
        using K = typename is_dict_t<T>::key;
        using V = typename is_dict_t<T>::val;
        if constexpr (dict_shared<K, V>)
            return T::of_object(reinterpret_cast<snakehead::DictObject<K, V>*>(static_cast<std::uintptr_t>(w)));
        else {
            T out;
            if (w != 0)
                each_word(w, [&](std::uint64_t k, std::uint64_t v) {
                    if constexpr (dict_what<K>() == 3)
                        out.set(any_from<K>(k), any_from<V>(v));
                    else
                        out.set(cross_from<K>(k), cross_from<V>(v));
                });
            return out;
        }
    } else if constexpr (is_set_t<T>::value) {
        using E = typename is_set_t<T>::elem;
        T out;
        if (w != 0)
            each_word(w, [&](std::uint64_t k, std::uint64_t) { out.add(any_from<E>(k)); });
        return out;
    } else if constexpr (is_fn_t<T>::value) {
        return fn_from(w, static_cast<T*>(nullptr));
    } else if constexpr (is_tuple_t<T>::value) {
        return tuple_from_word<T>(w);
    } else if constexpr (is_variant_t<T>::value) {
        return union_from_word<typename is_variant_t<T>::alt>(w);
    } else {
        return value_of_word<T>(w);
    }
}

// after the call: a copied container's contents written back into the VM's (its word w)
template <class T>
void write_back(std::uint64_t w, const T& v)
{
    if (w == 0)
        return;
    if constexpr (is_list_t<T>::value) {
        if constexpr (!list_shared<typename is_list_t<T>::elem>) {
            snakehead::vm::clear_items(w);
            for (const auto& x : v.object()->items)
                snakehead::vm::add_item(w, cross_to(x), 0);
        }
    } else if constexpr (is_dict_t<T>::value) {
        using K = typename is_dict_t<T>::key;
        using V = typename is_dict_t<T>::val;
        if constexpr (!dict_shared<K, V>) {
            snakehead::vm::clear_items(w);
            for (const auto& e : v.object()->table.entries)
                if (e.live) {
                    if constexpr (dict_what<K>() == 3)
                        snakehead::vm::add_item(w, any_to(e.key), any_to(e.value));
                    else
                        snakehead::vm::add_item(w, cross_to(e.key), cross_to(e.value));
                }
        }
    } else if constexpr (is_set_t<T>::value) {
        snakehead::vm::clear_items(w);
        for (const auto& e : v.object()->table.entries)
            if (e.live)
                snakehead::vm::add_item(w, any_to(e.key), 0);
    }
}

// the host's value as a word: a container shared (the VM's type from now on) or copied into a
// new one of the VM's
template <class T>
std::uint64_t cross_to(const T& v)
{
    if constexpr (is_list_t<T>::value) {
        using E = typename is_list_t<T>::elem;
        const std::uint64_t w = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(v.object()));
        if constexpr (list_shared<E>) {
            snakehead::vm::adopt_items(w, 0, list_kind<E>());
            return w;
        } else {
            const std::uint64_t out = snakehead::vm::new_items(0, list_kind<E>());
            write_back(out, v);
            return out;
        }
    } else if constexpr (is_dict_t<T>::value) {
        using K = typename is_dict_t<T>::key;
        using V = typename is_dict_t<T>::val;
        if constexpr (dict_shared<K, V>) {
            const std::uint64_t w = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(v.object()));
            snakehead::vm::adopt_items(w, dict_what<K>(), list_kind<V>());
            // (a list among its values the host made: the VM's type too)
            if constexpr (is_list_t<V>::value)
                for (const auto& e : v.object()->table.entries)
                    if (e.live)
                        (void)cross_to(e.value);
            return w;
        } else {
            const std::uint64_t out = snakehead::vm::new_items(dict_what<K>(), dict_what<K>() == 3 ? 0 : list_kind<V>());
            write_back(out, v);
            return out;
        }
    } else if constexpr (is_set_t<T>::value) {
        const std::uint64_t out = snakehead::vm::new_items(4, 0);
        write_back(out, v);
        return out;
    } else if constexpr (is_tuple_t<T>::value) {
        return tuple_to_word(v, tuple_type_word<T>);
    } else {
        return to_word(v);
    }
}

// a value as an Any word (a dict's of other keys, a set's), and back
template <class T>
T any_from(std::uint64_t w)
{
    if constexpr (std::is_same_v<T, bool>) {
        std::uint64_t v = 0;
        snakehead::vm::unbox_value(w, 2, &v);
        return v != 0 && from_word<bool>(v);
    } else if constexpr (std::is_same_v<T, snakehead::Int> || (std::is_integral_v<T> && !std::is_same_v<T, bool>)) {
        std::uint64_t v = 0;
        snakehead::vm::unbox_value(w, 0, &v);
        return value_of_word<T>(v);
    } else if constexpr (std::is_floating_point_v<T>) {
        std::uint64_t v = 0;
        snakehead::vm::unbox_value(w, 1, &v);
        return value_of_word<T>(v);
    } else if constexpr (is_variant_t<T>::value) {
        return union_from_word<typename is_variant_t<T>::alt>(w);
    } else if constexpr (is_tuple_t<T>::value) {
        // (a tuple in an Any: a tuple of Anys)
        return [&]<std::size_t... I>(std::index_sequence<I...>) {
            return T{any_from<std::tuple_element_t<I, T>>(snakehead::vm::tuple_item(w, I))...};
        }(std::make_index_sequence<std::tuple_size_v<T>>{});
    } else {
        return cross_from<T>(w);   // (an object: its word is the Any)
    }
}
template <class T>
std::uint64_t any_to(const T& v)
{
    if constexpr (std::is_same_v<T, bool>)
        return snakehead::vm::box_value(to_word(v), 2);
    else if constexpr (std::is_same_v<T, snakehead::Int> || (std::is_integral_v<T> && !std::is_same_v<T, bool>))
        return snakehead::vm::box_value(to_word(v), 0);
    else if constexpr (std::is_floating_point_v<T>)
        return snakehead::vm::box_value(to_word(v), 1);
    else if constexpr (is_variant_t<T>::value)
        return to_word(v);
    else if constexpr (is_tuple_t<T>::value)
        return [&]<std::size_t... I>(std::index_sequence<I...>) {
            const std::uint64_t items[] = {any_to(std::get<I>(v))...};
            return snakehead::vm::make_any_tuple(items, sizeof...(I));
        }(std::make_index_sequence<std::tuple_size_v<T>>{});
    else
        return cross_to(v);
}

// A script field of a class of the program as a driver reads and writes it: a member of the
// entry module's class O (its I-th field, O::snk_field_name(I)), which reads the VM's object
// that holds it. O's own storage is never read: only this member's address, from which O's
// object is found (O::snk_field_offset(I)).
template <class O, class T, int I>
struct Field {
    char cell_;
    snakehead::Object* owner() const
    {
        const O* o = reinterpret_cast<const O*>(reinterpret_cast<const char*>(this) - O::snk_field_offset(I));
        return const_cast<snakehead::Object*>(static_cast<const snakehead::Object*>(o));
    }
    T get() const { return cross_from<T>(snakehead::vm::get_field(owner(), O::snk_field_name(I))); }
    operator T() const { return get(); }
    T operator->() const
        requires std::is_pointer_v<T>
    {
        return get();
    }
    Field& operator=(const T& v)
    {
        snakehead::vm::set_field(owner(), O::snk_field_name(I), cross_to(v));
        return *this;
    }
    Field(const Field&) = delete;
};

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
