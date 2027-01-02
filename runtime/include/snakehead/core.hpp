// SPDX-License-Identifier: MIT
// Snakehead runtime, core: errors, snakehead::Int, objects, exceptions (exceptions.hpp), and the
// guards (try_, try_finally, with_) and host entries (guarded_call, guarded_loop).
//
// The heap and the collector are snakehead::gc's (snakehead/gc/gc.hpp): this runtime adds what
// Snakehead needs on top of them (make<T>, Handle<T>, the descriptor's names and ancestors,
// faults for what the collector reports as a status).
//
// The CPython-derived float and slice code (with its notice) is int.hpp's and core.cpp's.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <array>
#include <atomic>
#include <bit>
#include <concepts>
#include <cmath>
#include <compare>
#include <csetjmp>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <initializer_list>
#include <iterator>
#include <new>
#include <string>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
// The collector, plain C++ on the standard library (as the module snakehead, snakehead.cppm includes it
// in its global module fragment: it is not attached to the module). Its debug checks are on
// with Snakehead's.
#if defined(SNAKEHEAD_DEBUG) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_DEBUG 1
#endif
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/core/bigint.hpp"   // the core's (int.hpp)
#include "snakehead/core/hash.hpp"   // (builtins.hpp)
#include "snakehead/kinds.hpp"
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
#include "snakehead/gc/shared.hpp"
#endif
#endif

// The runtime can also be used as the C++ module `snakehead` (runtime/modules/
// snakehead.cppm), which includes these headers with SNAKEHEAD_EXPORT set to `export`.
#ifndef SNAKEHEAD_EXPORT
#define SNAKEHEAD_EXPORT
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#define SNAKEHEAD_COLD __declspec(noinline)
#define SNAKEHEAD_NOINLINE __declspec(noinline)
#define SNAKEHEAD_INLINE __forceinline
#define SNK_EMPTY_MEMBER [[msvc::no_unique_address]]   // (a member of an empty type takes no room)
#else
#define SNAKEHEAD_COLD [[gnu::cold]] [[gnu::noinline]]
#define SNAKEHEAD_NOINLINE [[gnu::noinline]]
#define SNAKEHEAD_INLINE __attribute__((always_inline)) inline
#if defined(_MSC_VER)   // (clang for Windows: it ignores the standard one, with a warning)
#define SNK_EMPTY_MEMBER [[msvc::no_unique_address]]
#else
#define SNK_EMPTY_MEMBER [[no_unique_address]]
#endif
#endif

// `inline` is written out on every function defined inside a class here that is not a template's.
// As the module `snakehead` these headers are a module interface, where a function defined in its
// class is not implicitly inline (C++20, [dcl.inline]); and clang 18 does not take `constexpr`
// as inline there either. A function without it is one definition in the runtime's object, and
// every use in generated code a call: snakehead::Int's constructor and value() were, which made
// integer code 3 to 5 times slower with clang 18.
// tests/runtime_test.py checks that the interface's object defines no function.

// The runtime's core is split by concern: errors.hpp (fatal errors, the guards, the host entries),
// int.hpp (snakehead::Int and its arithmetic) and generators.hpp (generators and coroutines).
// Everything stays in namespace snakehead, and including core.hpp gives all of it. The order
// matters: errors.hpp first (interrupt.hpp, the safe points, right after it), int.hpp after it (it raises), exceptions.hpp after the objects, and
// generators.hpp last (it raises the exception classes).
#include "snakehead/errors.hpp"
#include "snakehead/interrupt.hpp"
#include "snakehead/int.hpp"
#include "snakehead/lock.hpp"

// None and Optional[T] as generated code writes them (docs/design/readable-cpp.md).
SNAKEHEAD_EXPORT namespace snakehead {
// T | None, as one type for each T, whether T is written out or a type parameter's argument: a pointer is None where it
// is null; a type that holds None already (a union with None, None itself, Any) stays as it is, and a union gains None as
// its last member; any other is a std::variant with std::monostate. (fn, Any: beside those classes.)
template <class T>
inline constexpr bool is_variant_v = false;
template <class... Ts>
inline constexpr bool is_variant_v<std::variant<Ts...>> = true;
namespace detail {
template <class T>
struct or_none {
    using type = std::variant<T, std::monostate>;
};
template <class T>
struct or_none<T*> {
    using type = T*;
};
template <class... Ts>
struct or_none<std::variant<Ts...>> {
    using type = std::conditional_t<(std::is_same_v<Ts, std::monostate> || ...), std::variant<Ts...>,
                                    std::variant<Ts..., std::monostate>>;
};
template <class T>
inline constexpr bool none_is_null = std::is_pointer_v<T>;   // None of such a type is a null reference (and a fn's)
}  // namespace detail
template <class T>
using Optional = typename detail::or_none<T>::type;
// Optional<T>{some, x} holds x, made in place; Optional<T>{nothing} is None.
inline constexpr std::in_place_index_t<0> some{};
inline constexpr std::in_place_index_t<1> nothing{};

// None: compared with a pointer, a field that holds one and a union, and given where a pointer is expected.
struct none_t {
    template <class T>
    SNAKEHEAD_INLINE constexpr operator T*() const noexcept
    {
        return nullptr;
    }
};
inline constexpr none_t none{};
SNAKEHEAD_INLINE constexpr bool operator==(std::nullptr_t, none_t) noexcept { return true; }
template <class T>
SNAKEHEAD_INLINE constexpr bool operator==(T* p, none_t) noexcept
{
    return p == nullptr;
}
template <class T>
SNAKEHEAD_INLINE bool operator==(const snakehead::gc::Ref<T>& p, none_t) noexcept
{
    return p == nullptr;
}
template <class... Ts>
SNAKEHEAD_INLINE constexpr bool operator==(const std::variant<Ts...>& v, none_t) noexcept
{
    return std::holds_alternative<std::monostate>(v);
}

// *x: the value of an Optional that holds one (a test before it says so).
template <class T>
SNAKEHEAD_INLINE constexpr T& operator*(std::variant<T, std::monostate>& v) noexcept
{
    return *std::get_if<0>(&v);
}
template <class T>
SNAKEHEAD_INLINE constexpr const T& operator*(const std::variant<T, std::monostate>& v) noexcept
{
    return *std::get_if<0>(&v);
}
}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead {

// An argument of a call on a continuation line of its statement (a Lined operand, docs/build.md
// "Continuation lines in the source map"), as itself: a value bound to the reference here
// before the call's parameter is made from it. GCC (13, 14) records an inlined call whose class
// result initializes a parameter directly at the line where the enclosing call starts, so a
// fault in the operand would be reported there; bound to a reference, it keeps its own line.
// The cost is a move into the parameter where the value would have been built in it.
template <class T> SNAKEHEAD_INLINE constexpr T&& line_arg(T&& v) noexcept { return static_cast<T&&>(v); }

// -- objects -----------------------------------------------------------------------------

// A type id (COMPILER.md, "Runtime type information"): FNV-1a (64 bits) of the type's fully
// qualified Python name, `module.name` ("__main__.Shape", "builtins.int"). Stable across
// builds and processes; the compiler checks that no two types of a program share one.
constexpr std::uint64_t type_id_step(std::uint64_t h, const char* s)
{
    for (; *s != '\0'; ++s)
        h = (h ^ static_cast<unsigned char>(*s)) * 0x100000001b3ull;
    return h;
}
constexpr std::uint64_t type_id(const char* module, const char* name)
{
    return type_id_step((type_id_step(0xcbf29ce484222325ull, module) ^ static_cast<unsigned char>('.')) * 0x100000001b3ull, name);
}

class Any;
struct TypeTable;   // a type's members by name (reflection, step 1b: null until then)

// What kind of value a type's values are: what isinstance(v, list) of an Any and
// reflection read from a descriptor. Class is a heap class (a generated, host or runtime one);
// Value a value struct (a frozen value dataclass, a value NamedTuple); Fixed a fixed-width type.
enum class Kind : std::uint8_t {
    None, Bool, Int, Float, Str, Fixed, Enum, Class, Value, List, Dict, Set, Tuple, Type, Function, Any
};

// A descriptor's flags. Unset is the answer that is never wrong: reflection faults on a
// question only a set flag would let it answer.
struct DescFlags {
    // the member table lists every non-dunder attribute CPython would find on its instances
    static constexpr std::uint16_t closed = 1 << 0;
    // a host or engine class, or one deriving from one
    static constexpr std::uint16_t host = 1 << 1;
    // every field is assigned before self can be seen
    static constexpr std::uint16_t complete = 1 << 2;
    // a function value of dynamic code (snakehead::dyn::FuncObj, dynamic.hpp)
    static constexpr std::uint16_t dyn_function = 1 << 3;
    // an iterator of dynamic code (snakehead::dyn::DynIterator, dynamic.hpp)
    static constexpr std::uint16_t dyn_iterator = 1 << 4;
    // a type form that is no class (list[int], int | None, typing.ClassVar[int]): typing's
    // get_type_hints gives it; its name is its repr as CPython prints it
    static constexpr std::uint16_t type_form = 1 << 5;
    // == of its objects is `is`: neither the class nor one above it has an __eq__ or an __ne__, written,
    // generated or stored by the program
    static constexpr std::uint16_t identity_eq = 1 << 6;
    // a value that is made again at each read, so that two objects may be one to `is` (C.m of dynamic code)
    static constexpr std::uint16_t read_again = 1 << 7;
};

// Every heap object derives from Object: the collector's header (its type: snakehead::gc::Object), in
// namespace snakehead, so that a call in generated code finds the runtime's functions for a heap
// class by argument-dependent lookup.
struct Object : snakehead::gc::Object {
    using snakehead::gc::Object::Object;
};

#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
// A container's object (a list, a dict, a set, a bytearray): with the word of its own lock right after its header,
// where an operation finds it with no look at its page (snakehead::gc::Type::own_lock).
struct ContainerObject : Object {
    mutable std::atomic<detail::LockWord> lock_word{0};
    mutable std::atomic<detail::LockWord> lock_note{0};   // (who used it last, and how often in a row: lock.hpp, "Lent")
};
namespace detail {
// The container of a table, its first member (DictObject, SetObject): what a table's operations lock.
template <class T>
    requires requires { typename T::in_container; }
SNAKEHEAD_INLINE const ContainerObject* container_of(const T* table) noexcept
{
    return reinterpret_cast<const ContainerObject*>(reinterpret_cast<const char*>(table) - sizeof(ContainerObject));
}
}  // namespace detail
#else
using ContainerObject = Object;
#endif

// The tracer a trace function marks with, and the functions a descriptor names: a trace
// function, which the collector calls, and a finalizer.
using Tracer = snakehead::gc::Tracer;
using GcType = snakehead::gc::Type;   // what the collector knows of a type (a heap class's gc_type)
using TraceFn = snakehead::gc::TraceFn;
using FinalizeFn = void (*)(Object*) noexcept;

// Snakehead's runtime type information about a type (C++ RTTI is off, SPEC.md 6): its names, its
// id, and its ancestors as a display, so that a subtype test is two comparisons (is_subtype).
// The collector does not read it: a heap type's descriptor sits behind its snakehead::gc::Type's
// extension pointer, which is what makes the type visible to script code (an object of a type
// whose extension pointer is null is one script code never receives). The two are linked both
// ways: a heap class has `static const snakehead::GcType gc_type` (size, trace, finalizer, rescan;
// extension: &descriptor), which an object's header points to, and `static const
// snakehead::Descriptor descriptor` (type: &gc_type), which isinstance(), type(x) and an Any's tag
// use. The descriptors of what is no heap object (int, None, a value struct) have no type. The
// type id is the descriptor's: Snakehead leaves the GcType's own id at 0.
//
// An aggregate, built from the fields in this order (generated code writes them positionally);
// those after `base` have defaults, so a descriptor of a root type may leave them out (its
// module then reads as unknown, its id as 0, its kind as Class). A type with a base must give
// its depth and display: snakehead::describe<T, Ancestors...> does for a host class, the compiler
// for a generated one. Every descriptor is a constant (no initialization at run time): those of
// value structs and Enums too, which the compiler generates (N10).
struct Descriptor {
    const char* name;   // as an uncaught exception of it is reported ("inventory.StockError")
    const Descriptor* base;
    const snakehead::gc::Type* type = nullptr;   // the collector's type of its objects (null: no heap type)
    const char* module = nullptr;   // __module__: "__main__", "inventory", "builtins"
    std::uint64_t id = 0;           // type_id(module, __name__): a protocol table's key
    Kind kind = Kind::Class;        // an Enum's prints as <enum 'Color'>, as CPython prints it
    std::uint16_t flags = 0;        // DescFlags
    // where the snakehead::Object part sits in the C++ object: after the vtable pointer in a class
    // with virtual functions (detail::object_offset<T>), 0 otherwise and for what is no object
    std::uint32_t object_offset = 0;
    std::uint32_t depth = 0;        // the number of its ancestors (0: a root)
    // its ancestors, root first: display[i] is the one of depth i, for i < depth
    const Descriptor* const* display = nullptr;
    const TypeTable* members = nullptr;   // its members by name (step 1b; null: none yet)
    // of a NamedTuple class: an object's fields as a tuple of Anys, boxed (any.hpp); null for any other
    Any (*tuple_items)(const Object* o) = nullptr;
};

namespace detail {
// An object reached script code whose type script code cannot see (its snakehead::gc::Type's
// extension pointer is null: an engine type no binding exposes), or whose descriptor names
// another type: stops the program (debug builds check it in descriptor_of).
[[noreturn]] SNAKEHEAD_COLD void unseen_type(const snakehead::gc::Type* t);
// The id of the type that a list of dynamic code has while typed code holds a copy of it (dynamic.hpp, lend)
inline constexpr std::uint64_t lent_type = 0x6c656e74;
// ... and of the type that copy has, whose changes dynamic code asks about first (dynamic.hpp, own_list)
inline constexpr std::uint64_t copy_type = 0x636f7079;
// ... and of the type that a list of Anys has whose items are a typed list's by now (list.hpp, went_type)
inline constexpr std::uint64_t went_type_id = 0x77656e74;
// ... and of the VM's own types of a list or a dict that another function traces (runtime/vm/vm.cpp)
inline constexpr std::uint64_t variant_type = 0x76617269;
// ... and of the box of a value class's value in an Any, a copy each time (any.hpp, ValueBox)
inline constexpr std::uint64_t value_type = 0x76616c75;
// Whether d is the descriptor of the objects of the collector's type t: it names t, or is the one of all closures
// (function_descriptor), each of which has a type of its own, for its size and its trace.
SNAKEHEAD_INLINE constexpr bool describes(const Descriptor* d, const snakehead::gc::Type* t)
{
    return d->type == t || (d->type == nullptr && d->kind == Kind::Function);
}
constexpr snakehead::gc::Type with_id(snakehead::gc::Type t, std::uint64_t id) { return t.id = id, t; }
}  // namespace detail

// The descriptor of an object: behind its type's extension pointer. Every RTTI read of an
// object (isinstance(), type(x), boxing into Any, a fault's message) goes through it, so it is
// where debug builds check that script code may see the object.
SNAKEHEAD_INLINE const Descriptor* descriptor_of(const Object* o)
{
    const snakehead::gc::Type* t = o->type;
    const auto* d = static_cast<const Descriptor*>(t->extension);
#if defined(SNAKEHEAD_DEBUG)
#if defined(SNAKEHEAD_VM_BORDER)
    if (t->id == detail::variant_type)
        return d;
#endif
    if (d == nullptr || (!detail::describes(d, t) && t->id != detail::lent_type && t->id != detail::copy_type && t->id != detail::went_type_id)) [[unlikely]]
        detail::unseen_type(t);
#endif
    return d;
}

// The collector's finalizer of a type whose objects own something outside the heap: F, which
// takes a snakehead::Object (a host class's finalize). snakehead::heap_type<T, F> names it.
template <FinalizeFn F>
void finalize_with(snakehead::gc::Object* o) noexcept
{
    F(static_cast<Object*>(o));
}

// The display of a type whose ancestors are A..., root first: what a descriptor's `display`
// points to (snakehead::ancestors<Base, Mid>).
template <class... A>
inline constexpr const Descriptor* ancestors[] = {&A::descriptor...};

namespace detail {
// A descriptor names a base but has no display (written without describe<T, Ancestors...>):
// stops the program (debug builds check it in is_subtype).
[[noreturn]] SNAKEHEAD_COLD void descriptor_without_display(const Descriptor* d);
}  // namespace detail

// Whether type d is c or derives from it: constant time, through d's display.
SNAKEHEAD_INLINE bool is_subtype(const Descriptor* d, const Descriptor* c)
{
#if defined(SNAKEHEAD_DEBUG)
    if (d->base != nullptr && d->depth == 0) [[unlikely]]
        detail::descriptor_without_display(d);
#endif
    return d == c || (c->depth < d->depth && d->display[c->depth] == c);
}

// __name__ of a type: the last part of its name.
constexpr const char* type_short_name(const Descriptor* d)
{
    const char* n = d->name;
    for (const char* p = d->name; *p != '\0'; ++p)
        if (*p == '.')
            n = p + 1;
    return n;
}
// __qualname__ of a type: its name after the module's, `A.B` for a class defined inside another.
constexpr const char* type_qual_name(const Descriptor* d)
{
    const char* const m = d->module;
    if (m == nullptr)
        return type_short_name(d);
    if (d->kind == Kind::Enum || (m[0] == '_' && std::string_view(m) == "__main__"))   // (no module before it)
        return d->name;
    std::size_t i = 0;
    while (m[i] != '\0' && d->name[i] == m[i])
        ++i;
    return m[i] == '\0' && d->name[i] == '.' ? d->name + i + 1 : type_short_name(d);
}
inline const char* type_qual_name(const snakehead::gc::Type* t) { return type_qual_name(static_cast<const Descriptor*>(t->extension)); }
// of an object's type, as its header holds it (`type` in a generated method): its descriptor's
inline const char* type_short_name(const snakehead::gc::Type* t) { return type_short_name(static_cast<const Descriptor*>(t->extension)); }
// The tag of a dataclass's second constructor, which only sets its fields: the one a dataclass
// deriving from it calls for its base (whose own constructor would run __post_init__ too early).
struct fields_init_t {
    explicit fields_init_t() = default;
};
inline constexpr fields_init_t fields_init{};


namespace detail {
// For host_call, which compares what was allocated before and after (allocation_mark): the collector's own count of
// cells says it (State::made); the mini collector keeps none.
SNAKEHEAD_INLINE void count_allocation()
{
#if defined(SNAKEHEAD_GC_MINI)
    ctx().allocations += 1;
#endif
}
}  // namespace detail

// A zeroed cell of the heap (specification 5.2 A1), counted (host_call compares the count).
// Inline: for make<T> the size is a constant, so the collector's fast path chooses the class at
// compile time.
SNAKEHEAD_INLINE void* allocate(snakehead::gc::Heap& heap, std::size_t bytes)
{
    void* p;
    const snakehead::gc::Status status = snakehead::gc::allocate(heap, bytes, &p);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    detail::count_allocation();
    return p;
}
// ... of which `size` bytes after the first `from` are not cleared: the caller writes all of them at once
SNAKEHEAD_INLINE void* allocate_text(std::size_t bytes, std::size_t from, std::size_t size)
{
    void* p;
    const snakehead::gc::Status status = snakehead::gc::allocate_text(snakehead::gc::current_heap(), bytes, from, size, &p);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    detail::count_allocation();
    return p;
}
// (on the current heap: a caller making an object reaches it once and passes it on)
SNAKEHEAD_INLINE void* allocate(std::size_t bytes) { return allocate(snakehead::gc::current_heap(), bytes); }
// The same with only its first `head` bytes zeroed: for text and elements, which the caller writes after them.
SNAKEHEAD_INLINE void* allocate_headed(std::size_t bytes, std::size_t head)
{
    void* p;
    const snakehead::gc::Status status = snakehead::gc::allocate<false>(snakehead::gc::current_heap(), bytes, &p, head);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    detail::count_allocation();
    return p;
}

namespace detail {

// Where a T keeps its Object part: after the vtable pointer when T has virtual functions
// (Object itself has none), at the start otherwise. The collector checks that no other layout
// occurs, and make<T> that the constructed object agrees. After the vtable pointer means at
// the Object part's alignment (snakehead::gc::header_after_vtable: 8 on 32-bit targets too),
// which holds only while no class of T is more aligned than Object: what the assertion keeps.
template <class T>
inline constexpr std::size_t object_offset = [] {
    // (16: field_align, on 64-bit targets, where a cell is 16-aligned and the header after a vtable pointer at 8 all the same)
    static_assert(alignof(T) == alignof(Object) || (sizeof(void*) == 8 && alignof(T) == 16),
                  "a heap class's fields are at most 8-aligned, as its Object part is (snakehead::gc::Object)");
    return std::is_polymorphic_v<T> ? snakehead::gc::header_after_vtable : std::size_t{0};
}();

}  // namespace detail

// Where a T keeps its Object part, as its descriptor's object_offset holds it (generated
// descriptors write snakehead::object_offset_of<C>).
template <class T>
inline constexpr std::uint32_t object_offset_of = static_cast<std::uint32_t>(detail::object_offset<T>);

namespace detail {

// The descriptor of one of the runtime's own heap types (a list's storage, an iterator, a
// function object): its name, its collector type, its kind and where its Object part sits.
template <class T>
constexpr Descriptor runtime_descriptor(const char* name, Kind kind = Kind::Class)
{
    return Descriptor{name, nullptr, &T::gc_type, nullptr, 0, kind, 0, object_offset_of<T>};
}

#if defined(SNAKEHEAD_GC_STRESS)
// The stress mode's programs are compiled with -ftrivial-auto-var-init=pattern, which fills a local
// declared without a value with one byte (clang 0xAA, GCC 0xFE), and an object's storage is filled with
// it here: a reference made of it was never given a value, which the collector must not follow. (An
// object's part may lie a few words into the object, hence the range.)
#if defined(__clang__)
inline constexpr unsigned char unset_byte = 0xAA;
#else
inline constexpr unsigned char unset_byte = 0xFE;
#endif
inline bool is_unset(const void* p) noexcept
{
    return reinterpret_cast<std::uintptr_t>(p) - ~std::uintptr_t{0} / 0xFF * unset_byte < 4096;
}
inline void fill_unset(void* p, std::size_t bytes) noexcept
{
    std::memset(p, unset_byte, bytes);
    asm volatile("" : : "r"(p) : "memory");   // (GCC drops it otherwise: stack<T>::make)
}
[[noreturn]] void unset_member(const char* type) noexcept;   // core.cpp
// The fields of an object just constructed: a member that is a reference must have a value by now.
inline void refuse_unset_members(const Object* o, const snakehead::gc::Type& type, const char* name) noexcept
{
    if (type.trace == nullptr)
        return;
    Tracer t(+[](const gc::Object* x, void* data) noexcept {
        if (is_unset(x))
            unset_member(static_cast<const char*>(data));
    }, const_cast<char*>(name));
    type.trace(const_cast<Object*>(o), t);
}
#endif

// A zeroed cell for a T with its type written in, before any constructor runs (5.2 A1): the
// Object part T's construction will make.
template <class T>
SNAKEHEAD_INLINE Object* typed_cell(void* p)
{
    const snakehead::gc::Type* d = &T::gc_type;
    char* at = static_cast<char*>(p) + object_offset<T>;
    std::memcpy(at, &d, sizeof d);
    return reinterpret_cast<Object*>(at);
}

// Builds a T in the cell typed_cell prepared: Object's constructor takes the type from the
// collector (snakehead::gc::constructing()); the outer value is restored after, since a base class's
// constructor argument may have made another object before T's Object part was built.
template <class T, class... Args>
SNAKEHEAD_INLINE T* construct_typed(snakehead::gc::Heap& heap, void* p, Args&&... args)
{
    const snakehead::gc::Type* outer = snakehead::gc::constructing(heap);
    snakehead::gc::set_constructing(heap, &T::gc_type);
#if defined(SNAKEHEAD_POISON_FRAMES) || defined(SNAKEHEAD_GC_STRESS)
    // (tests only, see stack<T>::make) default-initialised, not value-initialised, which would
    // zero what the frame's ones are there to show: GCC (-flifetime-dse) keeps no zeroing past
    // the constructor of a base class
    T* o;
    if constexpr (sizeof...(Args) == 0)
        o = ::new (p) T;
    else
        o = ::new (p) T(std::forward<Args>(args)...);
#else
    T* o = ::new (p) T(std::forward<Args>(args)...);
#endif
    snakehead::gc::set_constructing(heap, outer);
    return o;
}
template <class T, class... Args>
SNAKEHEAD_INLINE T* construct_typed(void* p, Args&&... args)
{
    return construct_typed<T>(snakehead::gc::current_heap(), p, std::forward<Args>(args)...);
}

// The collector records a new object (rescans, finalizers, grey during a mark): a failure is
// the program's end (gc_failed).
SNAKEHEAD_INLINE void adopt(snakehead::gc::Heap& heap, void* p, Object* o)
{
    const snakehead::gc::Status status = snakehead::gc::adopt(heap, p, o);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
}
SNAKEHEAD_INLINE void adopt(void* p, Object* o) { adopt(snakehead::gc::current_heap(), p, o); }

// A zeroed cell with its type written in (Offset: detail::object_offset) and adopted, on the current heap (heap):
// all of make<T> that does not depend on T but by its size, in one function for all the types of a size,
// where each type had some 600 bytes of it. (The mini collector's takes the size as it runs: core.cpp.)
#if defined(SNAKEHEAD_GC_MINI)
void* new_cell_of(snakehead::gc::Heap& heap, const GcType* type, std::size_t bytes, std::size_t offset);
template <std::size_t Bytes, std::size_t Offset>
SNAKEHEAD_INLINE void* new_cell(snakehead::gc::Heap& heap, const GcType* type)
{
    return new_cell_of(heap, type, Bytes, Offset);
}
#else
template <std::size_t Bytes, std::size_t Offset>
SNAKEHEAD_NOINLINE void* new_cell(snakehead::gc::Heap& heap, const GcType* type)
{
    void* p = allocate(heap, Bytes);
    char* at = static_cast<char*>(p) + Offset;
    std::memcpy(at, &type, sizeof type);
    adopt(heap, p, reinterpret_cast<Object*>(at));
    return p;
}
#endif
template <class T>
SNAKEHEAD_INLINE void* new_cell_for(snakehead::gc::Heap& heap)
{
    return new_cell<sizeof(T), object_offset<T>>(heap, &T::gc_type);
}

// A class whose constructor writes every member, the type too, and makes no other object (a closure's FnImpl):
// nothing of its cell or its storage has to be zeroed for it, nor its type handed over (construct_typed).
template <class T>
concept made_whole = requires { requires T::made_whole; };

}  // namespace detail


namespace detail {

// A class whose __init__ runs as the member init_ (two-phase construction, specification 4.2):
// every script class with an __init__, its own, inherited or generated.
template <class T>
concept has_init = requires { &T::init_; };

}  // namespace detail

// An object of a class with an __init__, allocated but not initialised yet: what make<T>()
// gives for such a class. Only snakehead::init takes it, which runs the __init__ and gives the T*,
// so host code cannot use an object whose __init__ never ran (snakehead::make<T>() alone does not
// convert to a T*).
template <class T>
struct unbuilt {
    T* object;
};

// A generic class's type arguments as a value: a generic method of a class whose type
// parameters are all constrained (`class Box[T: (int, float)]` with `def bump[U]`) is an
// overload per combination of the class's, and the method passes type_args<T>{} to pick its
// class's.
template <class... Ts>
struct type_args {};

#if defined(SNAKEHEAD_MCU)
namespace detail {
// An exception class with no field of its own differs from BaseException by its type alone: all of
// them are made by one function (errors.cpp), where a make<T>() of each is 150 bytes of code. (The
// conditional makes BaseException, which is not complete here, wait for T.)
template <class T>
concept plain_exception = std::is_base_of_v<BaseException, T> && !has_init<T>
                          && sizeof(T) == sizeof(std::conditional_t<(sizeof(T) > 0), BaseException, T>);
SNAKEHEAD_COLD BaseException* make_plain_exception(const GcType* type);
}  // namespace detail
#endif

// `T(args...)` on the script heap; for a class with an __init__ (detail::has_init), the object
// before it runs, which snakehead::init(snakehead::make<T>(), args...) then initialises.
//
// The object is complete for the collector before its constructor runs (specification 5.2
// A1): a zeroed cell with its type, recorded for rescans and finalizers and born grey during a
// mark. A fault inside the constructor leaves it so; unreached, the next collection finalizes
// and frees it like any other object.
//
// The collector sees the zeroed cell only because adopt() may call out-of-line code with it, so
// the cell has escaped before placement new and the compiler keeps the zeroing; C++ itself
// gives the storage no value once a constructor starts (stack<T>::make).
// So every member the program or the collector reads zeroes itself: the set and order words,
// and every field of a script class (its own initializer, {}).
//
// make_in_place is the common case of a class whose construction only writes its fields' first values: they are
// the zeroing, once, and the type is written last; nothing is called, so the function needs no frame of its own.
// (Not where the tests fill cells with a pattern, nor where another thread may read the type.)
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_GC_DEBUG) && !defined(SNAKEHEAD_POISON_FRAMES) \
    && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY)
#define SNAKEHEAD_MAKE_IN_PLACE 1
namespace detail {
// In a large program (SNAKEHEAD_SHARED_CELLS: Build.shares_cells) what is the same for every type is out of line (core.cpp):
// written out at each place that makes an object it is 200 bytes, and was a quarter of the code. A small one has
// it inline, which is some 3% faster.
// A cell for an object of `bytes` bytes, whose type its maker writes: what it holds is not zeroed.
SNAKEHEAD_NOINLINE void* cell_in_place(std::size_t bytes, const GcType* type);
// A zeroed cell with its type written `offset` bytes into it, known to the collector (typed_cell and adopt).
SNAKEHEAD_NOINLINE void* object_cell(std::size_t bytes, const GcType* type, std::size_t offset);
template <class T>
concept made_plainly = requires { requires T::made_plainly; };
template <class T>
concept in_place = (has_init<T> || made_plainly<T>) && sizeof(T) <= snakehead::gc::small_max && !std::is_polymorphic_v<T>;
template <class T>
SNAKEHEAD_INLINE T* write_first_values(void* p)
{
    T* o = ::new (p) T();
    snakehead::gc::replace_type(o->type, &T::gc_type);
    return o;
}
// A cell of `bytes` for an object of the runtime's that the caller builds at once, whole, with its type: null where
// it takes the long way (a large one, a full page, a mark under way that has to be told).
SNAKEHEAD_INLINE void* cell_in_place(std::size_t bytes)
{
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    if (bytes > snakehead::gc::small_max || snakehead::gc::detail::logs_new(heap.state)) [[unlikely]]
        return nullptr;
    return snakehead::gc::detail::take_cell(heap, bytes);
}
#if defined(SNAKEHEAD_SHARED_CELLS)
template <class T>
SNAKEHEAD_INLINE T* make_in_place()
{
    return write_first_values<T>(cell_in_place(sizeof(T), &T::gc_type));
}
#else
template <class T>
SNAKEHEAD_NOINLINE T* make_aside(snakehead::gc::Heap& heap)
{
    return write_first_values<T>(new_cell_for<T>(heap));
}
// (clang -O2 leaves this one function of each class, where at every call it doubled what a file of many calls came to;
// at -O3 it goes into its callers. It is five units of cost past the one threshold, 225.)
template <class T>
T* make_in_place()
{
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    if (snakehead::gc::detail::logs_new(heap.state) || T::gc_type.rescan || T::gc_type.finalize != nullptr) [[unlikely]]
        return make_aside<T>(heap);
    void* p = snakehead::gc::detail::take_cell(heap, sizeof(T));
    if (p == nullptr) [[unlikely]]
        return make_aside<T>(heap);
    return write_first_values<T>(p);
}
#endif
}  // namespace detail
#endif
template <class T, class... Args>
#if defined(SNAKEHEAD_MAKE_IN_PLACE)
    requires(!(detail::in_place<T> && sizeof...(Args) == 0))
#endif
std::conditional_t<detail::has_init<T>, unbuilt<T>, T*> make(Args&&... args)
{
    static_assert(!detail::has_init<T> || sizeof...(Args) == 0,
                  "a class with an __init__ is made in two phases: snakehead::init(snakehead::make<T>(), args...)");
#if defined(SNAKEHEAD_MCU)
    if constexpr (sizeof...(Args) == 0 && !std::is_same_v<T, BaseException> && detail::plain_exception<T>)
        return static_cast<T*>(detail::make_plain_exception(&T::gc_type));
#endif
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
#if defined(SNAKEHEAD_MAKE_IN_PLACE) && defined(SNAKEHEAD_SHARED_CELLS)
    void* p = detail::object_cell(sizeof(T), &T::gc_type, detail::object_offset<T>);
#else
    void* p = detail::new_cell_for<T>(heap);
#endif
#if defined(SNAKEHEAD_GC_STRESS)
    detail::fill_unset(p, sizeof(T));
    detail::typed_cell<T>(p);
#endif
    T* o;
    if constexpr (detail::made_whole<T>)
        o = ::new (p) T(std::forward<Args>(args)...);
    else
        o = detail::construct_typed<T>(heap, p, std::forward<Args>(args)...);
#if defined(SNAKEHEAD_GC_STRESS)
    detail::refuse_unset_members(o, T::gc_type, __PRETTY_FUNCTION__);
#endif
    if (reinterpret_cast<char*>(static_cast<Object*>(o)) != static_cast<char*>(p) + detail::object_offset<T>) [[unlikely]]
        object_layout_fatal();
    if constexpr (detail::has_init<T>)
        return unbuilt<T>{o};
    else
        return o;
}

#if defined(SNAKEHEAD_MAKE_IN_PLACE)
template <class T>
    requires(detail::in_place<T>)
SNAKEHEAD_INLINE std::conditional_t<detail::has_init<T>, unbuilt<T>, T*> make()
{
    if constexpr (detail::has_init<T>)
        return unbuilt<T>{detail::make_in_place<T>()};
    else
        return detail::make_in_place<T>();
}
#endif

// An object with `more` bytes after it in its cell, for what it holds (list<T>::with_room): zeroed as it is.
// (Not with the mini collector: it moves objects, and the pointer into the object's own cell would stay behind.)
#if !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY) && !defined(SNAKEHEAD_MCU) && !defined(SNAKEHEAD_GC_MINI)
#define SNAKEHEAD_ITEMS_INSIDE 1
template <class T>
    requires(!detail::has_init<T>)
T* make_larger(std::size_t more)
{
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = allocate(heap, sizeof(T) + more);
#if defined(SNAKEHEAD_GC_STRESS)
    detail::fill_unset(p, sizeof(T));
#endif
    Object* base = detail::typed_cell<T>(p);
    detail::adopt(heap, p, base);
    T* o;
#if !defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_POISON_FRAMES)
    // (the cell is a T made with no arguments as it is: its type, and zeros)
    if constexpr (requires { requires T::made_of_zeros; })
        o = reinterpret_cast<T*>(p);
    else
#endif
        o = detail::construct_typed<T>(heap, p);
    if (static_cast<Object*>(o) != base) [[unlikely]]
        object_layout_fatal();
    return o;
}
#endif

// An object that the quick way through a function computed the fields of (compiler/ocaml/src/lower/twin.ml): what its __init__ would
// have set, and nothing else. Nothing is collected before it is returned.
template <class T, auto... Fields, class... Args>
SNAKEHEAD_INLINE T* quick_made(const Args&... values)
{
    T* o;
    if constexpr (detail::has_init<T>)
        o = make<T>().object;
    else
        o = make<T>();
    ((o->*Fields = values), ...);
    return o;
}

// The class T itself, as the object its static and class methods run on when they are called on
// the class (`C.m()`): one for the class, of static storage, that no __init__ ever ran on. They
// read its type alone (`cls` is its class, a virtual call goes to T's own method), and its
// fields hold nothing, so the collector, which passes by memory outside the heap, need not know it.
template <class T>
T* class_object()
{
    alignas(T) static unsigned char storage[sizeof(T)];
    static T* const object = [] {
        detail::typed_cell<T>(storage);
        return detail::construct_typed<T>(static_cast<void*>(storage));
    }();
    return object;
}

// -- the collector -----------------------------------------------------------------------
//
// Snakehead's collector (snakehead::gc, gc/): incremental, non-moving mark-and-sweep. It runs only at an idle point
// (script depth 0, no compiled frame live), so the C++ stack is never scanned: what the host
// holds goes through a Handle or a root tracer.

// trace(t, value): mark the heap objects a value refers to. Numbers and enums refer to none;
// a type with a trace_fields(Tracer&) member traces through it (handles: the object they
// point to; generated classes, closures and generators: their fields).
template <class T>
    requires(std::is_arithmetic_v<T> || std::is_enum_v<T>)
void trace(Tracer&, const T&)
{
}
template <class T>
    requires requires(const T& x, Tracer& t) { x.trace_fields(t); }
void trace(Tracer& t, const T& x)
{
    x.trace_fields(t);
}
template <class T>
void trace(Tracer& t, T* const& p)
{
    if constexpr (std::is_base_of_v<Object, T>)
        t.edge(p);
}
// a pointer that is no field (a value computed on the way): trace() needs the field, which a
// moving collector rewrites (docs/design/moving_gc.md); such a value is marked with t.mark()
template <class T>
void trace(Tracer& t, T*&& p) = delete;
// a member<T> (the collector's Ref<T>): the object it refers to
template <class T>
void trace(Tracer& t, const snakehead::gc::Ref<T>& r)
{
    r.trace(t);
}
template <class R, class... A>
void trace(Tracer&, R (*const&)(A...))
{
}
// a function named where a callable is stored (`c.f = yes`: shaded(yes) deduces the function type)
template <class R, class... A>
void trace(Tracer&, R (&)(A...))
{
}
inline void trace(Tracer&, std::nullptr_t) {}
inline void trace(Tracer&, const char*) {}   // a C string (a literal on its way into a str)
// an Enum's members (enum_members_), which a generator looping over them holds: no references
template <class E, std::size_t N>
    requires std::is_enum_v<E>
inline void trace(Tracer&, const std::array<E, N>&) {}
// and where such a loop stands, which is no pointer in every library (libc++'s and MSVC's std::array)
template <class I>
    requires(!std::is_pointer_v<I> && std::random_access_iterator<I> && std::is_enum_v<std::iter_value_t<I>>)
inline void trace(Tracer&, const I&) {}
template <std::size_t N>
void trace(Tracer&, const char (&)[N])
{
}
#if defined(SNAKEHEAD_THREADS)
namespace detail {
// A word of an object as the atomic it is laid out as: std::atomic_ref, where the library has it.
#if defined(__cpp_lib_atomic_ref)
template <class W>
SNAKEHEAD_INLINE std::atomic_ref<W> word_ref(W& w) noexcept { return std::atomic_ref<W>(w); }
#else
template <class W>
SNAKEHEAD_INLINE std::atomic<W>& word_ref(W& w) noexcept
{
    static_assert(sizeof(std::atomic<W>) == sizeof(W) && alignof(std::atomic<W>) == alignof(W));
    return reinterpret_cast<std::atomic<W>&>(w);
}
#endif
}  // namespace detail
#endif
#if SNAKEHEAD_BIGINT
// a big int's Big (a small one refers to nothing), as an edge: the word is the Big's address + 1,
// which a collector that moves the Big rewrites (Tracer::tagged_edge; docs/design/moving_gc.md
// 4.2a). The Int is the word alone. By its type (bigint.cpp; Tracer::mark_as): compiled code gives a
// big int back at once where nothing reads it again (int.hpp, drop and own), and the slot or the
// generator's field that held it keeps the address until it is written again.
static_assert(sizeof(Int) == sizeof(bigint::word));
namespace detail {
void trace_big(Tracer& t, const Int& v) noexcept;
}
SNAKEHEAD_INLINE void trace(Tracer& t, const Int& v)
{
#if defined(SNAKEHEAD_THREADS)
    // (another thread may be storing into the field: it is read once)
    const Int now = Int::of_word(detail::word_ref(*const_cast<bigint::word*>(reinterpret_cast<const bigint::word*>(&v))).load(std::memory_order_acquire));
    if (!now.is_small()) [[unlikely]]
        detail::trace_big(t, now);
#else
    if (!v.is_small()) [[unlikely]]
        detail::trace_big(t, v);
#endif
}
#else
inline void trace(Tracer&, const Int&) {}
#endif
inline void trace(Tracer&, const std::monostate&) {}

// None where C++ needs a type: a generator's send or return type when it is None.
struct NoneType {
    constexpr NoneType() = default;
    SNAKEHEAD_INLINE constexpr NoneType(std::nullptr_t) {}   // (None given to a parameter that takes nothing else)
    friend constexpr bool operator==(NoneType, NoneType) { return true; }
    friend constexpr bool operator==(NoneType, none_t) { return true; }
};
template <>
struct detail::or_none<NoneType> {
    using type = NoneType;
};
inline void trace(Tracer&, const NoneType&) {}
// Declared before their definitions, which call one another: a variant of a pair, a tuple of
// a pair, ... A pair or tuple of value structs has no associated namespace that holds these
// overloads, so argument-dependent lookup at instantiation would not find a later one.
template <class... Ts>
void trace(Tracer& t, const std::variant<Ts...>& v);
template <class... Ts>
void trace(Tracer& t, const std::tuple<Ts...>& v);
template <class A, class B>
void trace(Tracer& t, const std::pair<A, B>& v);
// The held alternative, by index rather than std::visit with a lambda: clang 18 with
// libstdc++ 13 (Ubuntu 24.04) crashes in its ASTReader, generating std::__do_visit, compiling
// a module that instantiates trace() of a variant the modules it imports instantiate too, as
// a generic class's Optional field does (tests/cases/std_itertools.py: itertools.compress's `s`).
//
// The alternatives that are plain pointers to objects are one case, whichever is held: they are the same bytes, and
// each a word that is the object's address (not in a class with a vtable, whose header is after it).
template <class T>
inline constexpr bool plain_reference = false;
template <class T>
    requires std::is_class_v<T>
inline constexpr bool plain_reference<T*> = std::is_base_of_v<Object, T> && !std::is_polymorphic_v<T>;
template <class... Ts, std::size_t... I>
void trace_alternatives(Tracer& t, const std::variant<Ts...>& v, std::index_sequence<I...>)
{
#if (defined(__GLIBCXX__) || defined(_LIBCPP_VERSION)) && !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_THREADS)
    // (of a large union, one test of a word's bits)
    if constexpr (sizeof...(Ts) > 4 && sizeof...(Ts) <= 64) {
        constexpr std::uint64_t plain = ((plain_reference<Ts> ? std::uint64_t{1} << I : 0) | ...);
        if (const std::size_t at = v.index(); at < 64 && (plain >> at & 1) != 0) {
            // (these libraries keep the value at the start)
            const Object* o;
            std::memcpy(&o, static_cast<const void*>(&v), sizeof o);
            if (o != nullptr)   // (the field itself: a moving collector rewrites it)
                t.edge_at(const_cast<void*>(static_cast<const void*>(&v)), o);
            return;
        }
        ((!plain_reference<Ts> && v.index() == I ? trace(t, *std::get_if<I>(&v)) : void()), ...);
        return;
    }
#endif
    const std::size_t at = v.index();
    const void* word = nullptr;
    ((plain_reference<Ts> && at == I ? void(word = std::get_if<I>(&v)) : void()), ...);
    if (word != nullptr)
        t.edge(*static_cast<Object* const*>(word));
    ((!plain_reference<Ts> && at == I ? trace(t, *std::get_if<I>(&v)) : void()), ...);
}
template <class... Ts>
void trace(Tracer& t, const std::variant<Ts...>& v)
{
    trace_alternatives(t, v, std::index_sequence_for<Ts...>{});
}
template <class... Ts>
void trace(Tracer& t, const std::tuple<Ts...>& v)
{
    std::apply([&](const auto&... x) { (trace(t, x), ...); }, v);
}
template <class A, class B>
void trace(Tracer& t, const std::pair<A, B>& v)
{
    trace(t, v.first);
    trace(t, v.second);
}

// The value of a local, or a generator's field, that has none yet, where its type is a type parameter's: a null
// pointer or handle, which the collector passes over. T{} would make a list where T is one.
template <class T>
struct Unset {
    static T value()
    {
        if constexpr (std::is_class_v<T> && requires { T::of_object(nullptr); })
            return static_cast<T>(T::of_object(nullptr));
        else
            return T{};
    }
};
template <class... Ts>
struct Unset<std::tuple<Ts...>> {
    static std::tuple<Ts...> value() { return std::tuple<Ts...>(Unset<Ts>::value()...); }
};
template <class A, class B>
struct Unset<std::pair<A, B>> {
    static std::pair<A, B> value() { return std::pair<A, B>(Unset<A>::value(), Unset<B>::value()); }
};
template <class A, class... Ts>
struct Unset<std::variant<A, Ts...>> {
    static std::variant<A, Ts...> value() { return std::variant<A, Ts...>(std::in_place_index<0>, Unset<A>::value()); }
};
template <class T>
SNAKEHEAD_INLINE T unset()
{
    return Unset<T>::value();
}

// A descriptor's trace and finalize functions.
// An exception's own fields (exceptions.hpp) are traced here for every subclass: a script class's
// trace_fields does not call its built-in base's.
template <class T>
void trace_object(snakehead::gc::Object* o, Tracer& t) noexcept
{
    if constexpr (std::is_base_of_v<BaseException, T>)
        static_cast<T*>(o)->trace_exception(t);
    static_cast<T*>(o)->trace_fields(t);
}
template <class T>
void finalize_object(Object* o) noexcept
{
    static_cast<T*>(o)->~T();
}
// The trace in pieces of a type that declares trace_from (snakehead::gc::TraceRangeFn): a list.
template <class T>
std::size_t trace_range_object(snakehead::gc::Object* o, Tracer& t, std::size_t from, std::uint64_t max_marks) noexcept
{
    return static_cast<T*>(o)->trace_from(t, from, max_marks);
}

// A heap class's type for the collector (its `gc_type`): its size, its trace function when it
// declares trace_fields (which snakehead stubgen generates), so that neither can be forgotten, its
// finalizer F (null: none), whether it is rescanned, and its descriptor as the extension
// pointer, which makes it visible to script code; with a trace_from member (a list), it is
// also traced in pieces (snakehead::gc::Type::trace_range). A constant: no initialization order between
// translation units. With describe(), which makes the descriptor:
//   const snakehead::GcType game::Node::gc_type = snakehead::heap_type<game::Node>();
//   const snakehead::Descriptor game::Node::descriptor = snakehead::describe<game::Node>("Node", "game");
//   const snakehead::GcType game::Sprite::gc_type = snakehead::heap_type<game::Sprite, &game::Sprite::finalize>();
//   const snakehead::Descriptor game::Sprite::descriptor = snakehead::describe<game::Sprite, game::Node>("Sprite", "game");
template <class T, FinalizeFn F = nullptr>
constexpr GcType heap_type(bool rescan = false)
{
    TraceFn trace = nullptr;
    if constexpr (requires(const T& x, Tracer& t) { x.trace_fields(t); })
        trace = &trace_object<T>;
    snakehead::gc::FinalizeFn finalize = nullptr;
    // (not F != nullptr: GCC finds that no constant with -fsanitize=undefined)
    if constexpr (!std::is_same_v<std::integral_constant<FinalizeFn, F>, std::integral_constant<FinalizeFn, nullptr>>)
        finalize = &finalize_with<F>;
    snakehead::gc::TraceRangeFn range = nullptr;
    if constexpr (requires(const T& x, Tracer& t, std::size_t i, std::uint64_t m) { x.trace_from(t, i, m); })
        range = &trace_range_object<T>;
    GcType type{sizeof(T), trace, finalize, rescan, 0, &T::descriptor, range};
    if constexpr (requires(const T& x) { x.lock_word; }) {
        static_assert(sizeof(ContainerObject) == 2 * sizeof(Object) && detail::object_offset<T> == 0, "a container's lock is right after its header");
        type.own_lock = true;
    }
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if constexpr (requires { T::stays_in_place; })
        type.stays = true;
    if constexpr (requires(T& x) { x.relocated(std::ptrdiff_t{}); })
        type.moved = [](snakehead::gc::Object* o, std::ptrdiff_t by) noexcept { static_cast<T*>(o)->relocated(by); };
#endif
    if constexpr (requires(T& x) { x.hide(); })
        type.on_share = [](snakehead::gc::Object* o) noexcept { static_cast<T*>(o)->hide(); };
    return type;
}

// Roots the host keeps: a Handle holds one value (an object pointer, a list...) for as long as
// it lives, in the host's own memory (never inside a heap object: use member<T> there). It is
// one of the collector's roots (snakehead::gc::Root).
#if defined(SNAKEHEAD_THREADS)
// In a program with threads the root is a cell apart, so that any thread may let go of the handle
// (SPEC.md 5.3 T6): one the heap is not of puts the cell on a queue, with no lock.
//
// What it holds is read (get(), a copy) and replaced on the thread that made the handle, in a release
// build too: on another it is a RuntimeError, as nothing keeps that thread and the collector of
// the handle's own apart. share(), on the handle's own thread, promotes what the handle holds,
// which any thread may use from then on; so may it what the handle of a thread that has ended holds.
// (Two threads that use one handle at once, one of them replacing its value, are the host's to keep
// apart, as with any variable of its own.)
namespace detail {
// Whether the calling thread is the one that uses its current heap: not one a host started
// itself (threads.cpp).
bool on_own_heap() noexcept;
// Before and after a Handle is made: a thread of the host's makes it in its own heap, which others may be marking (threads.cpp).
bool begin_handle();
void end_handle(bool parked) noexcept;
template <class T>
SNAKEHEAD_INLINE void publish(const T& v);
template <class T>
SNAKEHEAD_INLINE void dropping(const T& v) noexcept;
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_handle_elsewhere();   // threads.cpp
}  // namespace detail
template <class T>
class Handle {
    struct Cell {
        snakehead::gc::RootCell root;
        T value;
        const void* thread;                // the one that made it (its Context)
        std::atomic<bool> shared{false};   // share() was called
    };
    static_assert(std::is_trivially_destructible_v<T>, "a Handle holds a reference, or a value of them");

public:
    Handle() : Handle(T{}) {}
    Handle(T value)
    {
        void* const p = std::malloc(sizeof(Cell));
        if (p == nullptr) [[unlikely]]
            gc_failed(snakehead::gc::Status::out_of_memory);
        c_ = ::new (p) Cell{{}, value, &ctx()};
        c_->root.root.trace_root = &trace_this;
        const bool parked = detail::begin_handle();
        if (snakehead::gc::link_root_cell(&c_->root) != snakehead::gc::Status::ok) [[unlikely]]
            finalizer_misuse("makes a Handle");
        detail::end_handle(parked);
    }
    Handle(const Handle& other) : Handle(other.get()) {}
    Handle& operator=(const Handle& other) { return *this = other.get(); }
    Handle& operator=(T value)
    {
        if (!usable()) [[unlikely]]
            return *this;
        if (anyones()) [[unlikely]] {
            detail::publish(value);
            detail::dropping(c_->value);   // (another thread may hold it in its frame alone)
        }
        c_->value = value;
        return *this;
    }
    ~Handle()
    {
        if (anyones()) [[unlikely]]
            detail::dropping(c_->value);
        snakehead::gc::release_root_cell(&c_->root, detail::on_own_heap());
    }
    // (on another thread than its own, before share(): RuntimeError pending, and an empty value)
    T& get() { return usable() ? c_->value : nothing(); }
    const T& get() const { return usable() ? c_->value : nothing(); }
    // What it holds, with all that reaches, becomes a shared object (T7), and the handle any thread's.
    void share()
    {
#if defined(SNAKEHEAD_HOST_KEEPS)
        if constexpr (std::is_pointer_v<T>)
            static_assert(!requires { typename std::remove_pointer_t<T>::never_shared_; },
                          "Handle::share() of an object that the program was built to keep on one thread: say shares = true in [host] in its snakehead.toml");
#endif
        if (usable() && !anyones()) {
            detail::begin_sharing();
            detail::others_come();
            detail::publish(c_->value);
            c_->shared.store(true, std::memory_order_release);
        }
    }

private:
    SNAKEHEAD_INLINE bool anyones() const noexcept
    {
        return c_->shared.load(std::memory_order_acquire)
               || c_->root.home.load(std::memory_order_acquire) == snakehead::gc::detail::shared_id;   // (its thread ended)
    }
    SNAKEHEAD_INLINE bool usable() const
    {
        if (c_->thread == &ctx() || anyones()) [[likely]]
            return true;
        detail::raise_handle_elsewhere();
        return false;
    }
    static T& nothing()
    {
        static thread_local T none;
        none = T{};
        return none;
    }
    static void trace_this(const snakehead::gc::Root* n, Tracer& t) noexcept { trace(t, reinterpret_cast<const Cell*>(n)->value); }
    Cell* c_;
};
#else
template <class T>
class Handle : snakehead::gc::Root {
public:
    Handle() : Handle(T{}) {}
    Handle(T value) : value_(value)
    {
        trace_root = &trace_this;
        if (snakehead::gc::link_root(this) != snakehead::gc::Status::ok) [[unlikely]]
            finalizer_misuse("makes a Handle");
    }
    Handle(const Handle& other) : Handle(other.value_) {}
    Handle& operator=(const Handle& other)
    {
        value_ = other.value_;
        return *this;
    }
    Handle& operator=(T value)
    {
        value_ = value;
        return *this;
    }
    ~Handle() { snakehead::gc::unlink_root(this); }
    void share() {}   // (of a program with threads)
    T& get() { return value_; }
    const T& get() const { return value_; }

private:
    static void trace_this(const snakehead::gc::Root* n, Tracer& t) noexcept { trace(t, static_cast<const Handle*>(n)->value_); }
    T value_;
};
#endif

// Many roots at once (an engine's table of nodes): fn(t, data) traces them at each collection.
using RootTracerFn = snakehead::gc::RootTracerFn;
void add_root_tracer(RootTracerFn fn, void* data);
#if defined(SNAKEHEAD_THREADS)
// The module variables of a program with threads: until the first is started roots of the main thread's
// region; from then on (begin_sharing) of the shared heap, as every thread may store into them, and no longer
// of the region (what stored_global() stores is shared, or in its region's inbound set).
void add_module_roots(RootTracerFn fn, void* data);
// For a host, before a thread of its own first runs script code: on the thread that ran it until then, all
// that the program's module variables reach becomes any thread's (threading's first start() does the same).
#if defined(SNAKEHEAD_HOST_KEEPS)
namespace detail {
[[noreturn]] void sharing_not_declared();   // core.cpp
}
inline void begin_sharing() { detail::sharing_not_declared(); }   // (a program built without shares = true in [host])
#else
inline void begin_sharing()
{
    detail::begin_sharing(true);
    detail::others_come();
}
#endif
// The module variables that no code of a started thread touches (the compiler's Thread_vars): the main thread's
// region's roots for as long as no host asks for begin_sharing().
void add_own_roots(RootTracerFn fn, void* data);
#endif

// The write barrier (Dijkstra's insertion barrier): a reference stored into the heap while a
// mark is under way is shaded, so the mark cannot miss it. Generated code stores through it
// (`o->name = snakehead::shaded(s)`); member<T> fields and the containers' own stores shade inside.
namespace detail {
// A union of many has a test for each: out of line, once for the type.
template <class T>
inline constexpr bool long_union = false;
template <class... Ts>
inline constexpr bool long_union<std::variant<Ts...>> = sizeof...(Ts) > 4;
template <class T>
SNAKEHEAD_COLD void shade(const T& v)
{
    Tracer t;
    trace(t, v);
}
// (by value and out of line: a caller keeps no tracer, and no address of the value, in its frame for it)
template <class T>
SNAKEHEAD_COLD void shade_value(T v)
{
    Tracer t;
    trace(t, v);
}
template <class T>
SNAKEHEAD_INLINE const T& only_shaded(const T& v)
{
    // (a number or an Enum member refers to nothing: no test, which would also keep a loop from holding its list's items in a register)
    if constexpr (std::is_arithmetic_v<T> || std::is_enum_v<T>)
        return v;
    if constexpr (std::is_pointer_v<T> && std::is_object_v<std::remove_pointer_t<T>>) {
        if constexpr (std::is_base_of_v<Object, std::remove_cv_t<std::remove_pointer_t<T>>>)
            snakehead::gc::shade_ref(v);
        return v;
    }
    if constexpr (std::is_trivially_copyable_v<T> && sizeof(T) <= 2 * sizeof(void*)) {
        if (snakehead::gc::may_mark()) [[unlikely]]
            shade_value<T>(v);
        return v;
    }
    if (snakehead::gc::marking()) [[unlikely]] {
        if constexpr (long_union<T>) {
            const T copy = v;   // (the address of v itself would keep it in memory on the way past)
            shade(copy);
        } else if constexpr (std::is_trivially_copy_constructible_v<T> && sizeof(T) <= 64) {
            Tracer t;
            const T copy = v;   // (a value whose address is taken here would be kept in memory on the other way too)
            trace(t, copy);
        } else {
            Tracer t;
            trace(t, v);
        }
    }
    return v;
}
#if SNAKEHEAD_BIGINT
// a small int refers to nothing: tested first, as it is nearly always one and often known to be
SNAKEHEAD_INLINE const Int& only_shaded(const Int& v)
{
    if (!v.is_small()) [[unlikely]]
        return only_shaded<Int>(v);
    return v;
}
#endif
}  // namespace detail
// In a program with threads the barrier alone is not enough for any store: what goes into an object that
// other threads reach is published first. A store there names its holder, stored(holder, v), or says
// that the holder was just made and nobody else has it, stored_new(holder, v), which a checked
// build tests; shaded() does not compile.
template <class T>
SNAKEHEAD_INLINE const T& shaded(const T& v)
{
#if defined(SNAKEHEAD_THREADS)
    static_assert(!std::is_same_v<T, T>, "with threads a store names its holder: snakehead::stored(holder, v), or stored_new(holder, v)");
#endif
    return detail::only_shaded(v);
}

#if defined(SNAKEHEAD_GC_STORE_ENTRY)
namespace detail {
// Whether the object holder points to, or into, may be shared.
template <class H>
SNAKEHEAD_INLINE bool holder_shared(const H* holder) noexcept
{
    if constexpr (requires { typename H::in_container; })
        return snakehead::gc::shared_at(container_of(holder));
    else
        return snakehead::gc::shared_at(holder);
}
}  // namespace detail
#endif

// T7's store entry (SPEC.md 5.3), built with SNAKEHEAD_GC_STORE_ENTRY (otherwise the barrier alone): v,
// stored into `holder` (the address of the holder object or of anything inside it: a field, a
// container's member), has each object it refers to published (snakehead::gc::promote_graph:
// with everything it reaches) when the holder is shared, so that no shared object refers to an
// unshared one and no load needs a check. stored_global: a module-level variable, which every
// thread can read, is always a shared holder. A refusal is the fatal error.
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
namespace detail {
// At a program's end (run_main): a whole shared cycle, then the fatal error if it found a shared
// object that refers to an unshared one (snakehead::gc::SharedStats::violations).
void check_store_entry();
template <class T>
SNAKEHEAD_NOINLINE void publish_all_of(const T& v)
{
    Tracer t(&snakehead::gc::detail::publish_visit, nullptr);
    trace(t, v);
}
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
SNAKEHEAD_COLD void not_shared_after_all();   // (core.cpp; the fatal error)
#endif
// Whether v is one reference, null or to an object that was published before. The header's bit is enough for a
// reference the program holds: an object that a shared cycle gives back to its region is one that no
// region and no shared object reached, so nothing refers to it any more. (Not while a cycle marks:
// what is stored then is shaded, which promote_graph does.)
template <class T>
SNAKEHEAD_INLINE bool published_before(const T& v)
{
    const auto one = [](const auto* o) {
        if (o == nullptr)
            return true;
        if (!snakehead::gc::shared_at(o) || snakehead::gc::shared_mark_under_way())
            return false;
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
        if (!snakehead::gc::is_shared(o)) [[unlikely]]
            not_shared_after_all();
#endif
        return true;
    };
    if constexpr (std::is_pointer_v<T>) {
        if constexpr (std::is_base_of_v<snakehead::gc::Object, std::remove_pointer_t<T>>)
            return one(v);
        else
            return false;
    } else if constexpr (sizeof(T) == sizeof(void*) && requires { static_cast<const snakehead::gc::Object*>(v.object()); }) {
        // (a handle, which is the reference and no more: an Any may hold an int its object() does not name)
        return one(static_cast<const snakehead::gc::Object*>(v.object()));
    } else {
        return false;
    }
}
template <class T>
SNAKEHEAD_INLINE void publish(const T& v)
{
    if (!published_before(v)) {
        if constexpr (std::is_pointer_v<T> && std::is_base_of_v<snakehead::gc::Object, std::remove_pointer_t<T>>)
            snakehead::gc::detail::publish_visit(v, nullptr);   // (not null: published_before)
        else
            publish_all_of(v);
    }
}
}  // namespace detail
#if defined(SNAKEHEAD_THREADS)
namespace detail {
// Whether what is kept as a T is of a class that no other thread reaches (never_shared(), below): a container of these is
// itself reached by none, so that a change of it asks nothing. (A checked build asks all the same, and ends the program
// where the proof has a hole. T is incomplete here and there, where the answer no is right as well.)
template <class T>
consteval bool kept_apart() noexcept
{
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
    return false;
#else
    if constexpr (std::is_pointer_v<T>)
        return requires { typename std::remove_pointer_t<T>::never_shared_; };
    else
        return false;
#endif
}
}  // namespace detail
#endif
template <class T, class H>
SNAKEHEAD_INLINE const T& stored(const H* holder, const T& v)
{
#if defined(SNAKEHEAD_THREADS)
    if constexpr (detail::kept_apart<T>())
        return detail::only_shaded(v);
#endif
#if SNAKEHEAD_BIGINT
    // (a small int refers to nothing: the holder is not asked about)
    if constexpr (std::is_same_v<T, Int>)
        if (v.is_small()) [[likely]]
            return v;
#endif
    if (detail::holder_shared(holder)) [[unlikely]]
        detail::publish(v);
    return detail::only_shaded(v);
}
template <class T>
SNAKEHEAD_INLINE const T& stored_global(const T& v)
{
#if defined(SNAKEHEAD_THREADS)
    if (!detail::one_thread_yet())   // (until then no other thread is there to read it: begin_sharing)
#endif
        detail::publish(v);
    return detail::only_shaded(v);
}
#if defined(SNAKEHEAD_THREADS)
namespace detail {
SNAKEHEAD_COLD void not_the_main_thread();   // (core.cpp; the fatal error)
SNAKEHEAD_INLINE void check_own() noexcept
{
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
    if (const Context* const first = first_entered.load(std::memory_order_relaxed); first != nullptr && first != &ctx() && !all_shared.load(std::memory_order_relaxed)) [[unlikely]]
        not_the_main_thread();
#endif
}
}  // namespace detail
// The same into a variable that no code of a started thread touches.
template <class T>
SNAKEHEAD_INLINE const T& stored_own_global(const T& v)
{
    detail::check_own();
    if (detail::all_shared.load(std::memory_order_relaxed)) [[unlikely]]
        detail::publish(v);
    return detail::only_shaded(v);
}
#endif
#else
template <class T, class H>
SNAKEHEAD_INLINE const T& stored([[maybe_unused]] const H* holder, const T& v)
{
#if defined(SNAKEHEAD_GC_FREEZE) || defined(SNAKEHEAD_GC_GENERATIONAL)
#if SNAKEHEAD_BIGINT
    if constexpr (std::is_same_v<T, Int>)
        if (v.is_small()) [[likely]]
            return v;
#endif
    snakehead::gc::changed(holder);
#endif
    return detail::only_shaded(v);
}
template <class T>
SNAKEHEAD_INLINE const T& stored_global(const T& v)
{
    return detail::only_shaded(v);
}
#endif

// The store of a quick way (compiler/ocaml/src/lower/twin.ml): the value is shaded after it is stored, from its place, so that it is in
// a register until then. (Nothing is marked between the two.)
namespace detail {
// Whether a value may hold a reference: not a number (`int | float`), but a big int
template <class T>
SNAKEHEAD_INLINE bool may_refer(const T&) noexcept { return true; }
SNAKEHEAD_INLINE bool may_refer(const std::variant<double, Int>& v) noexcept
{
#if SNAKEHEAD_BIGINT
    const Int* const n = std::get_if<1>(&v);
    return n != nullptr && !n->is_small();
#else
    (void)v;
    return false;
#endif
}
template <class T>
SNAKEHEAD_COLD void shade_place(const T& place)
{
    Tracer t;
    trace(t, place);
}
}  // namespace detail
template <class T, class H, class Place>
SNAKEHEAD_INLINE void quick_store(H* holder, Place& place, const T& v)
{
#if defined(SNAKEHEAD_GC_STORE_ENTRY) || defined(SNAKEHEAD_GC_FREEZE) || defined(SNAKEHEAD_GC_GENERATIONAL)
    place = stored<T>(holder, v);
#else
    (void)holder;
    place = v;
    if constexpr (!std::is_arithmetic_v<T>)
        if (snakehead::gc::marking() && detail::may_refer(v)) [[unlikely]]
            detail::shade_place<Place>(place);
#endif
}
template <class T, class H, class Place>
SNAKEHEAD_INLINE void quick_store(const snakehead::gc::Ref<H>& holder, Place& place, const T& v)   // (as stored(), below)
{
    quick_store<T>(static_cast<H*>(holder), place, v);
}

// (the holder read from a field that is a member<H>, which converts to the pointer: match self.x.e, a case of
// which stores into the field)
template <class T, class H>
SNAKEHEAD_INLINE const T& stored(const snakehead::gc::Ref<H>& holder, const T& v)
{
    return stored<T>(static_cast<const H*>(static_cast<H*>(holder)), v);
}

// A store into an object that was just made, which no other thread reaches yet.
namespace detail {
SNAKEHEAD_COLD void new_holder_shared();   // (core.cpp; the fatal error)
}
template <class T, class H>
SNAKEHEAD_INLINE const T& stored_new([[maybe_unused]] const H* holder, const T& v)
{
#if defined(SNAKEHEAD_GC_STORE_ENTRY) && (defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS))
    if (detail::holder_shared(holder)) [[unlikely]]
        detail::new_holder_shared();
#endif
    snakehead::gc::changed(holder);
    return detail::only_shaded(v);
}

// The same where no step of the collector's ran since the holder was allocated (gc::Ref::fresh): the value alone.
template <class T, class H>
SNAKEHEAD_INLINE const T& stored_fresh([[maybe_unused]] const H* holder, const T& v)
{
#if defined(SNAKEHEAD_GC_STORE_ENTRY) || defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_MINI) || defined(SNAKEHEAD_GC_FREEZE)
    return stored<T>(holder, v);
#else
    return v;
#endif
}

// -- the fields of a shared object (T7) ----------------------------------------------------
//
// In a program with threads, generated code reads each field, module variable and closure cell with
// load() and stores it with store(): one atomic access of a word (a number relaxed, a reference
// with acquire and release, so that what a thread finds through one is there), and of a value of
// several words (a union, a tuple, an Any) a copy under the object's lock. What is stored was
// published by stored() or stored_global().
namespace detail {
template <std::size_t N>
struct WordOf {
    using type = void;
};
template <>
struct WordOf<1> {
    using type = std::uint8_t;
};
template <>
struct WordOf<2> {
    using type = std::uint16_t;
};
template <>
struct WordOf<4> {
    using type = std::uint32_t;
};
template <>
struct WordOf<8> {
    using type = std::uint64_t;
};
// (a type of one word whose bytes are its value; std::pair is no trivially copyable type, but its
// copies are trivial)
template <class T>
inline constexpr bool one_word = !std::is_void_v<typename WordOf<sizeof(T)>::type> && alignof(T) == sizeof(T)
                                 && std::is_trivially_copy_constructible_v<T>;
#if defined(SNAKEHEAD_THREADS)
template <class T>
SNAKEHEAD_INLINE T load_word(const T& f) noexcept
{
    using W = typename WordOf<sizeof(T)>::type;
    constexpr std::memory_order order = std::is_arithmetic_v<T> ? std::memory_order_relaxed : std::memory_order_acquire;
    const W w = word_ref(*reinterpret_cast<W*>(const_cast<T*>(&f))).load(order);
    alignas(T) unsigned char bytes[sizeof(T)];
    std::memcpy(bytes, &w, sizeof(T));
    return *std::launder(reinterpret_cast<const T*>(bytes));
}
// (marked by shade_overwritten: a value that goes out of a shared object)
template <class T>
SNAKEHEAD_NOINLINE void shade_dropped(const T& v) noexcept
{
    Tracer t(&snakehead::gc::shade_overwritten, nullptr);
    trace(t, v);
}
// The store of a reference while the shared heap is being marked: the value it overwrites, which
// another thread may have loaded from here, is shaded (snakehead/gc/shared.hpp).
template <class T, class W>
SNAKEHEAD_NOINLINE void store_marking(T& f, W w) noexcept
{
    const W old = word_ref(*reinterpret_cast<W*>(&f)).exchange(w, std::memory_order_acq_rel);
    alignas(T) unsigned char bytes[sizeof(T)];
    std::memcpy(bytes, &old, sizeof(T));
    shade_dropped(*std::launder(reinterpret_cast<const T*>(bytes)));
}
// the same, with acquire for a number too: the read of the count beside the lock comes after it
template <class T>
SNAKEHEAD_INLINE T load_word_after(const T& f) noexcept
{
    using W = typename WordOf<sizeof(T)>::type;
    const W w = word_ref(*reinterpret_cast<W*>(const_cast<T*>(&f))).load(std::memory_order_acquire);
    alignas(T) unsigned char bytes[sizeof(T)];
    std::memcpy(bytes, &w, sizeof(T));
    return *std::launder(reinterpret_cast<const T*>(bytes));
}
template <class T>
SNAKEHEAD_INLINE void store_word(T& f, const T& v) noexcept
{
    using W = typename WordOf<sizeof(T)>::type;
    constexpr std::memory_order order = std::is_arithmetic_v<T> ? std::memory_order_relaxed : std::memory_order_release;
    W w;
    std::memcpy(&w, static_cast<const void*>(&v), sizeof(T));
    if constexpr (!std::is_arithmetic_v<T> && !std::is_enum_v<T>) {
        if (snakehead::gc::shared_mark_under_way()) [[unlikely]] {
            store_marking(f, w);
            return;
        }
    }
    word_ref(*reinterpret_cast<W*>(&f)).store(w, order);
}
#else
template <class T>
SNAKEHEAD_INLINE T load_word(const T& f) noexcept { return f; }
template <class T>
SNAKEHEAD_INLINE void store_word(T& f, const T& v) noexcept { f = v; }
#endif
}  // namespace detail
namespace detail {
// v is about to go out of a container, whose lock is held: while the shared heap is being marked, a
// thread that loaded it from there may hold it where no mark will look (snakehead/gc/shared.hpp).
template <class T>
SNAKEHEAD_INLINE void dropping([[maybe_unused]] const T& v) noexcept
{
#if defined(SNAKEHEAD_THREADS)
    if constexpr (!std::is_arithmetic_v<T> && !std::is_enum_v<T> && !std::is_empty_v<T>)
        if (snakehead::gc::shared_mark_under_way()) [[unlikely]]
            shade_dropped(v);
#endif
}
#if defined(SNAKEHEAD_THREADS)
void timed_again(const void* p) noexcept;   // (threads.cpp: gc::shared_mark_again, a pause where it is long)
#endif
// The elements of the array p points into are about to change places, none added or taken out.
SNAKEHEAD_INLINE void rearranging(const void* p) noexcept
{
    snakehead::gc::mark_again(p);
#if defined(SNAKEHEAD_THREADS)
    if (snakehead::gc::shared_mark_under_way()) [[unlikely]]
        timed_again(p);
#endif
}
}  // namespace detail
namespace detail {
// -- a field of several words of an object that another thread may reach (docs/design/threads-gc.md section 16)
//
// Two words side by side at an address that 16 divides are read and written whole by one instruction, on x86-64 with AVX (Intel's and
// AMD's manuals promise it): such a field needs no lock and no question whether it is shared. Another is written under the object's
// lock, word by word, and read without it: the count beside the lock says whether the words are of one moment (section 10).
template <class T>
inline constexpr bool in_words = sizeof(void*) == 8 && sizeof(T) % 8 == 0 && alignof(T) >= 8 && !one_word<T> && std::is_trivially_copy_constructible_v<T>;
#if defined(SNAKEHEAD_WHOLE_PAIRS)
template <class T>
inline constexpr bool is_pair = in_words<T> && sizeof(T) == 16;
extern bool whole_pairs;   // core.cpp: whether the processor has AVX (set before main, so before any second thread)
using PairWord [[gnu::vector_size(16), gnu::may_alias]] = long long;
template <class T>
SNAKEHEAD_INLINE bool whole_pair(const T& f) noexcept
{
    return whole_pairs && reinterpret_cast<std::uintptr_t>(&f) % 16 == 0;
}
template <class T>
SNAKEHEAD_INLINE T load_pair(const T& f) noexcept
{
    PairWord w;
    __asm__ __volatile__("movaps %1, %0" : "=x"(w) : "m"(reinterpret_cast<const PairWord&>(f)));
    std::atomic_signal_fence(std::memory_order_acquire);   // (the processor keeps a load before those after it)
    alignas(T) unsigned char bytes[sizeof(T)];
    std::memcpy(bytes, &w, sizeof(T));
    return *std::launder(reinterpret_cast<const T*>(bytes));
}
template <class T>
SNAKEHEAD_INLINE void store_pair(T& f, const T& v) noexcept
{
    PairWord w;
    std::memcpy(&w, static_cast<const void*>(&v), sizeof(T));
    std::atomic_signal_fence(std::memory_order_release);
    __asm__ __volatile__("movaps %1, %0" : "=m"(reinterpret_cast<PairWord&>(f)) : "x"(w));
}
#else
template <class T>
inline constexpr bool is_pair = false;
#endif
// A value written where others may read it without the lock, which is held
template <class T>
SNAKEHEAD_INLINE void write_field(T& f, T v) noexcept
{
#if defined(SNAKEHEAD_WHOLE_PAIRS)
    if constexpr (is_pair<T>)
        if (whole_pair(f)) {
            store_pair(f, v);
            return;
        }
#endif
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    if constexpr (in_words<T>) {
        std::uint64_t words[sizeof(T) / 8];
        std::memcpy(words, static_cast<const void*>(&v), sizeof(T));
        for (std::size_t k = 0; k < sizeof(T) / 8; ++k)
            word_ref(reinterpret_cast<std::uint64_t*>(&f)[k]).store(words[k], std::memory_order_release);
        return;
    }
#endif
    f = std::move(v);
}
// (Apart: in place, the lock's two ends at each access keep the C++ compiler from inlining the function around them.)
template <class T>
SNAKEHEAD_NOINLINE T load_apart(const T& f) noexcept
{
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    if constexpr (in_words<T>) {
        if (snakehead::gc::one_thread_left())
            return f;
        if (const std::atomic<LockWord>* const lock = lock_of(&f)) {
            alignas(T) std::uint64_t words[sizeof(T) / 8];
            for (int tries = 0; tries < 12; ++tries) {
                if (tries > 0) [[unlikely]]
                    read_again_after(tries);
                const LockWord before = lock->load(std::memory_order_acquire);
                if ((before & lock_state) != lock_free)
                    continue;
                for (std::size_t k = 0; k < sizeof(T) / 8; ++k)
                    words[k] = word_ref(const_cast<std::uint64_t&>(reinterpret_cast<const std::uint64_t*>(&f)[k])).load(std::memory_order_acquire);
                if (lock->load(std::memory_order_relaxed) == before)
                    return *std::launder(reinterpret_cast<const T*>(words));
            }
        }
    }
#endif
    const LockedRead hold(&f);
    return f;
}
template <class T>
SNAKEHEAD_NOINLINE void store_apart(T& f, T v) noexcept
{
    const LockedWrite hold(&f);
    write_field(f, std::move(v));
}
}  // namespace detail
// The alignment of a field of type T in a class whose objects threads may share
template <class T>
inline constexpr std::size_t field_align = detail::is_pair<T> ? 16 : alignof(T);
template <class T>
SNAKEHEAD_INLINE T load(const T& f) noexcept
{
    if constexpr (detail::one_word<T>) {
        return detail::load_word(f);
    } else {
#if defined(SNAKEHEAD_WHOLE_PAIRS)
        if constexpr (detail::is_pair<T>)
            if (detail::whole_pair(f)) [[likely]]
                return detail::load_pair(f);
#endif
        if (detail::shared_now(&f)) [[unlikely]]
            return detail::load_apart(f);
        return f;
    }
}
namespace detail {
template <class T>
inline constexpr bool is_member_ref = false;
template <class T>
inline constexpr bool is_member_ref<snakehead::gc::Ref<T>> = true;
}  // namespace detail
template <class T>
SNAKEHEAD_INLINE void store(T& f, std::type_identity_t<T> v) noexcept
{
    static_assert(!detail::is_member_ref<T>, "a member<T> is given a T*, which it publishes: the store below");
    if constexpr (detail::one_word<T>) {
        detail::store_word(f, v);
    } else {
#if defined(SNAKEHEAD_WHOLE_PAIRS)
        // (while a cycle marks what goes out has to be shaded, with the tracers kept out: below)
        if constexpr (detail::is_pair<T>)
            if (detail::whole_pair(f) && !snakehead::gc::shared_mark_under_way()) [[likely]] {
                detail::store_pair(f, v);
                return;
            }
#endif
        if (detail::shared_now(&f)) [[unlikely]]
            detail::store_apart(f, std::move(v));
        else
            f = std::move(v);
    }
}
// a member<T> field, which publishes what it is given itself
template <class T>
SNAKEHEAD_INLINE T* load(const snakehead::gc::Ref<T>& f) noexcept
{
    static_assert(sizeof(f) == sizeof(T*));
    return detail::load_word(reinterpret_cast<T* const&>(f));
}
template <class T>
SNAKEHEAD_INLINE void store(snakehead::gc::Ref<T>& f, std::type_identity_t<T>* v) noexcept
{
    (void)stored(&f, v);
    detail::store_word(reinterpret_cast<T*&>(f), v);
}
// The same of a field of the object `holder`, whose header says whether another thread reaches it: when none
// does, the store is a plain one, after the barrier of the region's own mark.
#if defined(SNAKEHEAD_THREADS)
namespace detail {
template <class T>
SNAKEHEAD_NOINLINE void store_shared_member(snakehead::gc::Ref<T>& f, T* v) noexcept
{
    publish(v);
    store_word(reinterpret_cast<T*&>(f), v);
}
}  // namespace detail
template <class H, class T>
SNAKEHEAD_INLINE void store(const H* holder, T& f, std::type_identity_t<T> v) noexcept
{
#if SNAKEHEAD_BIGINT
    // A small int over a small one: no object comes and none goes, so whether the holder is shared, or a cycle marks, is
    // nothing to ask; one whole word is written. (Another thread may store a big one between the look and the store,
    // which is lost then, as either of two stores may be. While a cycle marks its own store has shaded it.)
    if constexpr (std::is_same_v<T, Int>) {
        auto word = detail::word_ref(reinterpret_cast<std::int64_t&>(f));
#if defined(SNAKEHEAD_THREADS_RACY)
        const std::int64_t old = f.word();   // (a plain read: the collector alone is beside it, and reads)
#else
        const std::int64_t old = word.load(std::memory_order_relaxed);
#endif
        if (((old | v.word()) & 1) == 0) [[likely]] {
            word.store(v.word(), std::memory_order_relaxed);
            return;
        }
    }
#endif
    if constexpr (detail::one_word<T>) {
        if (!snakehead::gc::shared_at(holder)) [[likely]] {
            f = v;
            return;
        }
    }
    store(f, std::move(v));
}
template <class H, class T>
SNAKEHEAD_INLINE void store(const H* holder, snakehead::gc::Ref<T>& f, std::type_identity_t<T>* v) noexcept
{
    (void)detail::only_shaded(v);
    if (!snakehead::gc::shared_at(holder)) [[likely]]
        reinterpret_cast<T*&>(f) = v;
    // (while a cycle marks what is overwritten is shaded, where None is stored too, which published_before() asks nothing of)
    else if ((v != nullptr || !snakehead::gc::shared_mark_under_way()) && detail::published_before(v))
        detail::word_ref(reinterpret_cast<std::uintptr_t&>(f)).store(reinterpret_cast<std::uintptr_t>(v), std::memory_order_release);
    else
        detail::store_shared_member(f, v);
}
template <class H, class F, class V>
SNAKEHEAD_INLINE void store(const snakehead::gc::Ref<H>& holder, F& f, V&& v) noexcept
{
    store(static_cast<const H*>(static_cast<H*>(holder)), f, std::forward<V>(v));
}
#endif
// A store into a field of an object that the compiler proved no other thread reaches (its pass Thread_types): the barrier of the
// thread's own mark, and nothing asked.
template <class T>
SNAKEHEAD_INLINE void store_own(T& f, std::type_identity_t<T> v) noexcept
{
    (void)detail::only_shaded(v);
    f = std::move(v);
}
template <class T>
SNAKEHEAD_INLINE void store_own(snakehead::gc::Ref<T>& f, std::type_identity_t<T>* v) noexcept
{
    static_assert(sizeof(f) == sizeof(T*));
    (void)detail::only_shaded(v);
    reinterpret_cast<T*&>(f) = v;
}
namespace detail {
[[noreturn]] void shared_against_proof(snakehead::gc::Object* o) noexcept;   // core.cpp
}
// The type of such a class: a promotion of an object of it would let two threads at plain fields, and is the fatal error
// instead, in every build (the proof has a hole then).
constexpr GcType never_shared(GcType type)
{
    type.on_share = &detail::shared_against_proof;
    return type;
}
// The type of a class each of whose references is one word of the object, stored whole (the compiler's Lower.Decls.by_words): the shared heap's
// tracers take no lock of it.
constexpr GcType by_words(GcType type)
{
    type.by_words = true;
    return type;
}
template <class T>
SNAKEHEAD_INLINE T load_global(const T& f) noexcept
{
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    if constexpr (!detail::one_word<T>) {
        if (detail::one_thread_yet())
            return f;
        std::atomic<detail::LockWord>& b = detail::global_lock(&f);
        detail::lock_acquire(b);   // (a copy: nothing in it can fault)
        const T v = f;
        detail::lock_release(b, detail::lock_count);
        return v;
    } else
#endif
        return load(f);
}
#if defined(SNAKEHEAD_THREADS)
template <class T>
SNAKEHEAD_INLINE T load_own_global(const T& f) noexcept
{
    detail::check_own();
    return load_global(f);
}
#endif
template <class T>
SNAKEHEAD_INLINE void store_global(T& f, std::type_identity_t<T> v) noexcept
{
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    if constexpr (!detail::one_word<T>) {
        std::atomic<detail::LockWord>& b = detail::global_lock(&f);
        detail::lock_acquire(b);
        f = std::move(v);
        detail::lock_release(b, detail::lock_count);
        return;
    } else
#endif
        store(f, std::move(v));
}
// n += 1 of a module variable as one operation: what functools.cache_info() counts, in a program with
// threads. (Past what a small int holds it is a plain read and store.)
SNAKEHEAD_INLINE void count_lookup(Int& n)
{
#if defined(SNAKEHEAD_THREADS)
    using W = typename detail::WordOf<sizeof(Int)>::type;
    for (;;) {
        const Int was = load(n);
        const Int next = was + Int(1);
        W from, to;
        std::memcpy(&from, static_cast<const void*>(&was), sizeof from);
        std::memcpy(&to, static_cast<const void*>(&next), sizeof to);
#if SNAKEHEAD_BIGINT
        if (!next.is_small()) [[unlikely]] {
            store_global(n, stored_global(next));
            return;
        }
#endif
        if (detail::word_ref(*reinterpret_cast<W*>(&n)).compare_exchange_strong(from, to, std::memory_order_relaxed))
            return;
    }
#else
    n = n + Int(1);
#endif
}
// An optional module variable a test found not None, read again: false, a TypeError pending, where another
// thread has stored None since.
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool still_object(T v, const char* name)
{
    if (v == nullptr) [[unlikely]]
        raise_built(FaultKind::TypeError, [&] { return std::string("name '") + name + "' is None: another thread changed it"; });
    return v != nullptr;
}

// A step of the collector's work, when no script code runs (script_depth() == 0; false, and
// nothing done, otherwise): snakehead::gc::collect_step(). Called between frames, on the thread that runs the program: on another
// it takes a step of that thread's own heap alone, and the heap that threads share is not collected by it.
bool collect_step();
// The same for a host with a time to give, a part of a frame: about `ns` nanoseconds at most, however much
// is live or was allocated (snakehead::gc::collect_within(): a host that gives too little sees the heap
// grow); then the closes of the generators it found dropped.
bool collect_within(std::int64_t ns);
// The same from the program itself (snakehead.collect_for(us)): true where nothing is left to do.
// Where a reference may be in no root (under a host's entry, in a method the runtime calls) it does
// nothing: false.
SNAKEHEAD_RAISES bool collect_for(Int us);
namespace detail {
// Times what the collector does until it ends; one inside another is a part of it. A piece that turns out to
// have done nothing is dropped.
class PauseTimer {
public:
    PauseTimer() noexcept;
    SNAKEHEAD_INLINE ~PauseTimer() { end(); }
    PauseTimer(const PauseTimer&) = delete;
    PauseTimer& operator=(const PauseTimer&) = delete;
    void end() noexcept;
    void drop() noexcept;
    // The end, dropped where it took less than `least` nanoseconds.
    void end_of(std::int64_t least) noexcept;

private:
    std::int64_t began_ = -1;   // -1: not timed
};
// Whether a mark or a sweep of this thread's heap, or of the shared one, is under way.
bool collecting() noexcept;
}  // namespace detail

// A whole collection at once (a mark under way is finished first); false when script code runs.
// Both close the generators the collector handed over afterwards (close_dropped_generators).
bool collect();
// Asks for a whole collection at compiled code's next safe point (a job's or a stand-alone program's:
// under a host, as with any step there, nothing is done before the host collects): for a program out
// of something that finalizers give back, as io's open() is of descriptors.
void request_collection() noexcept;

// The generators a collection found dropped while suspended where a cleanup waits (a try with a
// finally, a with, ...), which the collector keeps and hands over instead of freeing: each one
// closed now, its cleanups run (SPEC.md 5.2 A8), the last one made first; how many. At script
// depth 0 (nothing done otherwise), outside the collector's pause. collect_step() and collect()
// call it; a host that runs the collector itself (snakehead::gc::collect_until) calls it when it
// chooses. After a fatal error none is closed (4.4).
std::size_t close_dropped_generators();

// Work a finalizer leaves for after the collection: a destructor of ffi.gc's (ffi.cpp), which may wait
// and, where C calls the program back, allocate and run script code. A finalizer puts it on its
// thread's list, and the list is run, the last one put there first, outside the collector: what runs
// no script code after the step of compiled code's safe point that found it; what may, where script code
// may run: with the dropped generators above, and before a call of a C function in a program that has
// functions C calls. A thread that ends runs what it has.
struct Cleanup {
    Cleanup* next = nullptr;
    void (*run)(Cleanup* c) = nullptr;   // does the work, and frees c
    bool calls_script = false;
};
namespace detail {
void defer_cleanup(Cleanup* c) noexcept;       // from a finalizer: no allocation, no lock
void note_cleanup() noexcept;                  // this thread makes an object that will leave one
bool cleanups_wait(bool script) noexcept;
void run_cleanups(bool script);                // those that run no script code, or those that may
void run_all_cleanups();                       // both, at script depth 0
void finish_cleanups();                        // a thread's or a job's end: what a collection finds, too
void hand_over_cleanups() noexcept;            // what is left when a thread is gone: any thread's
extern void (*end_cleanups)();                 // the program's end: those of objects still reached
}  // namespace detail

// The close of a generator of another kind than the runtime's (the register VM's, whose
// objects are no IteratorBase): for objects of `type`, close_dropped_generators and
// close_suspended_generators call `close(o, run)`, which closes it (run: its cleanups run) or
// only marks it finished (not run: past the budget, or after a fatal error).
void set_generator_closer(const snakehead::gc::Type* type, void (*close)(snakehead::gc::Object* o, bool run));

// The end of a program: every generator still suspended where a cleanup waits is closed, so a
// stand-alone run prints what CPython prints at its end. First the dropped ones (a whole
// collection finds them; run until none is left), then the ones still reached, in the order they
// were made. run_main calls it when main returns, after the report of an uncaught exception and
// on SystemExit; not after a fatal error. A host calls it when it chooses (at script depth 0).
void close_suspended_generators();
namespace detail {
// A suspended generator closed (run: its cleanups run), or only marked finished: for the register VM, which closes its own, and meets
// those of the C++ that it has loaded.
void close_kept(snakehead::gc::Object* o, bool run);
#if defined(SNAKEHEAD_THREADS)
// A thread's end: the generators its heap holds that nothing reaches any more, suspended where a
// cleanup waits, closed (threads.cpp); those a shared object holds are not.
void close_unreached_generators();
#endif
}  // namespace detail

// Test mode (specification 8): each step marks one object, and each mark is checked against a
// stop-the-world mark of the same heap before the sweep (stops the program if it missed one).
void gc_test_mode(bool on);

// -- container storage in the heap ---------------------------------------------------------

namespace detail {

// A block of a container's elements, a heap object of its own: its owner (a list, a dict)
// marks it and traces the elements, so it needs no trace function, and the collector frees it
// when its owner grew out of it or died. Its bytes follow this header.
struct Buffer : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
};
inline constexpr std::size_t buffer_header = 16;
// (its bytes are the caller's to write before the collector reads them; `zeroed`: all 0)
void* new_buffer(std::size_t bytes, bool zeroed = false);
// one that is not cleared, where it is large: whoever has it reads nothing that was not written
void* new_buffer_unfilled(std::size_t bytes);

// The most bytes the runtime asks for in one request: the collector's reserved range, and at most
// half of size_t's range, so that a header added to it, and a capacity doubled, still fit (on a
// 32-bit target the range is 2**32 bytes, which size_t cannot hold). Its arguments are given so
// that a test can try a 32-bit target's figures on a 64-bit one.
inline constexpr std::uint64_t own_bytes_limit(std::uint64_t space, std::uint64_t size_max)
{
    return space < size_max / 2 ? space : size_max / 2;
}
inline constexpr std::uint64_t max_own_bytes = own_bytes_limit(snakehead::gc::space_bytes, SIZE_MAX);
// (the compiler takes a container's length to be at most this: Ranges.len_bound)
static_assert(snakehead::gc::space_bytes <= std::uint64_t{1} << 48, "a length fits the compiler's bound of len()");
static_assert(max_own_bytes <= SIZE_MAX / 2, "a request and its header fit in size_t");
// A container's new capacity in elements of `elem` bytes: doubling, at least `need` and 4, at most
// max bytes (own_bytes_limit); 0 when `need` itself is past it.
inline constexpr std::uint64_t grown_capacity(std::uint64_t capacity, std::uint64_t need, std::uint64_t elem, std::uint64_t max)
{
    const std::uint64_t most = max / elem;
    if (need > most)
        return 0;
    std::uint64_t c = capacity > most / 2 ? most : capacity * 2;
    if (c < need)
        c = need;
    const std::uint64_t floor = most < 4 ? most : 4;
    return c < floor ? floor : c;
}

// A container's elements, growing as std::vector does but in Buffers on the script heap: the
// collector counts them (pacing), running out of memory is the fatal error (4.3), and the owner
// needs no finalizer. Growing allocates the new block first, so a fault leaves it unchanged;
// the old block stays valid until the next collection (a reference into it stays readable
// while the statement that made it runs). Elements have no destructors.
//
// A word of a container that a read without its lock may look at, written (the lock held): with
// release, so that who sees it sees the lock's word taken, and the object it refers to whole.
template <class T>
SNAKEHEAD_INLINE void write_whole(T& at, const T& v) noexcept
{
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    using W = typename WordOf<sizeof(T)>::type;
    W w;
    std::memcpy(&w, static_cast<const void*>(&v), sizeof w);
    word_ref(*reinterpret_cast<W*>(&at)).store(w, std::memory_order_release);
#else
    ::new (static_cast<void*>(&at)) T(v);
#endif
}

// Hides (a list's, in a program with threads): of a shared container size_ and capacity_ are 0 from its promotion on, so
// that the tests every operation makes (an index's bound, a loop's end, room for one more) fail, and the way for
// that asks whether the list is shared. An operation of a list that is not asks nothing. Its length is then
// in behind_, 0 before, and its capacity in the block, so that size() and capacity() are right of both. Nobody
// writes size_ and capacity_ after the promotion, which the list's one thread does before another can reach it.
// But for an open one (docs/design/threads-gc.md section 17): it shows its length again, in size_ and behind_ both, and capacity_ is
// still 0, which says that it is shared.
//
// Goes (the items of dynamic code's lists): one that may become a typed list's in the same object (list<Any>::go). Its first words are the typed
// one's then, and its own length, 0 then, and its capacity come after those: so each side finds what it looks for at its place, with no test. The
// capacity says that it is so, and for whom: less than 0, it is the address of what an Any has for the typed list.
// The VM's (vm.cpp, `aside`): the same words for both, and one more, which says what the capacity says here. Its length, as this class gives it, is 0
// then, so that what reads it as a list of Anys and does not ask finds it empty. (What writes it in place and is no method of this asks for its type)
template <class T, bool Goes>
struct HeapVecWords {
protected:
    static constexpr bool aside = false;
    T* data_ = nullptr;
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
    // (hides: the block is where data_ is less its header, as nothing moves in a program with threads)
    union {
        Object* buffer_ = nullptr;
        std::size_t behind_;
    };
};
template <class T>
struct HeapVecWords<T, true> {
protected:
    static constexpr bool aside = false;
    T* data_ = nullptr;
    std::size_t typed_size_ = 0;
    std::size_t typed_capacity_ = 0;
    union {
        Object* buffer_ = nullptr;
        std::size_t behind_;
    };
    std::size_t size_ = 0;
    std::size_t capacity_ = 0;
};
template <class T, bool Hides = false, bool Goes = false>
class HeapVec : HeapVecWords<T, Goes> {
    static_assert(std::is_trivially_destructible_v<T>, "a container element has no destructor");
    using Words = HeapVecWords<T, Goes>;
    using Words::behind_;
    using Words::buffer_;
    using Words::capacity_;
    using Words::data_;
    using Words::size_;
    using Words::aside;

public:
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    static constexpr bool hides = Hides;
#else
    static constexpr bool hides = false;
#endif

    HeapVec() = default;
    HeapVec(const HeapVec&) = delete;
    HeapVec& operator=(const HeapVec&) = delete;

    T* begin() { return data_; }
    T* end() { return data_ + size(); }
    const T* begin() const { return data_; }
    const T* end() const { return data_ + size(); }
    std::size_t size() const
    {
        if constexpr (hides)
            return capacity_ != 0 ? size_ : behind_;   // (a tracer asks while another thread hides the length that an open one shows)
        else if constexpr (aside)
            return gone() ? 0 : size_;
        else
            return size_;
    }
    bool empty() const { return size() == 0; }
    // What an operation tests first: 0 of a shared list, whatever it holds.
    // (of an open one: what the block is and holds is read after it)
    SNAKEHEAD_INLINE std::size_t shown_size() const
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (hides)
            return word_ref(const_cast<std::size_t&>(size_)).load(std::memory_order_acquire);
#endif
        if constexpr (aside)
            return gone() ? 0 : size_;
        return size_;
    }
    SNAKEHEAD_INLINE bool shown_full() const
    {
        if constexpr (Goes)
            return static_cast<std::ptrdiff_t>(shown_size()) >= static_cast<std::ptrdiff_t>(load_word(capacity_));
        else if constexpr (aside)
            return gone() || size_ >= capacity_;
        else
            return shown_size() >= capacity_;
    }
    // Whether one that shows a length does so because it is open
    SNAKEHEAD_INLINE bool open_to_all() const
    {
        if constexpr (hides)
            return load_word(capacity_) == 0;
        else
            return false;
    }
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // (the lock held)
    void open() noexcept
    {
        static_assert(hides);
        if (hidden())
            word_ref(size_).store(behind_, std::memory_order_release);
    }
    // Where size_ is, for the function that closes a list and knows its elements' type no more (threads.cpp)
    static std::size_t shown_at() { return static_cast<std::size_t>(reinterpret_cast<const char*>(&reinterpret_cast<const HeapVec*>(64)->size_) - reinterpret_cast<const char*>(64)); }
#endif
    void hide() noexcept
    {
        if (data_ == nullptr || hidden())
            return;
        block_capacity() = capacity_;
        behind_ = size_;
        size_ = 0;
        capacity_ = 0;
    }
    // what it has room for; it never gives a block back, so a HeapVec that has ever held an
    // element keeps one (list.sort's test of a change: list.hpp)
    std::size_t capacity() const
    {
        if constexpr (hides)
            if (hidden())
                return block_capacity();
        if constexpr (Goes || aside)
            if (gone()) [[unlikely]]
                return 0;
        return capacity_;
    }
    // An element, to read; with threads no way to store one that refers to something, as whoever does has
    // to publish it: in_place() is for one who did, or who changes what is no reference.
#if defined(SNAKEHEAD_THREADS)
    std::conditional_t<std::is_arithmetic_v<T>, T&, const T&> operator[](std::size_t i) { return data_[i]; }
#else
    T& operator[](std::size_t i) { return data_[i]; }
#endif
    const T& operator[](std::size_t i) const { return data_[i]; }
    T& in_place(std::size_t i) { return data_[i]; }
    T& back() { return data_[size() - 1]; }

    void reserve(std::size_t n, bool zeroed = false)
    {
        if (n > capacity())
            grow(n, zeroed);
    }
    // ... for elements that assign() or push_back() writes: what is past them is not 0, as assign_zero() has it
    void reserve_unfilled(std::size_t n)
    {
        if (n > capacity())
            grow<false>(n);
    }
    void push_back(const T& v)
    {
        const T copy = v;   // v may be an element: copied before a grow moves them
        if (size() == capacity())
            grow<false>(size() + 1);
        publish(&copy, &copy + 1);
        write_item(data_ + size(), copy);
        write_size(size() + 1);
    }
    // (of a container that no other thread reaches: nothing to publish, and nobody else reads)
    void push_back_unshared(const T& v)
    {
        const T copy = v;
        if (size_ >= capacity_) [[unlikely]]
            grow(size_ + 1);
        ::new (static_cast<void*>(data_ + size_)) T(copy);
        ++size_;
    }
    // (the same, where shown_full() said no)
    SNAKEHEAD_INLINE void push_back_room(const T& v)
    {
        ::new (static_cast<void*>(data_ + size_)) T(v);
        ++size_;
    }
    // One more at the end of a shared one, published already, if there is room (the lock held)
    SNAKEHEAD_INLINE bool append_room(const T& v)
    {
        const std::size_t n = size();
        if (n >= capacity()) [[unlikely]]
            return false;
        write_item(data_ + n, v);
        write_size(n + 1);
        return true;
    }
    void pop_back_unshared() { --size_; }
    void pop_back() { write_size(size() - 1); }
    void clear() { write_size(0); }
    T* insert(T* pos, const T& v)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        const T* one = &v;
        insert(pos, one, one + 1);
        return data_ + at;
    }
    template <class It>
    void insert(T* pos, It first, It last)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        if (overlaps(first, last)) {   // this one's own elements: copied out first
            const std::vector<T> copy(first, last);
            insert(data_ + at, copy.data(), copy.data() + copy.size());
            return;
        }
        const auto n = static_cast<std::size_t>(std::distance(first, last));
        if (n == 0)
            return;
        if (size() + n > capacity())
            grow(size() + n);
        publish(first, last);
        if constexpr (by_bytes && std::is_pointer_v<It>) {
            if constexpr (std::is_same_v<std::remove_cv_t<std::remove_pointer_t<It>>, T>) {
                move_items(data_ + at + n, data_ + at, size() - at);
                move_items(data_ + at, first, n);
                write_size(size() + n);
                return;
            }
        }
        // from the top down: slots past the old end are made, the others assigned
        for (std::size_t k = size() + n; k-- > at;) {
            const T& from = k >= at + n ? data_[k - n] : first[static_cast<std::ptrdiff_t>(k - at)];
            write_item(data_ + k, from);
        }
        write_size(size() + n);
    }
    T* erase(T* pos)
    {
        const auto at = static_cast<std::size_t>(pos - data_);
        erase(at, 1);
        return data_ + at;
    }
    void erase(std::size_t at, std::size_t n)
    {
        shift_down(data_ + at, data_ + at + n, size() - at - n);
        write_size(size() - n);
    }
    // [first, first + n), of another HeapVec, over the elements from `at`
    void overwrite(std::size_t at, const T* first, std::size_t n)
    {
        publish(first, first + n);
        shift_down(data_ + at, first, n);
    }
    // whole elements, so that a read without the lock may look on
    void reverse()
    {
        for (std::size_t a = 0, b = size(); a + 1 < b; ++a) {
            const T other = data_[--b];
            write_item(data_ + b, data_[a]);
            write_item(data_ + a, other);
        }
    }
    const Object* block() const { return the_block(); }
    template <class Pred>
    void erase_if(Pred dead)
    {
        std::size_t kept = 0;
        for (std::size_t k = 0; k < size(); k++)
            if (!dead(data_[k])) {
                if (kept != k)
                    write_item(data_ + kept, data_[k]);
                ++kept;
            }
        write_size(kept);
    }
    template <class It>
    void assign(It first, It last)
    {
        if (overlaps(first, last)) {
            const std::vector<T> copy(first, last);
            assign_others(copy.data(), copy.data() + copy.size());
        }
        else
            assign_others(first, last);
    }
    // ... of elements that are not this one's own
    template <class It>
    void assign_others(It first, It last)
    {
        write_size(0);
        reserve_unfilled(static_cast<std::size_t>(std::distance(first, last)));
        publish(first, last);
        if constexpr (by_bytes && std::is_pointer_v<It>) {
            if constexpr (std::is_same_v<std::remove_cv_t<std::remove_pointer_t<It>>, T>) {
                move_items(data_, first, static_cast<std::size_t>(last - first));
                write_size(static_cast<std::size_t>(last - first));
                return;
            }
        }
        std::size_t at = 0;
        for (It x = first; x != last; ++x)
            write_item(data_ + at++, *x);
        write_size(at);
    }
    void assign(std::size_t n, const T& v)
    {
        const T copy = v;
        write_size(0);
        reserve(n);
        if (n != 0)
            publish(&copy, &copy + 1);
        for (std::size_t k = 0; k < n; k++)
            write_item(data_ + k, copy);
        write_size(n);
    }

    // n elements whose bytes are all 0 (they refer to nothing): a new block is so already where threads read it (new_buffer)
    void assign_zero(std::size_t n)
    {
        write_size(0);
        if (n > capacity()) {
            grow(n);
#if !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY)
            std::memset(static_cast<void*>(data_), 0, n * sizeof(T));
#endif
        } else {
            const T none{};
            for (std::size_t k = 0; k < n; k++)
                write_item(data_ + k, none);
        }
        write_size(n);
    }

    // n elements v of a list just made with room for them (list<T>::with_room(n, true)), whose place is all 0
    SNAKEHEAD_INLINE void fill_new(std::size_t n, const T& v)
    {
        if constexpr (std::is_trivially_copyable_v<T> && (sizeof(T) == 8 || sizeof(T) == 16)) {
            std::uint64_t words[sizeof(T) / 8];
            std::memcpy(words, static_cast<const void*>(&v), sizeof(T));
            if ((words[0] | words[sizeof(T) / 8 - 1]) == 0) {
                write_size(n);
                return;
            }
        }
        assign(n, v);
    }

    // the block, and the elements' pointer into it, which a moving collector's update of
    // buffer_ leaves behind (docs/design/moving_gc.md, 4.2). Called after the elements are
    // traced: a compaction updates the fields before it moves the blocks, so the elements are
    // still read where the block is now, through the old data_.
    void trace_buffer(Tracer& t) const
    {
        if constexpr (hides) {
            Object* b = the_block();
            t.edge(b);
            return;
        }
        Object* const before = buffer_;
        if (before == nullptr)   // (nothing yet, or the elements inside the object: start_inside)
            return;
        t.edge(buffer_);
        if (buffer_ != before)
            const_cast<HeapVec*>(this)->data_ = reinterpret_cast<T*>(reinterpret_cast<char*>(buffer_) + buffer_header);
    }

    // the block shaded, where another's storage was taken in (swap) while a mark is under way
    void shade_buffer() const { snakehead::gc::shade(the_block()); }

    // The elements' place is in the object that has this, right after it, until it grows (list<T>::with_room): no block, then
    void start_inside(T* place, std::size_t room) noexcept
    {
        data_ = place;
        capacity_ = room;
    }

    // (the one that has this was moved: elements inside it moved along; runtime/src/gc/gc.cpp, "moving the young")
    void relocated(std::ptrdiff_t by) noexcept
    {
        if (buffer_ == nullptr && data_ != nullptr)
            data_ = reinterpret_cast<T*>(reinterpret_cast<char*>(data_) + by);
    }

    // the blocks exchanged (list.sort(key=...) sets a list's elements aside: list.hpp)
    void swap(HeapVec& other)
    {
#if defined(SNAKEHEAD_ITEMS_INSIDE)
        for (HeapVec* const v : {this, &other})
            if (v->buffer_ == nullptr && v->data_ != nullptr)
                v->grow(v->capacity_);
#endif
        if constexpr (hides) {
            T* const data = data_;
            T* const others = other.data_;
            const std::size_t size = this->size(), room = capacity(), others_size = other.size(), others_room = other.capacity();
            take_block(others, others_size, others_room);
            other.take_block(data, size, room);
        } else {
            std::swap(buffer_, other.buffer_);
            T* const data = data_;
            write_data(other.data_);
            other.write_data(data);
            const std::size_t size = size_;
            write_size(other.size_);
            other.write_size(size);
            std::swap(capacity_, other.capacity_);
        }
        publish_all();
        other.publish_all();
    }

    // -- Goes, or aside (the holder's lock held, but for gone() and gone_to()) --
    SNAKEHEAD_INLINE bool gone() const requires(Goes || aside) { return static_cast<std::ptrdiff_t>(load_word(gone_word())) < 0; }
    // What an Any has for the typed list; null: it is not gone
    SNAKEHEAD_INLINE Object* gone_to() const requires(Goes || aside)
    {
        const std::size_t w = load_word(gone_word());
        return static_cast<std::ptrdiff_t>(w) < 0 ? reinterpret_cast<Object*>(static_cast<std::uintptr_t>(w << 1)) : nullptr;
    }
    // No elements and no block, and the words that a typed list has are empty too
    void go(Object* to) requires(Goes || aside)
    {
        empty_words();
        write_word(gone_word(), static_cast<std::size_t>(reinterpret_cast<std::uintptr_t>(to)) >> 1 | ~(SIZE_MAX >> 1));
    }
    // While it is not gone, that word, or the first of those that a typed list has, says what kinds of values went out of it (dyn::Kinds)
    SNAKEHEAD_INLINE const dyn::Kinds* left() const requires(Goes || aside)
    {
        return gone() ? nullptr : reinterpret_cast<const dyn::Kinds*>(static_cast<std::uintptr_t>(load_word(const_cast<HeapVec*>(this)->left_word())));
    }
    void set_left(const dyn::Kinds* k) requires(Goes || aside) { write_word(left_word(), static_cast<std::size_t>(reinterpret_cast<std::uintptr_t>(k))); }
    // (aside) The word itself, and 0 in its place while an operation is done on the items as they are
    std::size_t lift() requires(aside) { return std::exchange(this->aside_, 0); }
    void put_back(std::size_t w) requires(aside) { this->aside_ = w; }
    void come_back() requires(Goes || aside)
    {
        write_word(gone_word(), 0);
        empty_words();
    }
    void trace_gone_to(Tracer& t) const requires(Goes || aside)
    {
        Object* const before = gone_to();
        Object* now = before;
        if (now == nullptr)
            return;
        t.edge(now);
        if (now != before)   // (moved)
            const_cast<HeapVec*>(this)->gone_word() = static_cast<std::size_t>(reinterpret_cast<std::uintptr_t>(now)) >> 1 | ~(SIZE_MAX >> 1);
    }

#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
    // What a read without the holder's lock loads (list::item_shared): each by itself; that they belong
    // together the count beside the lock says.
    const T* data_now() const { return reinterpret_cast<const T*>(word_ref(const_cast<std::uintptr_t&>(reinterpret_cast<const std::uintptr_t&>(data_))).load(std::memory_order_acquire)); }
    std::size_t size_now() const
    {
        if constexpr (Goes)
            if (gone()) [[unlikely]]   // (the word is the typed list's)
                return 0;
        if constexpr (hides)   // (of a shared one: size_ stays 0)
            return word_ref(const_cast<std::size_t&>(behind_)).load(std::memory_order_acquire);
        else
            return word_ref(const_cast<std::size_t&>(size_)).load(std::memory_order_acquire);
    }
#endif

    // An element and the length written, for a read without the lock to see one value or the other
    // (whole_item: an element of several words that such a read looks at writes itself, word by word).
    static constexpr bool whole_item = requires(T* at, const T& v) { T::write_whole(at, v); };
    void write_item(T* at, const T& v)
    {
        if constexpr (one_word<T>) {
            write_whole(*at, v);
            return;
        } else if constexpr (whole_item) {
            T::write_whole(at, v);
            return;
        }
        ::new (static_cast<void*>(at)) T(v);
    }
    void write_size(std::size_t n)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (hides) {
            if (hidden()) {
                word_ref(behind_).store(n, std::memory_order_release);
                if (size_ != 0) [[unlikely]]   // (open when a cycle gave it back to its thread: no other reaches it)
                    size_ = 0;
            } else if (data_ != nullptr)   // (without a block it is 0, and a shared one's size_ is not written)
                size_ = n;
            return;
        }
        word_ref(size_).store(n, std::memory_order_release);
#else
        size_ = n;
#endif
    }

private:
    // (a word that is read with no lock while another thread may write it)
    static SNAKEHEAD_INLINE std::size_t load_word(const std::size_t& w)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (Goes)
            return word_ref(const_cast<std::size_t&>(w)).load(std::memory_order_acquire);
#endif
        return w;
    }
    static void write_word(std::size_t& w, std::size_t v)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        word_ref(w).store(v, std::memory_order_release);
#else
        w = v;
#endif
    }
    std::size_t& left_word() requires(Goes || aside)
    {
        if constexpr (Goes)
            return this->typed_size_;
        else
            return this->aside_;
    }
    std::size_t& gone_word() requires(Goes || aside)
    {
        if constexpr (Goes)
            return capacity_;
        else
            return this->aside_;
    }
    const std::size_t& gone_word() const requires(Goes || aside) { return const_cast<HeapVec*>(this)->gone_word(); }
    void empty_words() requires(Goes || aside)
    {
        write_word(size_, 0);
        write_data(nullptr);
        if constexpr (Goes) {
            write_word(this->typed_size_, 0);
            this->typed_capacity_ = 0;
        } else {
            capacity_ = 0;
        }
        if constexpr (hides)
            write_word(behind_, 0);
        else
            buffer_ = nullptr;
    }
    // hides: whether it is a shared container's that has a block
    bool hidden() const { return capacity_ == 0 && data_ != nullptr; }
    std::size_t& block_capacity() const { return *reinterpret_cast<std::size_t*>(reinterpret_cast<char*>(data_) - buffer_header + sizeof(Object)); }
    Object* the_block() const
    {
        if constexpr (hides)
            return data_ == nullptr ? nullptr : reinterpret_cast<Object*>(reinterpret_cast<char*>(data_) - buffer_header);
        else
            return buffer_;
    }
    // hides: another block, with n elements and room for so many
    void take_block(T* data, std::size_t n, std::size_t room)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        const bool shared = snakehead::gc::shared_at(this);
        write_data(data);
        if (data != nullptr)
            block_capacity() = room;
        if (shared) {   // (size_ and capacity_ are 0 and stay so)
            word_ref(behind_).store(n, std::memory_order_release);
        } else {
            capacity_ = room;
            size_ = n;
            behind_ = 0;   // (one that a cycle gave back to its thread shows itself again)
        }
#else
        (void)data, (void)n, (void)room;
#endif
    }
    void write_data(T* data)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        word_ref(reinterpret_cast<std::uintptr_t&>(data_)).store(reinterpret_cast<std::uintptr_t>(data), std::memory_order_release);
#else
        data_ = data;
#endif
    }
    // Elements whose copy is a copy of their bytes (an int, a str, an object, a pair of them)
    // are moved in one go. (A std::pair's assignment is its own, but its copy constructor is not.)
    static constexpr bool by_bytes = std::is_trivially_copy_constructible_v<T>;
    void move_items(T* to, const T* from, std::size_t n)
    {
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        if constexpr (one_word<T> || whole_item)
            if (to >= data_ && to < data_ + capacity() && shared_now(this)) [[unlikely]] {   // (read without the lock)
                if (to <= from)
                    for (std::size_t k = 0; k < n; ++k)
                        write_item(to + k, from[k]);
                else
                    for (std::size_t k = n; k-- > 0;)
                        write_item(to + k, from[k]);
                return;
            }
#endif
        if (n != 0)
            std::memmove(static_cast<void*>(to), static_cast<const void*>(from), n * sizeof(T));
    }

    // n elements from `from` on, to `to`, which is no place after `from` in this block
    void shift_down(T* to, const T* from, std::size_t n)
    {
        if constexpr (by_bytes)
            move_items(to, from, n);
        else
            for (std::size_t k = 0; k < n; ++k)
                write_item(to + k, from[k]);
    }

    // T7's store entry (stored()): when the holder is shared, the elements [first, last) about
    // to be stored, before they are; publish_block, a block about to be the holder's. Each
    // operation that brings elements in calls them; one that only moves them (erase, sort's
    // permutation) need not. A HeapVec is a member of its holder: its own address is inside it.
    template <class It>
    void publish([[maybe_unused]] It first, [[maybe_unused]] It last)
    {
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
        // (an element with no trace of its own, a table's entry, its owner publishes: Table::insert)
        if constexpr (requires(Tracer& t, const T& v) { trace(t, v); })
            if (snakehead::gc::shared_at(this)) [[unlikely]]
                for (It x = first; x != last; ++x)
                    detail::publish(*x);
#endif
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        // (what refers to nothing is nothing to it; an element with no trace of its own, its owner said: Table::insert)
        if constexpr (std::is_arithmetic_v<T> || std::is_enum_v<T> || !requires(Tracer& t, const T& v) { trace(t, v); })
            return;
#endif
        snakehead::gc::changed(this);
    }
    void publish_block([[maybe_unused]] Object* block)
    {
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
        snakehead::gc::publish_at(this, block);
#endif
        snakehead::gc::changed(this);
    }
    void publish_all()
    {
        publish_block(the_block());
        publish(data_, data_ + size());
    }

    // a range of this one's own elements (they move as it grows or shifts)
    template <class It>
    bool overlaps(It first, It last) const
    {
        if constexpr (std::is_convertible_v<It, const T*>)
            return first != last && static_cast<const T*>(first) < data_ + size() && static_cast<const T*>(last) > data_;
        else
            return false;
    }

    // Clear=false: for elements that are written before anyone reads them, `zeroed`: all of it 0 (assign_zero)
    template <bool Clear = true>
    void grow(std::size_t need, bool zeroed = false)
    {
        // (overflow-safe: past max_own_bytes the heap could never hold it, the fatal error)
        const auto room = static_cast<std::size_t>(grown_capacity(capacity(), need, sizeof(T), max_own_bytes));
        if (room == 0) [[unlikely]]
            gc_failed(snakehead::gc::Status::out_of_memory);
        auto* block = static_cast<char*>(Clear || !by_bytes ? new_buffer(room * sizeof(T), zeroed) : new_buffer_unfilled(room * sizeof(T)));   // (what is past the elements is never read)
        auto* data = reinterpret_cast<T*>(block + buffer_header);
        publish_block(reinterpret_cast<Object*>(block));  // (its elements are published already)
        if constexpr (by_bytes)
            move_items(data, data_, size());
        else
            for (std::size_t k = 0; k < size(); k++)
                ::new (static_cast<void*>(data + k)) T(data_[k]);
        if constexpr (hides) {
            take_block(data, size(), room);
        } else {
            buffer_ = reinterpret_cast<Object*>(block);
            write_data(data);
            capacity_ = room;
        }
    }
};

}  // namespace detail

// An object's identity number, id(): the collector's (snakehead::gc::identity). In a program with
// threads, its address: the shared heap's collector moves nothing, an object keeps its address when
// it is promoted and when its thread ends, and no table is shared. (So too in a build with T7's store entry
// alone, whose module variables hold promoted objects.) The collector's own identity() knows no
// promoted object: whoever hashes or compares by identity asks here.
SNAKEHEAD_INLINE snakehead::gc::Status object_identity(const snakehead::gc::Object* o, std::uint64_t* out)
{
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_STORE_ENTRY)
    *out = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(o));
    return snakehead::gc::Status::ok;
#else
    return snakehead::gc::identity(o, out);
#endif
}

// The heap after the last collection: collections, live_objects, live_bytes, pages.
using HeapStats = snakehead::gc::Stats;
HeapStats heap_stats();

// -- memory (SPEC.md 4.3) ---------------------------------------------------------------------
//
// Script code cannot catch the heap running out: exhaustion is the fatal error (Fatal::memory,
// 4.4). Two cases are catchable, the same on every target, checked before anything is allocated:
// the OverflowError of CPython's own size check (a repeated str or bytes longer than 2**63 - 1),
// and a MemoryError for one request above max_request bytes, judged on the bytes 64-bit CPython
// would ask for (8 per list element; 1, 2 or 4 per code point of a str), not on what Snakehead's
// representation needs, so that the answer is the same on every target.

inline constexpr std::uint64_t max_request = std::uint64_t(1) << 60;

// count * unit, or UINT64_MAX when it does not fit in 64 bits
inline constexpr std::uint64_t request_bytes(std::uint64_t count, std::uint64_t unit)
{
    return unit != 0 && count > UINT64_MAX / unit ? UINT64_MAX : count * unit;
}

namespace detail {
// above max_request: MemoryError (no message, as CPython's PyErr_NoMemory), left pending; otherwise the fatal
// error (the request is larger than the heap can ever hold)
SNAKEHEAD_COLD void request_refused(std::uint64_t cpython_bytes);
}  // namespace detail

// One request's size check: `cpython_bytes` as 64-bit CPython asks for them, `own_bytes` what the
// runtime will ask for. Below both limits true: the allocation is tried, and a heap that
// cannot hold it is the fatal error too (8.1 item 2). False: the MemoryError is pending.
[[nodiscard]] SNAKEHEAD_INLINE bool check_request(std::uint64_t cpython_bytes, std::uint64_t own_bytes)
{
    if (cpython_bytes <= max_request && own_bytes <= detail::max_own_bytes) [[likely]]
        return true;
    detail::request_refused(cpython_bytes);
    return false;
}

// The low-memory warning (4.3): the heap's figures, and a callback the host sets, called at an
// idle point (script depth 0, outside the collector) once for each finished mark after which the
// live heap passed `fraction` of the limit the host set. No script code runs for it; the host
// turns it into its own event (a game drops caches). The limit only measures: the heap is not
// stopped at it.
struct MemoryFigures {
    std::uint64_t live_bytes = 0;   // live after the last finished mark
    std::uint64_t in_use = 0;       // live, plus allocated since that mark, plus the spares held
    std::uint64_t limit = 0;        // the host's limit (0: none set)
    std::uint64_t collections = 0;  // marks finished
    // Several threads: what their shared heap held after its last cycle and what came to it since, and its cycles.
    // What a thread shared of its own objects is in both live_bytes and shared_bytes: do not add them.
    std::uint64_t shared_bytes = 0;
    std::uint64_t shared_collections = 0;
    // One uninterrupted piece of the collector's work on this thread: a step, whoever asked for it (a safe
    // point of the program, the host), a whole collection where one was asked for, a stop of all the
    // threads this one stood in (also one it met at the end of a wait), or 10 microseconds or more of tracing a
    // shared container it changed while a cycle marked. Not the wait for a lock, which is mostly for other
    // threads' operations, nor the sharing of a large structure, which is no collection. 0 while there was none.
    std::int64_t last_pause_ns = 0;
    std::int64_t longest_pause_ns = 0;   // since the thread began
};
using LowMemoryFn = void (*)(const MemoryFigures& figures, void* data);

// The current thread's heap's figures.
MemoryFigures memory_figures();
// The same, one by one, as snakehead.heap_info() reads them (stdlib/_snakehead_heap.py); times in microseconds.
namespace heap {
Int live_bytes();
Int used_bytes();
Int collections();
Int shared_bytes();
Int shared_collections();
double last_pause();
double longest_pause();
// The program's own word on its collections (stdlib/gc.py). While they are held, no safe point takes a step
// of the collector's; what is asked for still collects: collect(), collect_for(), a host's calls and
// request_collection(). For all the threads of the program, not for its jobs, whose heaps are their own
// (the compiler refuses these in a job).
void hold(bool held) noexcept;
bool held() noexcept;
// A whole collection. Where a reference may be in no root (as collect_for()) it is made at the next safe
// point where none may.
SNAKEHEAD_RAISES void collect();
// gc.freeze(), after a whole collection, and what it kept given back (docs/design/freeze.md). With the incremental collector, whose
// steps are short whatever is alive, and in a build without SNAKEHEAD_GC_FREEZE they do no more than count.
SNAKEHEAD_RAISES void freeze();
void unfreeze() noexcept;
Int frozen() noexcept;
void keep_frozen() noexcept;   // (freeze() without its collection, which the VM makes itself)
}  // namespace heap
namespace detail {
// While one lives, the thread runs a job: held() is false there.
class JobCollections {
public:
    JobCollections() noexcept;
    ~JobCollections();
    JobCollections(const JobCollections&) = delete;
    JobCollections& operator=(const JobCollections&) = delete;
private:
    bool was_in_job_;
};
}  // namespace detail
// limit 0 or fn null: no warning. fraction is kept in (0, 1]. Set it before script code or jobs
// run (one setting for the process, not synchronised). The callback runs on the thread that
// called collect_step(), collect() or check_low_memory(), for that thread's heap; a collection it
// makes itself does not call it again. The limit is the host's figure, not the machine's: on a
// desktop the heap can run out (the fatal error) before any warning when the limit is set above
// the memory really available.
void set_low_memory(std::uint64_t limit, double fraction, LowMemoryFn fn, void* data = nullptr);
// At script depth 0: the callback, if a mark finished since the last check and the live heap
// passed the fraction; whether it was called. collect_step() and collect() call it; a host that
// runs the collector itself (snakehead::gc::collect_until) calls it after.
bool check_low_memory();

namespace detail {
// What an object in a frame refers to (at: its Object part), nothing before it has its type: one function for all types.
SNAKEHEAD_NOINLINE inline void trace_in_frame(const unsigned char* at, Tracer& t) noexcept
{
    const snakehead::gc::Type* type;
    std::memcpy(&type, at, sizeof type);
    if (type == nullptr)
        return;
    Object* o = reinterpret_cast<Object*>(const_cast<unsigned char*>(at));
    if (type->trace != nullptr)
        type->trace(o, t);
    else if (type->trace_range != nullptr)
        (void)type->trace_range(o, t, 0, ~std::uint64_t{0});
}
}  // namespace detail

// An object in its function's frame: the compiler proved it does not
// outlive the function, so it takes no heap allocation. make() builds it in place, as
// snakehead::make does on the heap; a loop may build again over the last one. No destructor, so a
// fatal error's longjmp may skip it (specification 4.3).
template <class T>
class stack {
public:
    template <class... Args>
    std::conditional_t<detail::has_init<T>, unbuilt<T>, T*> make(Args&&... args)
    {
        static_assert(std::is_trivially_destructible_v<T>, "an object in the frame has no destructor");
        static_assert(!detail::has_init<T> || sizeof...(Args) == 0,
                      "a class with an __init__ is made in two phases: snakehead::init(x_obj.make(), args...)");
        if constexpr (detail::made_whole<T>)
            return ::new (static_cast<void*>(storage_)) T(std::forward<Args>(args)...);
        // as snakehead::make: zeroed, its type in before the constructor runs (5.2 A1). No member
        // the program reads may rely on this zeroing, nor on the one value-initialisation (T())
        // requires: GCC (-flifetime-dse) takes the storage as indeterminate once a constructor
        // starts, and GCC 15 dropped both past a base class's user-provided constructor, under
        // a class with none of its own. Such a member zeroes itself (its
        // own initializer).
        // SNAKEHEAD_POISON_FRAMES (tests only: corpus_test.py --poison-frames) fills all but the
        // Object part with ones instead, so that a read relying on the zeroing shows on clang
        // too; the empty asm keeps GCC from dropping the fill as it drops the zeroing. No
        // collection runs while a compiled frame is live, so none sees the ones.
#if defined(SNAKEHEAD_POISON_FRAMES)
        std::memset(storage_, 0xff, sizeof storage_);
        std::memset(storage_ + detail::object_offset<T>, 0, sizeof(Object));
        asm volatile("" : : "r"(storage_) : "memory");
#else
        std::memset(storage_, 0, sizeof storage_);
#endif
        detail::typed_cell<T>(storage_);
        T* o = detail::construct_typed<T>(static_cast<void*>(storage_), std::forward<Args>(args)...);
        if constexpr (detail::has_init<T>)
            return unbuilt<T>{o};
        else
            return o;
    }

    // For the shadow stack (snakehead/gc/shadow.hpp): no type until make() writes one, so that a
    // collection before it traces nothing here; then the object's fields, through its type.
    SNAKEHEAD_INLINE void clear_type() noexcept
    {
        const snakehead::gc::Type* none = nullptr;
        std::memcpy(storage_ + detail::object_offset<T>, &none, sizeof none);
    }
    SNAKEHEAD_INLINE void trace_frame(Tracer& t) const noexcept { detail::trace_in_frame(storage_ + detail::object_offset<T>, t); }

private:
    alignas(T) unsigned char storage_[sizeof(T)];
};

// A u64 read as an int, where an int is needed (u64 arithmetic, comparisons and printing keep
// the u64): one above the largest int of a fixed size is an OverflowError where it is read
// (specification 3.3).
// fits_int is the test the generated code makes before the cast (SNK_REQUIRE): false with the
// OverflowError pending; widen_u64 the same as one call (0 with it pending).
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fits_int(std::uint64_t v)
{
    if (v > static_cast<std::uint64_t>(detail::word_max)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, detail::word_bits == 32 ? "a value above 2**31 - 1 does not fit in an int"
                                                                            : "a u64 value above 2**63 - 1 does not fit in an int"), false;
    return true;
}
// (an i64, with an int of 32 bits)
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool fits_int(std::int64_t v)
{
    if (!detail::word_holds(v)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "a value past 32 bits does not fit in an int"), false;
    return true;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::int64_t widen_u64(std::uint64_t v)
{
    return fits_int(v) ? static_cast<std::int64_t>(v) : 0;
}

// Two-phase construction (specification 4.2): an object of a class with an
// __init__, allocated by make<T>(), then its init_ runs; the caller checks snakehead::raised()
// after, as for any call.
template <class T, class... A>
SNAKEHEAD_INLINE T* init(unbuilt<T> u, A&&... args)
{
#if defined(SNAKEHEAD_SHARE_AT_CALL)
    detail::share_sometimes();
#endif
    u.object->init_(std::forward<A>(args)...);
    return u.object;
}

// The same for an __init__ that only stores its arguments: init_fresh_, whose stores need no barrier.
template <class T, class... A>
SNAKEHEAD_INLINE T* init_fresh(unbuilt<T> u, A&&... args)
{
#if defined(SNAKEHEAD_SHARE_AT_CALL)
    detail::share_sometimes();
#endif
    u.object->init_fresh_(std::forward<A>(args)...);
    return u.object;
}

// -- function values ----------------------------------------------------------------------
//
// A Callable is a snakehead::fn<R(A...)>: one pointer to a heap object that holds the callable
// (a closure's struct of captured values, or a function's address) and the function that calls it.
// Unlike std::function it has no destructor, so a fatal error's longjmp may skip a local holding one
// (specification 4.3), and the collector sees what it holds.
//
// The object has that function's address in it, and no virtual functions: a call reads one word, not two,
// its header is at the start of its cell (nothing to note of it: gc::adopt), and a closure needs no vtable.

namespace detail {
inline constexpr Descriptor function_descriptor{"function", nullptr, nullptr, nullptr, 0, Kind::Function};
}
template <class R, class... A>
struct FnObject : Object {
    using Code = R (*)(FnObject*, A...);
    const Code code;
    constexpr FnObject(const GcType* type, Code c) noexcept : Object(type), code(c) {}
};

template <class F, class R, class... A>
struct FnImpl final : FnObject<R, A...> {
    static constexpr bool stays_in_place = true;   // (while its code runs, what called it may hold it in no slot)
    static const GcType gc_type;
    static constexpr const Descriptor& descriptor = detail::function_descriptor;
    static constexpr bool made_whole = true;
    F f;
    constexpr explicit FnImpl(F callable) : FnObject<R, A...>(&gc_type, &call), f(callable) {}
    static R call(FnObject<R, A...>* self, A... a)
    {
        F& f = static_cast<FnImpl*>(self)->f;
        if constexpr (std::is_void_v<R>)
            (void)f(a...);   // (a function whose result its caller drops: a Thread's target)
        else
            return f(a...);
    }
    void trace_fields(Tracer& t) const
    {
        // (a closure's own trace_fields is a function of the program's: called, not copied here)
        if constexpr (requires { f.trace_fields(t); }) {
#if defined(__clang__)
            [[clang::noinline]]
#endif
            f.trace_fields(t);
        } else {
            trace(t, f);
        }
    }
};

// outside the class: FnImpl is complete only after its definition (MSVC insists)
template <class F, class R, class... A>
const GcType FnImpl<F, R, A...>::gc_type = heap_type<FnImpl<F, R, A...>>();

// A local variable a closure shares with its function (one that a closure assigns, by
// `nonlocal`, or reads after it changes): a heap cell, made once per call, that both refer to.
template <class T>
struct Cell final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    T value{};
    void trace_fields(Tracer& t) const { trace(t, value); }
};

template <class T>
const GcType Cell<T>::gc_type = heap_type<Cell<T>>();
template <class T>
const Descriptor Cell<T>::descriptor = detail::runtime_descriptor<Cell<T>>("cell");

// obj.method as a value: the object, read when the value is made, and the method, called
// through its pointer (virtually, as Python looks it up on the object). A frozen value
// dataclass is copied.
template <class T, class R, class... A>
struct BoundMethod {
    T* self;
    R (T::*method)(A...);
    R operator()(A... a) const { return (self->*method)(a...); }
    void trace_fields(Tracer& t) const { trace(t, self); }
};

template <class T, class R, class... A>
struct BoundValueMethod {
    T self;
    R (T::*method)(A...) const;
    R operator()(A... a) const { return (self.*method)(a...); }
    void trace_fields(Tracer& t) const { trace(t, self); }
};

template <class O, class T, class R, class... A>
BoundMethod<T, R, A...> bind_method(O* self, R (T::*method)(A...))
{
    return {self, method};
}

// (a field's object, `self.inner.ask`)
template <class O, class T, class R, class... A>
BoundMethod<T, R, A...> bind_method(const gc::Ref<O>& self, R (T::*method)(A...))
{
    return {static_cast<O*>(self), method};
}

template <class T, class R, class... A>
BoundValueMethod<T, R, A...> bind_method(const T& self, R (T::*method)(A...) const)
{
    return {self, method};
}

// A static method: the function alone (the object only chose it)
template <class O, class R, class... A>
auto bind_method(const O&, R (*method)(A...)) -> R (*)(A...)
{
    return method;
}

// A union value narrowed to some of its members (by isinstance() or `is None`) as the union of
// those members: the member it holds, which a narrowing proved is among them.
template <class T, class V>
struct variant_has;
template <class T, class... Ts>
struct variant_has<T, std::variant<Ts...>> : std::bool_constant<(std::is_same_v<T, Ts> || ...)> {};

namespace detail {
// The TypeError of a narrowed value that holds another type where it is read (SPEC.md 4.3 rows
// 10, 11 and 12), raised (pending; errors.cpp):
//   form narrowed: "[name: ]expected E, got G" (name: "field 'n' of 'C'", or null);
//   form overload: "name() returned G, but the overload chosen for this call gives E" (None for NoneType).
// G is object_name when it is not null (an object's class, NoneType), otherwise the index-th
// of names, the members' names as the compiler writes them ("int|str|NoneType").
enum class NarrowForm : std::uint8_t { narrowed, overload };
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_narrowed_type(NarrowForm form, const char* name, const char* expected, const char* names,
                                                         std::size_t index, const char* object_name);
// the class of the object a union holds (its own, a subclass's), or null for another member
template <class... Ts>
const char* held_object_name(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) -> const char* {
        if constexpr (std::is_pointer_v<std::decay_t<decltype(x)>>)
            return x != nullptr ? type_short_name(descriptor_of(x)) : "NoneType";
        else
            return nullptr;
    }, v);
}
}  // namespace detail

// A union (a local, or a field read again) narrowed to some of its members, as the union of
// those. A field may hold another member by then (a call since the test): union_holds is the
// test the generated code makes first (SNK_REQUIRE), false with a TypeError pending (4.3 row
// 10), its text from where (the field), expected (the narrowed members) and names (all of
// them); a local cannot hold another, and is not tested. union_cast is the cast, of a union
// that holds one of Target's members.
template <class Target, class... Ts>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool union_holds(const std::variant<Ts...>& v, const char* where, const char* expected,
                                                                 const char* names, detail::NarrowForm form = detail::NarrowForm::narrowed)
{
    static constexpr bool kept[] = {variant_has<Ts, Target>::value...};
    if (!kept[v.index()]) [[unlikely]]
        return detail::raise_narrowed_type(form, where, expected, names, v.index(), detail::held_object_name(v)), false;
    return true;
}
template <class Target, class... Ts>
SNAKEHEAD_INLINE Target union_cast(const std::variant<Ts...>& v)
{
    return std::visit([](const auto& x) -> Target {
        using X = std::decay_t<decltype(x)>;
        if constexpr (variant_has<X, Target>::value)
            return Target{std::in_place_type<X>, x};
        else
            return Target{};   // not reached: tested first
    }, v);
}
// A union as a union holding every one of its members (and maybe more): it cannot fail, which
// the compiler checks.
template <class Target, class... Ts>
Target widen_union(const std::variant<Ts...>& v)
{
    static_assert((variant_has<Ts, Target>::value && ...), "widen_union: a member the target union does not hold");
    return std::visit([](const auto& x) -> Target { return Target{std::in_place_type<std::decay_t<decltype(x)>>, x}; }, v);
}

// An overloaded function's implementation result (a union) as the union the chosen overload
// gives: union_holds<Target>(v, function, expected, names, NarrowForm::overload) first, another
// member a TypeError (4.3 row 12)

// None as a value of T, a type that holds it: a pointer, a union with None, Any, a function's, None's own.
template <class T>
SNAKEHEAD_INLINE T none_value()
{
    if constexpr (is_variant_v<T>)
        return T{std::in_place_type<std::monostate>};
    else
        return T{};
}

// In a generic class or function, whose T may be any type: x as a T | None, None as one, and the T of a T | None that is
// not None (Python's union is flat: where T holds None itself, its None is the None of T | None).
template <class T>
SNAKEHEAD_INLINE Optional<T> some_of(const T& x)
{
    if constexpr (std::is_same_v<Optional<T>, T>)
        return x;
    else if constexpr (is_variant_v<T>)
        return widen_union<Optional<T>>(x);
    else
        return Optional<T>{some, x};
}
template <class T>
SNAKEHEAD_INLINE Optional<T> none_of() { return none_value<Optional<T>>(); }
template <class T>
SNAKEHEAD_INLINE decltype(auto) value_of(const Optional<T>& v)
{
    if constexpr (std::is_same_v<Optional<T>, T>)
        return (v);
    else if constexpr (is_variant_v<T>)
        return union_cast<T>(v);
    else
        return (*std::get_if<0>(&v));
}

// t + u of two fixed tuples: their items joined in order. A pair is a std::pair in the
// generated code and a std::tuple in the result, except a two-item one, which is a pair.
template <class A, class B>
auto tuple_concat(const A& a, const B& b)
{
    auto t = std::tuple_cat(a, b);
    if constexpr (std::tuple_size_v<decltype(t)> == 2)
        return std::pair{std::get<0>(t), std::get<1>(t)};
    else
        return t;
}

// A field narrowed by isinstance(), read again where it is used: whether it still holds member
// K, which the generated code tests before it reads it (*std::get_if<K>). A call since the test
// may have stored another member (Python's typing does not see it): false, a TypeError pending
// (SPEC.md 4.3 row 10), "field 'n' of 'C': expected T, got U" (where, expected, names: as
// union_holds's).
template <std::size_t K, class... Ts>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool holds_member(const std::variant<Ts...>& v, const char* where, const char* expected,
                                                                  const char* names)
{
    if (v.index() != K) [[unlikely]]
        return detail::raise_narrowed_type(detail::NarrowForm::narrowed, where, expected, names, v.index(), detail::held_object_name(v)), false;
    return true;
}

// ... and a T | None of a type parameter T, read again as a T: None by now is the TypeError, but for a T that holds None itself
// (int | None), one of whose values it is. An object's type and that or None are one C++ type here: the TypeError too.
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool holds_value(const Optional<T>& v, const char* where, const char* expected)
{
    if constexpr (!std::is_same_v<Optional<T>, T> || detail::none_is_null<T>) {
        if (v == none) [[unlikely]]
            return detail::raise_narrowed_type(detail::NarrowForm::narrowed, where, expected, nullptr, 0,
                                               detail::none_is_null<T> ? "NoneType (where T may be None itself, keep the value in a local)"
                                                                       : "NoneType"), false;
    }
    return true;
}

// The result of an overloaded function's implementation (its own, wider type) as what the
// overload called gives: one member of its union, or its object where it may be None. The
// implementation returning another is a TypeError (SPEC.md 4.3 row 12; CPython's typing does
// not check it): "f() returned U, but the overload chosen for this call gives T".
// (calls: the TypeError pending, the result the member's zero or null)
template <std::size_t K, class... Ts>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE auto overload_member(std::variant<Ts...> v, const char* function, const char* expected, const char* names)
{
    if (v.index() != K) [[unlikely]] {
        detail::raise_narrowed_type(detail::NarrowForm::overload, function, expected, names, v.index(), detail::held_object_name(v));
        return std::variant_alternative_t<K, std::variant<Ts...>>{};
    }
    return std::move(*std::get_if<K>(&v));
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE T* overload_not_none(T* p, const char* function, const char* expected)
{
    if (p == nullptr) [[unlikely]]
        detail::raise_narrowed_type(detail::NarrowForm::overload, function, expected, nullptr, 0, "NoneType");
    return p;
}

template <class Sig>
class fn;

template <class R, class... A>
class fn<R(A...)> {
public:
    fn() = default;
    // None (a `Callable[...] | None`): no function
    fn(std::nullptr_t) {}
    friend bool operator==(const fn& f, std::nullptr_t) { return f.o_ == nullptr; }
    friend bool operator!=(const fn& f, std::nullptr_t) { return f.o_ != nullptr; }
    friend bool operator==(const fn& f, none_t) { return f.o_ == nullptr; }
    // from a closure's struct or a function: a new heap object holding it (snakehead::make: the struct is of the program's namespace, where a
    // function named make may take any type)
    template <class F, class = std::enable_if_t<!std::is_same_v<std::decay_t<F>, fn> &&
                                                std::is_invocable_r_v<R, std::decay_t<F>&, A...>>>
    fn(F f)
    {
        using Impl = FnImpl<std::decay_t<F>, R, A...>;
#if !defined(SNAKEHEAD_MCU)
        // a closure that captured nothing is the same each time: one object for all, of static storage (as class_object());
        // not in a program with dynamic code, which may ask whether two are one
        if constexpr (std::is_empty_v<std::decay_t<F>> && !requires { std::decay_t<F>::made_anew; }) {
            if constexpr (std::is_trivially_default_constructible_v<std::decay_t<F>>) {
                static constinit Impl object{std::decay_t<F>{}};   // (a constant: no guard to test)
                o_ = &object;
            } else {
                static Impl object{f};
                o_ = &object;
            }
            return;
        }
#if !defined(SNAKEHEAD_THREADS)
        // nor does a function of the program refer to anything: one object for each, too, of the first few
        // of its type (a table by address; one whose place is taken is made each time)
        if constexpr (std::is_pointer_v<std::decay_t<F>> && std::is_function_v<std::remove_pointer_t<std::decay_t<F>>>) {
            constexpr std::size_t places = 16;
            alignas(Impl) static unsigned char storage[places][sizeof(Impl)];
            static Impl* objects[places] = {};
            const auto address = reinterpret_cast<std::uintptr_t>(f);
            const std::size_t at = (address >> 4 ^ address >> 10) % places;
            if (objects[at] == nullptr) [[unlikely]]
                objects[at] = ::new (static_cast<void*>(storage[at])) Impl(f);
            if (objects[at]->f == f) [[likely]] {
                o_ = objects[at];
                return;
            }
        }
#endif
#endif
        o_ = snakehead::make<Impl>(f);
    }
    // an object of its own each time, for dynamic code, which can ask whether two functions are one (a `lambda: 0` run twice)
    template <class F>
    static fn anew(F f)
    {
        return fn(snakehead::make<FnImpl<F, R, A...>>(f));
    }
    // the object that holds a closure F
    template <class F>
    using object_of = FnImpl<F, R, A...>;
    // ... one made in the frame of a function that it does not outlive (in_frame)
    template <class F>
    explicit fn(FnImpl<F, R, A...>* o) : o_(o)
    {
    }
    R operator()(A... a) const
    {
#if defined(SNAKEHEAD_SHARE_AT_CALL)
        detail::share_sometimes();
#endif
        return o_->code(o_, a...);
    }
    void trace_fields(Tracer& t) const { t.edge(o_); }
    const Object* object() const { return o_; }   // the closure it refers to

private:
    FnObject<R, A...>* o_ = nullptr;
};

template <class Fn, class F>
using fn_object = typename Fn::template object_of<F>;
// (`in_frame(store.make(closure))`: the compiler proved that nothing keeps it, Closure_frames)
template <class F, class R, class... A>
SNAKEHEAD_INLINE fn<R(A...)> in_frame(FnImpl<F, R, A...>* o)
{
    return fn<R(A...)>(o);
}

template <class F>
struct detail::or_none<fn<F>> {   // (None: no function)
    using type = fn<F>;
};
namespace detail {   // (reopened: MSVC takes no other place for it in a module)
template <class F>
inline constexpr bool none_is_null<fn<F>> = true;
}

// isinstance(o, d) of an object (not null).
SNAKEHEAD_INLINE bool is_instance(const Object* o, const Descriptor* d) { return is_subtype(descriptor_of(o), d); }

// CPython's reflected operand: a comparison of the objects a and b (not null) calls b's
// method first where b's class is a proper subclass of a's. One descriptor compare where they
// are of one class.
SNAKEHEAD_INLINE bool reflected_first(const Object* a, const Object* b)
{
    const Descriptor* da = descriptor_of(a);
    const Descriptor* db = descriptor_of(b);
    return da != db && is_subtype(db, da);
}

namespace detail {
template <class P>
SNAKEHEAD_INLINE auto* raw_object(const P& p)
{
    if constexpr (std::is_pointer_v<P>)
        return p;
    else
        return p.get();   // a member (gc::Ref)
}
}  // namespace detail

// a == b or a != b of objects of a class with subclasses and an __eq__ or __ne__ of its own (Lexpr), with CPython's
// priority: op(b, a) where b's class is a proper subclass of a's (reflected_first), else op(a, b).
template <class A, class B, class F>
SNAKEHEAD_INLINE bool reflected(const A& a, const B& b, F op)
{
    auto* x = detail::raw_object(a);
    auto* y = detail::raw_object(b);
    return reflected_first(x, y) ? op(y, x) : op(x, y);
}

// The same where a method may return NotImplemented (decline): the other operand's is asked then,
// and where both decline the objects are compared by identity. Ne: op answers a != b.
template <bool Ne, class A, class B, class F>
bool asked(const A& a, const B& b, F op)
{
    auto* x = detail::raw_object(a);
    auto* y = detail::raw_object(b);
    const bool swap = reflected_first(x, y);
    Asking asking;
    const bool first = swap ? op(y, x) : op(x, y);
    if (!asking.no()) [[likely]]
        return first;
    const bool second = swap ? op(x, y) : op(y, x);
    if (!asking.no())
        return second;
    return (static_cast<const Object*>(x) == static_cast<const Object*>(y)) != Ne;
}

// (of a number, a str or a tuple: list.hpp and dict.hpp)
template <class T>
SNAKEHEAD_INLINE bool py_lt(const T& a, const T& b);
template <class T>
SNAKEHEAD_INLINE bool py_le(const T& a, const T& b);
template <class T>
SNAKEHEAD_INLINE bool py_gt(const T& a, const T& b);
template <class T>
SNAKEHEAD_INLINE bool py_ge(const T& a, const T& b);
template <class T>
bool param_same(const T& a, const T& b);
// a < b and the others of two values of a type parameter T, which a class of the program may stand for
// (snakehead.types.Ordered): an object's by its class's method, the right one's mirrored first where its class
// derives from the left's, as CPython asks them; any other type's as C++ compares it.
#define SNK_PARAM_ORDER(NAME, PLAIN, OWN, USER, MIRRORED_USER)                       \
    template <class T>                                                                      \
    bool NAME(const T& a, const T& b)                                                       \
    {                                                                                       \
        if constexpr (std::is_pointer_v<T>) {                                               \
            if constexpr (requires { a->USER(b); })   /* a method the program wrote */      \
                return reflected_first(a, b) ? b->MIRRORED_USER(a) : a->USER(b);            \
            else   /* @dataclass(order=True)'s, a NamedTuple's */                           \
                return a->OWN(b);                                                           \
        } else if constexpr (requires { a.USER(b); })   /* a value class's own */           \
            return a.USER(b);                                                               \
        else if constexpr (requires { a.OWN(b); })                                          \
            return a.OWN(b);                                                                \
        else                                                                                \
            return PLAIN(a, b);                                                                  \
    }
SNK_PARAM_ORDER(param_lt, py_lt, lt_, snk_u_ZuZult_Zu, snk_u_ZuZugt_Zu)
SNK_PARAM_ORDER(param_gt, py_gt, gt_, snk_u_ZuZugt_Zu, snk_u_ZuZult_Zu)
SNK_PARAM_ORDER(param_le, py_le, le_, snk_u_ZuZule_Zu, snk_u_ZuZuge_Zu)
SNK_PARAM_ORDER(param_ge, py_ge, ge_, snk_u_ZuZuge_Zu, snk_u_ZuZule_Zu)
#undef SNK_PARAM_ORDER
// == and != of them: by __eq__ (and __ne__, where the class has one), which one object beside itself is asked too
template <class T>
bool param_eq(const T& a, const T& b)
{
    if constexpr (std::is_pointer_v<T>) {
        using C = std::remove_pointer_t<T>;
        // (an `other: Any` takes the operand boxed)
        const auto eq = [](auto* x, auto* y) {
            if constexpr (requires { x->eq_(y); })
                return x->eq_(y);
            else
                return x->eq_(box(y));
        };
        if constexpr (!requires { a->eq_(b); } && !requires { a->eq_(box(b)); })
            return a == b;
        else if constexpr (requires { C::snk_eq_declines_; })
            return asked<false>(a, b, eq);
        else if constexpr (requires { C::snk_reflects_eq_; })
            return reflected(a, b, eq);
        else
            return eq(a, b);
    } else if constexpr (requires { a.eq_(b); })
        return a.eq_(b);
    else
        return param_same(a, b);
}
template <class T>
bool param_ne(const T& a, const T& b)
{
    if constexpr (std::is_pointer_v<T>) {
        if constexpr (requires { a->ne_(b); })
            return reflected(a, b, [](auto* x, auto* y) { return x->ne_(y); });
        else if constexpr (requires { a->ne_(box(b)); })
            return reflected(a, b, [](auto* x, auto* y) { return x->ne_(box(y)); });
        else
            return !param_eq<T>(a, b);
    } else if constexpr (requires { a.eq_(b); })
        return !a.eq_(b);
    else
        return !param_same(a, b);
}

// -- runtime type information for host code (COMPILER.md, "Runtime type information") ---
//
// For a pointer to any heap object (a host class's, a generated class's, an exception):
//   snakehead::is<T>(p)       p is not null and its type is T or derives from T
//   snakehead::as<T>(p)       p as a T*, or null when it is not one (a checked static_cast)
//   snakehead::type_of(p)     its descriptor (Snakehead's type object); &none_type for null
//   snakehead::type_name(p)   its type's __name__ ("Mover")
// T is a class with a `static const snakehead::Descriptor descriptor`.

template <class T>
SNAKEHEAD_INLINE bool is(const Object* o)
{
    return o != nullptr && is_subtype(descriptor_of(o), &T::descriptor);
}

// The object a Protocol's value was made from (its wrapper's, which may hold another's wrapper);
// an object of a class, itself. Null for null.
template <class T>
SNAKEHEAD_INLINE Object* proto_object(T* p)
{
    if constexpr (requires { p->snk_object_(); })
        return p != nullptr ? p->snk_object_() : nullptr;
    else
        return p;
}
template <class R>   // (a field's reference)
    requires(!std::is_pointer_v<R>)
SNAKEHEAD_INLINE Object* proto_object(const R& r) { return proto_object(r.get()); }

// The trace of a protocol's object w, made of the object obj: w has references to obj's own fields, which move along with it.
// (Its words are those references, obj itself and a header: one that is inside the object as it was is such a reference.)
template <class W, class T>
void trace_wrapped(Tracer& t, const W& w, const T& obj)
{
    Object* const before = proto_object(obj);
    trace(t, obj);
    Object* const after = proto_object(obj);
    if (before == after || after == nullptr)
        return;
    const auto from = reinterpret_cast<std::uintptr_t>(before), by = reinterpret_cast<std::uintptr_t>(after) - from;
    auto* words = reinterpret_cast<std::uintptr_t*>(const_cast<W*>(&w));
    for (std::size_t i = 0; i < sizeof(W) / sizeof(std::uintptr_t); ++i)
        if (words[i] - from < after->type->size)
            words[i] += by;
}

// isinstance(o, C) of a generic class C, whose instances (C[int], C[str]) are types of their own
// with C's id: o's type or one of its ancestors has it. False for null.
inline bool is_of_generic(const Object* o, std::uint64_t id)
{
    if (o == nullptr)
        return false;
    const Descriptor* d = descriptor_of(o);
    bool found = d->id == id;
    for (std::uint32_t i = 0; i < d->depth && !found; ++i)
        found = d->display[i]->id == id;
    return found;
}

template <class T, class U>
SNAKEHEAD_INLINE T* as(U* o)
{
    return is<T>(o) ? static_cast<T*>(o) : nullptr;
}

// The built-in types that are not heap classes of their own (type(3), type(None)...): their
// descriptors, for type(x) and its names. Never the type of an object.
extern const Descriptor none_type, int_type, float_type, bool_type, list_type, dict_type, set_type, tuple_type;
// type(C) of a class C: the tag of a type object boxed as an Any (Any::of_type)
extern const Descriptor type_type;

SNAKEHEAD_INLINE const Descriptor* type_of(const Object* o) { return o != nullptr ? descriptor_of(o) : &none_type; }
inline const char* type_name(const Object* o) { return type_short_name(type_of(o)); }

namespace detail {
// CPython's AttributeError for field attr of o, reported at the caller of the generated method
// that calls this (a dataclass's, not inlined: CPython's traceback ends at its caller).
// 'C' object has no attribute 'attr' (o null: NoneType), and a store's text for None, raised
// (pending; errors.cpp)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_none_used(const char* text);   // TypeError: text (nullptr: KeyError: None)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_no_attribute(const Object* o, const char* attr);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_none_store(const char* attr);
}  // namespace detail

// A field narrowed by isinstance() to T, read again where it is used: whether it is still a T,
// which the generated code tests (SNK_REQUIRE) before narrowed_cast. A call since the test may
// have stored another object (Python's typing does not see it): false, a TypeError pending
// (SPEC.md 4.3 row 10), "field 'n' of 'C': expected T, got U" (where: the field).
// Read for its attribute attr (store: to store it), None by then is CPython's AttributeError
// instead ('NoneType' object has no attribute 'attr'), as not_none_attr_ok's.
template <class T, class U>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool narrowed_ok(U* o, const char* where, const char* attr = nullptr, bool store = false)
{
    if (!is<T>(o)) [[unlikely]] {
        if (o == nullptr && attr != nullptr) {
            if (store)
                detail::raise_none_store(attr);
            else
                detail::raise_no_attribute(nullptr, attr);
        } else {
            detail::raise_narrowed_type(detail::NarrowForm::narrowed, where, type_short_name(&T::descriptor), nullptr, 0, type_name(o));
        }
        return false;
    }
    return true;
}
template <class T, class U>
SNAKEHEAD_INLINE T* narrowed_cast(U* o) { return static_cast<T*>(o); }

// getattr(o, "attr") / setattr of an attribute only a subclass T has: whether o is a T, else
// CPython's AttributeError ('Base' object has no attribute 'attr') pending; then narrowed_cast.
template <class T, class U>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool attr_ok(U* o, const char* attr)
{
    if (!is<T>(o)) [[unlikely]]
        return detail::raise_no_attribute(o, attr), false;
    return true;
}

// A module variable the module's top assigns only on some paths: its flag,
// set where the top assigns it, is tested where a function reads it. Not set: CPython's
// NameError (name 'x' is not defined), or AttributeError (module 'm' has no attribute 'x') for
// another module's, left pending: false.
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool var_is_set(bool set, FaultKind kind, const char* message)
{
    if (!set) [[unlikely]]
        raise_kind(kind, message);
    return set;
}

// A local of a function that a closure reads before the function assigns it, or an except
// clause's `as` name after the clause deleted it: its flag is tested at each read in a closure;
// not set: CPython's NameError, raised (pending; the value read all the same, which the caller's
// test skips). [global_name]: the name is a module variable (a clause at the module's top), whose
// message is a global's.
SNAKEHEAD_RAISES SNAKEHEAD_COLD inline void free_var_unbound(const char* name, bool global_name)
{
    std::string text = global_name ? "name '" : "cannot access free variable '";
    text += name;
    text += global_name ? "' is not defined" : "' where it is not associated with a value in enclosing scope";
    raise_kind(FaultKind::NameError, text.data(), text.size());
}
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::decay_t<T> free_var(T&& v, bool bound, const char* name, bool global_name = false)
{
    if (!bound) [[unlikely]]
        free_var_unbound(name, global_name);
    return std::forward<T>(v);
}

// A field that may be read before it is set: assigned after
// super().__init__(), whose __init__ lets self be seen, or after a return. It has a bit in its
// class's fields_set_ that a write sets: a std::uint64_t, or an array of them where the class has
// more than 64 such fields (bit i is word i / 64's bit i % 64). field_set_ok tests that field
// `bit` of o is set, else leaves CPython's AttributeError ('Child' object has no attribute 'x')
// pending; the generated code tests it (SNK_REQUIRE) before get_field reads field m.
namespace detail {
template <class B>
SNAKEHEAD_INLINE std::uint64_t& set_word(B& bits, int bit)
{
    if constexpr (std::is_array_v<B>)
        return bits[bit >> 6];
    else
        return bits;
}
template <class B>
SNAKEHEAD_INLINE std::uint64_t set_word(const B& bits, int bit)
{
    if constexpr (atomic_operations) {
        if constexpr (std::is_array_v<B>)
            return load(bits[bit >> 6]);
        else
            return load(bits);
    } else if constexpr (std::is_array_v<B>)
        return bits[bit >> 6];
    else
        return bits;
}
SNAKEHEAD_INLINE constexpr std::uint64_t set_mask(int bit) { return std::uint64_t(1) << (bit & 63); }
// (written only where it is not set yet: the compiler writes one byte of it, and a read of the whole word right after such a store waits for it)
SNAKEHEAD_INLINE void set_bit(std::uint64_t& word, std::uint64_t mask)
{
    if ((word & mask) == 0) [[unlikely]]
        word |= mask;
}
// whether a field's set bit or else its default bit (a class default,
// `words` words on) is set: the set bit first, so a set field's read costs what it does without
// defaults, and the default word is read only where the field is not set
template <class B>
SNAKEHEAD_INLINE bool readable(const B& bits, int bit, int words)
{
    if ((set_word(bits, bit) & set_mask(bit)) != 0) [[likely]]
        return true;
    return (set_word(bits, bit + 64 * words) & set_mask(bit)) != 0;
}
}  // namespace detail
template <class O, class C, class B>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool field_set_ok(const O* o, B C::* bits, int bit, const char* attr)
{
    if ((detail::set_word(o->*bits, bit) & detail::set_mask(bit)) == 0) [[unlikely]]
        return detail::raise_no_attribute(o, attr), false;
    return true;
}
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE decltype(auto) get_field(O* o, T C::* m, B C::*, int, const char*)
{
    return (o->*m);
}
// require_set: true where such a field of o is set, else false with CPython's AttributeError pending:
// a dataclass's generated methods test their fields first, in CPython's order of reads. (They have no
// lines of the program, in CPython too: the traceback ends at their caller.)
template <class O, class C, class B>
SNAKEHEAD_INLINE bool require_set(const O* o, B C::* bits, int bit, const char* attr)
{
    if ((detail::set_word(o->*bits, bit) & detail::set_mask(bit)) == 0) [[unlikely]]
        return detail::raise_no_attribute(o, attr), false;
    return true;
}
// require_readable: the same for a field that may have a class default (either bit).
template <class O, class C, class B>
SNAKEHEAD_INLINE bool require_readable(const O* o, B C::* bits, int bit, int words, const char* attr)
{
    if (!detail::readable(o->*bits, bit, words)) [[unlikely]]
        return detail::raise_no_attribute(o, attr), false;
    return true;
}
// field_is_set: hasattr(o, "x") of such a field (item 6).
template <class O, class C, class B>
SNAKEHEAD_INLINE bool field_is_set(O* o, B C::* bits, int bit)
{
    return (detail::set_word(o->*bits, bit) & detail::set_mask(bit)) != 0;
}

// The order in which an object's fields were first assigned (decision
// 2), which vars() lists them in, as CPython's __dict__ holds them: kept by an object of a class
// with set bits (or below one) in the topmost such class's fields_order_. words[0] counts the
// stamps given; words[1 + i] is field i's (its place in the layout, counted from the topmost
// class), 0 while it has none. The first write of a field stamps it; a later one leaves it.
SNAKEHEAD_INLINE void order_mark(std::uint16_t* words, int i)
{
    if (words[1 + i] == 0)
        words[1 + i] = ++words[0];
}
// The words zero themselves ({}): an object's storage zeroed before its constructor runs (make,
// stack<T>::make) is not its value in C++, and GCC (-flifetime-dse) drops that memset of a frame
// object whose class has a constructor.
template <int N>
struct FieldOrder {
    std::uint16_t words[N + 1]{};
    SNAKEHEAD_INLINE void mark(int i) { order_mark(words, i); }
    template <std::size_t K>
    SNAKEHEAD_INLINE void mark_each(const int (&is)[K])
    {
        for (int i : is)
            mark(i);
    }
};
// stamp_field: field f to assign, its first write stamped in the object's order (a field
// without a set bit, written by an __init__).
template <class T, int N>
SNAKEHEAD_INLINE T& stamp_field(T& f, FieldOrder<N>& order, int i)
{
    order.mark(i);
    return f;
}

// store_set_field (a program with threads): v into field m of o, then recorded as set, so that a
// thread that finds the bit set finds the value.
template <class O, class C, class B, class T>
void store_set_field(std::type_identity_t<T> v, O* o, T C::* m, B C::* bits, int bit)
{
    if constexpr (detail::is_member_ref<T>)
        store(o->*m, v.get());
    else
        store(o->*m, std::move(v));
    const Locked hold(o);
    std::uint64_t& w = detail::set_word(o->*bits, bit);
    store(w, w | detail::set_mask(bit));
}
template <class O, class C, class B, class T, class D, int N>
void store_set_field(std::type_identity_t<T> v, O* o, T C::* m, B C::* bits, int bit, FieldOrder<N> D::* order, int i)
{
    {
        const Locked hold(o);
        (o->*order).mark(i);
    }
    store_set_field<O, C, B, T>(std::move(v), o, m, bits, bit);
}

// set_field: field m of o to assign, recorded as set (and, given the object's order, stamped).
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE T& set_field(O* o, T C::* m, B C::* bits, int bit)
{
    detail::set_bit(detail::set_word(o->*bits, bit), detail::set_mask(bit));
    return o->*m;
}
template <class O, class C, class B, class T, class D, int N>
SNAKEHEAD_INLINE T& set_field(O* o, T C::* m, B C::* bits, int bit, FieldOrder<N> D::* order, int i)
{
    detail::set_bit(detail::set_word(o->*bits, bit), detail::set_mask(bit));
    (o->*order).mark(i);
    return o->*m;
}

// A field with a set bit that some class gives a class default (a dataclass default, CPython's
// class attribute): the object also has a default bit for it, `words` words
// after its set bit in the same array, which the C++ constructor of the object's own class sets
// (give_default) or clears (drop_default, a slots=True dataclass), storing the default in the
// member. A read finds the field where either bit is set; vars() lists it only where the set bit
// is. The set bit is tested first: a set field's read costs what it does without defaults, and
// the default word is read only where the field is not set.
// field_readable_ok: the test before such a field's read (get_field_d) or update (touch_field).
template <class O, class C, class B>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool field_readable_ok(const O* o, B C::* bits, int bit, int words, const char* attr)
{
    if (!detail::readable(o->*bits, bit, words)) [[unlikely]]
        return detail::raise_no_attribute(o, attr), false;
    return true;
}
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE decltype(auto) get_field_d(O* o, T C::* m, B C::*, int, int, const char*)
{
    return (o->*m);
}
// field_is_readable: hasattr(o, "x") of such a field: set, or its class gives a default.
template <class O, class C, class B>
SNAKEHEAD_INLINE bool field_is_readable(O* o, B C::* bits, int bit, int words)
{
    return detail::readable(o->*bits, bit, words);
}
// touch_field: such a field to update in place (`o.x += 1`), tested first as above
// (field_readable_ok: the default where it is not set), then recorded as set and stamped, as
// CPython's read of the class attribute and write of the instance's.
template <class O, class C, class B, class T>
SNAKEHEAD_INLINE T& touch_field(O* o, T C::* m, B C::* bits, int bit, int, const char*)
{
    detail::set_bit(detail::set_word(o->*bits, bit), detail::set_mask(bit));
    return o->*m;
}
template <class O, class C, class B, class T, class D, int N>
SNAKEHEAD_INLINE T& touch_field(O* o, T C::* m, B C::* bits, int bit, int words, const char* attr, FieldOrder<N> D::* order, int i)
{
    T& f = touch_field(o, m, bits, bit, words, attr);
    (o->*order).mark(i);
    return f;
}
// The constructor of a class that gives field `bit` a class default, or hides its base's.
template <class B>
SNAKEHEAD_INLINE void give_default(B& bits, int bit, int words)
{
    detail::set_bit(detail::set_word(bits, bit + 64 * words), detail::set_mask(bit));
}
template <class B>
SNAKEHEAD_INLINE void drop_default(B& bits, int bit, int words)
{
    detail::set_word(bits, bit + 64 * words) &= ~detail::set_mask(bit);
}


// A field read through a Protocol whose attribute a bound class may leave unset
// (item 6): the word holding its set bit, the bit, and the object (for the
// fault's message), or no word where the bound class always sets it. A class gives its own
// (`n_set_bit_()`), and an erased Protocol value holds the one of the object it wraps.
// A write also stamps the field in the object's order of first assignments: `order` is the
// offset of its FieldOrder's words from the object (-1: it keeps none), `index` the field's place
// there. `defaults` is how many words after `bits` the field's default bit is, for a field some
// class gives a class default, else 0: a read finds it where either bit is
// set. 24 bytes.
struct SetBit {
    std::uint64_t* bits = nullptr;
    const Object* held = nullptr;
    std::int32_t order = -1;
    std::uint16_t index = 0;
    std::uint8_t bit = 0;
    std::uint8_t defaults = 0;
};
// The field (a pointer to it) with its bit, as the Protocol's generated `P_n_(o)` gives it.
template <class T>
struct ProtoField {
    T* field;
    SetBit set;
};
// proto_ready: whether the field is set (or has its default), else CPython's AttributeError
// pending; the generated code tests it (SNK_REQUIRE) before proto_get reads the field. Where the
// bound class always sets it, the word is a null constant and the test folds away.
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool proto_ready(ProtoField<T> f, const char* attr)
{
    if (f.set.bits != nullptr && (*f.set.bits & (std::uint64_t(1) << f.set.bit)) == 0 &&
        (f.set.defaults == 0 || (f.set.bits[f.set.defaults] & (std::uint64_t(1) << f.set.bit)) == 0)) [[unlikely]]
        return detail::raise_no_attribute(f.set.held, attr), false;
    return true;
}
template <class T>
SNAKEHEAD_INLINE T& proto_get(ProtoField<T> f, const char*)
{
    return *f.field;
}
// proto_set: the field to assign through the Protocol, recorded as set.
template <class T>
SNAKEHEAD_INLINE T& proto_set(ProtoField<T> f)
{
    if (f.set.bits != nullptr)
        *f.set.bits |= std::uint64_t(1) << f.set.bit;
    if (f.set.order >= 0)
        order_mark(reinterpret_cast<std::uint16_t*>(const_cast<char*>(reinterpret_cast<const char*>(f.set.held)) + f.set.order), f.set.index);
    return *f.field;
}

// The types conforming to a runtime-checkable Protocol: their ids, sorted. The compiler makes
// one for each protocol an isinstance() tests, from the whole program, which it sees at once
// (closed world: a class a mod loads later is in no table).
struct ProtocolTable {
    const std::uint64_t* ids;
    std::size_t count;
};

// Whether type d conforms to the protocol of table p: a binary search of d's id.
inline bool conforms(const Descriptor* d, const ProtocolTable& p)
{
    std::size_t lo = 0, hi = p.count;
    while (lo < hi) {
        const std::size_t mid = lo + (hi - lo) / 2;
        if (p.ids[mid] < d->id)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo < p.count && p.ids[lo] == d->id;
}

// isinstance(o, P) of a runtime-checkable Protocol P: o is not null and its type conforms.
template <class U>
SNAKEHEAD_INLINE bool conforms(const U* o, const ProtocolTable& p)
{
    return o != nullptr && conforms(descriptor_of(o), p);
}

// A pointer field of a heap object; its assignment is where the collector's write barrier
// goes: the collector's Ref<T> (snakehead/gc/ref.hpp), which a host's own references may
// be too (one heap). Generated classes use it, and so may a host class (specification 5.2
// B3): snakehead stubgen generates the host class's trace function from its member<T> and
// member_vec<T> fields. Built from a pointer, it needs no barrier: its object is new (born grey
// while a mark is under way).
template <class T>
using member = snakehead::gc::Ref<T>;

// The accessors of a field that may be unset, of an object read from a field (self.a.x)
template <class O, class... A>
SNAKEHEAD_INLINE decltype(auto) get_field(const member<O>& o, A... at)
{
    return get_field(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_INLINE decltype(auto) get_field_d(const member<O>& o, A... at)
{
    return get_field_d(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_INLINE decltype(auto) set_field(const member<O>& o, A... at)
{
    return set_field(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_INLINE decltype(auto) touch_field(const member<O>& o, A... at)
{
    return touch_field(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_INLINE bool field_is_set(const member<O>& o, A... at)
{
    return field_is_set(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_INLINE bool field_is_readable(const member<O>& o, A... at)
{
    return field_is_readable(o.get(), at...);
}
template <class O, class... A>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool field_set_ok(const member<O>& o, A... at)
{
    return field_set_ok(static_cast<const O*>(o.get()), at...);
}
template <class O, class... A>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool field_readable_ok(const member<O>& o, A... at)
{
    return field_readable_ok(static_cast<const O*>(o.get()), at...);
}
template <class V, class O, class... A>
void store_set_field(V&& v, const member<O>& o, A... at)
{
    store_set_field(std::forward<V>(v), o.get(), at...);
}

// A field narrowed by `is not None`, read again where it is used: None by then (a call since
// the test stored it). Passed on or stored, a TypeError (SPEC.md 4.3 row 11), "field 'n' of 'C':
// expected T, got NoneType" (where: the field, expected: T's name); read for its attribute or
// method attr (not_none_attr), CPython's AttributeError: 'NoneType' object has no attribute 'attr'
// (not_none_store_ok: CPython's text for a store). Each is the test the generated code makes
// (SNK_REQUIRE): false with the error pending; then not_none(p), the pointer.
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_ok(const T* p, const char* where, const char* expected)
{
    if (p == nullptr) [[unlikely]]
        return detail::raise_narrowed_type(detail::NarrowForm::narrowed, where, expected, nullptr, 0, "NoneType"), false;
    return true;
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_attr_ok(const T* p, const char* attr)
{
    if (p == nullptr) [[unlikely]]
        return detail::raise_no_attribute(nullptr, attr), false;
    return true;
}
// ... and to store its attribute attr: 'NoneType' object has no attribute 'attr' and no
// __dict__ for setting new attributes, CPython's text for a store
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_store_ok(const T* p, const char* attr)
{
    if (p == nullptr) [[unlikely]]
        return detail::raise_none_store(attr), false;
    return true;
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_ok(const member<T>& p, const char* where, const char* expected)
{
    return not_none_ok(static_cast<const T*>(static_cast<T*>(p)), where, expected);
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_attr_ok(const member<T>& p, const char* attr)
{
    return not_none_attr_ok(static_cast<const T*>(static_cast<T*>(p)), attr);
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_store_ok(const member<T>& p, const char* attr)
{
    return not_none_store_ok(static_cast<const T*>(static_cast<T*>(p)), attr);
}
// A `T | Any` where a T is needed, None: a TypeError with this text (CPython's for the use), or
// CPython's AttributeError where its attribute is read
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_or(const T* p, const char* text)
{
    if (p == nullptr) [[unlikely]]
        return detail::raise_none_used(text), false;
    return true;
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_or(const member<T>& p, const char* text)
{
    return not_none_or(static_cast<const T*>(static_cast<T*>(p)), text);
}
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_or(const std::variant<T, std::monostate>& v, const char* text)
{
    if (v.index() != 0) [[unlikely]]
        return detail::raise_none_used(text), false;
    return true;
}
template <class F>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_or(const fn<F>& f, const char* text)
{
    if (f == nullptr) [[unlikely]]
        return detail::raise_none_used(text), false;
    return true;
}
template <class P>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_key(const P& p) { return not_none_or(p, nullptr); }
template <class T>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_attr_ok(const std::variant<T, std::monostate>& v, const char* attr)
{
    if (v.index() != 0) [[unlikely]]
        return detail::raise_no_attribute(nullptr, attr), false;
    return true;
}
template <class T>
SNAKEHEAD_INLINE const T& not_none(const std::variant<T, std::monostate>& v) { return *std::get_if<0>(&v); }
template <class F>
SNAKEHEAD_INLINE const fn<F>& not_none(const fn<F>& f) { return f; }
// (a function value, whose call of None is the TypeError)
template <class F>
SNAKEHEAD_RAISES [[nodiscard]] SNAKEHEAD_INLINE bool not_none_ok(const fn<F>& f, const char* where, const char* expected)
{
    if (f == nullptr) [[unlikely]]
        return detail::raise_narrowed_type(detail::NarrowForm::narrowed, where, expected, nullptr, 0, "NoneType"), false;
    return true;
}
template <class T>
SNAKEHEAD_INLINE T* not_none(T* p) { return p; }
template <class T>
SNAKEHEAD_INLINE T* not_none(const member<T>& p) { return static_cast<T*>(p); }

// The end of a match statement whose every case returns (or raises), which the C++ compiler
// cannot see: its cases after one with a guard are under `if (!matched)`.
[[noreturn]] SNAKEHEAD_INLINE void unreachable()
{
#if defined(_MSC_VER) && !defined(__clang__)
    __assume(false);
#else
    __builtin_unreachable();
#endif
}

// -- TypedDict --------------------------------------------------------------------------
// The keys a TypedDict object has, by their place in its class, in the order they were added:
// a dict's order, which its repr shows (one deleted and added again goes last). The generated
// struct holds one as its member keys_ (COMPILER.md, "Structural types").
template <std::size_t N>
struct KeyOrder {
    std::uint8_t order[N > 0 ? N : 1] = {};
    std::uint8_t count = 0;

    KeyOrder() = default;
    KeyOrder(std::initializer_list<int> keys)
    {
        for (int k : keys)
            order[count++] = static_cast<std::uint8_t>(k);
    }
    bool has(int k) const
    {
        for (int i = 0; i < count; ++i)
            if (order[i] == k)
                return true;
        return false;
    }
    void add(int k)
    {
        if (!has(k))
            order[count++] = static_cast<std::uint8_t>(k);
    }
    bool remove(int k)
    {
        for (int i = 0; i < count; ++i)
            if (order[i] == k) {
                for (int j = i + 1; j < count; ++j)
                    order[j - 1] = order[j];
                --count;
                return true;
            }
        return false;
    }
    bool same_keys(const KeyOrder& other) const
    {
        if (count != other.count)
            return false;
        for (int i = 0; i < count; ++i)
            if (!other.has(order[i]))
                return false;
        return true;
    }
};

// d["k"] of a key that is not required: the object, once it is known to have the key (a
// KeyError raised otherwise, pending; the object all the same, which the caller's test skips).
template <class P>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE auto key_check(const P& d, int k, const char* key)
{
    auto* o = &*d;
    if (!o->keys_.has(k)) [[unlikely]]
        raise_missing_key(key);
    return o;
}
// d["k"] = v of a key that is not required: the object, which has the key from now on.
template <class P>
SNAKEHEAD_INLINE auto key_add(const P& d, int k)
{
    auto* o = &*d;
    o->keys_.add(k);
    return o;
}
template <class P>
SNAKEHEAD_INLINE bool has_key(const P& d, int k)
{
    return (&*d)->keys_.has(k);
}
// del d["k"]: a KeyError raised (pending) when it does not have the key.
template <class P>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void del_key(const P& d, int k, const char* key)
{
    if (!(&*d)->keys_.remove(k)) [[unlikely]]
        raise_missing_key(key);
}
template <class P>
SNAKEHEAD_INLINE Int key_count(const P& d)
{
    return Int((&*d)->keys_.count);
}

// A vector of references into the script heap, as a field of a host class (specification
// 5.2 B3; the core's child lists, a group's members): its elements live in a block on the
// script heap (detail::HeapVec), so the collector counts them and the host class needs no
// finalizer for it. Every store shades what it stores (the write barrier). Growing allocates
// on the script heap: a host function that adds to one is declared @allocates (B7). Not
// copyable, as a field of a heap object is not.
template <class T>
class member_vec {
public:
    member_vec() = default;
    member_vec(const member_vec&) = delete;
    member_vec& operator=(const member_vec&) = delete;

    std::size_t size() const { return items_.size(); }
    bool empty() const { return items_.empty(); }
    T* operator[](std::size_t i) const { return items_[i]; }
    T* const* begin() const { return items_.begin(); }
    T* const* end() const { return items_.end(); }

    void set(std::size_t i, T* p) { items_.in_place(i) = stored(this, p); }
    void push_back(T* p) { items_.push_back(detail::only_shaded(p)); }
    void insert(std::size_t i, T* p) { items_.insert(items_.begin() + i, detail::only_shaded(p)); }
    void erase(std::size_t i) { items_.erase(items_.begin() + i); }
    // The first element that is p, or -1.
    std::ptrdiff_t index_of(const T* p) const
    {
        for (std::size_t i = 0; i < items_.size(); ++i)
            if (items_[i] == p)
                return static_cast<std::ptrdiff_t>(i);
        return -1;
    }
    // Removes the first element that is p: false when there is none.
    bool remove(const T* p)
    {
        const std::ptrdiff_t i = index_of(p);
        if (i < 0)
            return false;
        erase(static_cast<std::size_t>(i));
        return true;
    }
    void clear() { items_.clear(); }

    void trace_fields(Tracer& t) const
    {
        for (T* const& p : items_)
            t.edge(p);
        items_.trace_buffer(t);   // (last: HeapVec::trace_buffer)
    }

private:
    detail::HeapVec<T*> items_;
};

// A script class deriving from a host class traces the host part first: through the host
// class's trace_fields (generated by snakehead stubgen from its member<T> and member_vec<T>
// fields), when it has one.
template <class B>
void trace_base(const B* self, Tracer& t)
{
    if constexpr (requires { self->B::trace_fields(t); })
        self->B::trace_fields(t);
}

// A host class's descriptor: its collector's type (T::gc_type, snakehead::heap_type<T>) and its
// runtime type information: its Python module (the stub's module, as scripts import it), its
// id, and its ancestors, root first, given as C++ types, from which its base, depth and display
// follow at compile time (a constant: no initialization order between translation units). Its
// kind is Class, its flags `host` (the runtime's own classes pass 0), and its Object part's
// offset T's.
template <class T, class... Ancestors>
constexpr Descriptor describe(const char* name, const char* module = nullptr, std::uint16_t flags = DescFlags::host)
{
    static_assert((std::is_base_of_v<Ancestors, T> && ...), "describe<T, Ancestors...>: T must derive from each ancestor");
    const Descriptor* base = nullptr;
    std::uint32_t depth = 0;
    const Descriptor* const* display = nullptr;
    if constexpr (sizeof...(Ancestors) > 0) {
        base = ancestors<Ancestors...>[sizeof...(Ancestors) - 1];
        depth = sizeof...(Ancestors);
        display = ancestors<Ancestors...>;
    }
    return Descriptor{name, base, &T::gc_type, module, type_id(module != nullptr ? module : "", name),
                      Kind::Class, flags, object_offset_of<T>, depth, display};
}

}  // namespace snakehead

#include "snakehead/exceptions.hpp"
#include "snakehead/generators.hpp"
#include "snakehead/gc/shadow.hpp"
