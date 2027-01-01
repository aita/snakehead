// SPDX-License-Identifier: MIT
// snakehead.ffi (tier 1): what generated code needs to call a C function of a module that cffi
// generates (a build file's cdef and set_source; docs/ffi.md, "snakehead.ffi"), and cdata, the
// C values a program holds: pointers, arrays, the memory ffi.new makes, ffi.buffer.
//
// On desktop, with set_source's libraries=, the generated module opens each library and looks
// each function up once, when the program starts (a variable's initializer), and calls it
// through the pointer in a small wrapper of its own; otherwise the C translation unit of the
// module links it. The loader is in runtime/src/ffi.cpp, the one translation unit of the runtime
// that sees <windows.h> or <dlfcn.h>: generated code never does.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <string>
#include <string_view>
#include <type_traits>
#include <variant>
#endif

#include "any.hpp"
#include "array.hpp"
#include "bytes.hpp"
#include "core.hpp"
#include "exceptions.hpp"
#include "list.hpp"
#include "str.hpp"
#include "threads.hpp"
#ifdef SNAKEHEAD_GC_MINI
#include "gc/mini.hpp"
#endif

SNAKEHEAD_EXPORT namespace snakehead {
// cffi's ffi.error: what a library opened while the program runs raises (ffi.dlopen, below)
struct FfiError : Exception {
    static const GcType gc_type;
    static const Descriptor descriptor;
};
}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::ffi {

// The library [name] for [ffi.libraries] of snakehead.toml: with [beside] a file the build
// copied next to the executable, opened by its absolute path there (the library is a build input);
// otherwise a name the system's loader finds (ucrtbase.dll, libm.so.6). A library that does
// not load stops the program with a fatal error that names the key and the path: this runs
// before main, where no fault can be raised (on CPython the extension module does not import).
void* open(const char* name, const char* key, bool beside);

// The address of the symbol [name] in [library], or null when it has none (a weak symbol: the
// call raises AttributeError, missing() below).
void* symbol(void* library, const char* name);

// A call of a function no library of the generated module [mod] has: an AttributeError,
// reported as a host function reports an exception (snakehead_host_fault), so that the caller raises
// it at the line of the call (a weak symbol; with cffi on CPython the extension does not build).
void missing(const char* mod, const char* name);

// A result past what an int holds (an unsigned 64-bit result above 2**63 - 1, with big integers
// off): an OverflowError, reported the same way.
void result_overflow();

// An int argument that does not fit its C type: cffi's OverflowError, reported the same way.
void overflow(std::int64_t v, int bits, bool is_unsigned, const char* name = nullptr);
void negative_unsigned();
// one past 64 bits (big integers): CPython's OverflowError of the conversion
void too_big();

// The first of two symbols that is there (a function looked up in set_source's libraries, in
// order).
SNAKEHEAD_INLINE void* either(void* a, void* b)
{
    return a != nullptr ? a : b;
}

// The type C gives an enum without a negative value: unsigned int, but int in MSVC's ABI (cl, and
// clang for its target). SNAKEHEAD_FFI_SIGNED_ENUMS=1 takes MSVC's anywhere, for the tests.
#ifndef SNAKEHEAD_FFI_SIGNED_ENUMS
#ifdef _MSC_VER
#define SNAKEHEAD_FFI_SIGNED_ENUMS 1
#else
#define SNAKEHEAD_FFI_SIGNED_ENUMS 0
#endif
#endif
#if SNAKEHEAD_FFI_SIGNED_ENUMS
using enum_int = int;
inline constexpr bool enums_unsigned = false;
#else
using enum_int = unsigned int;
inline constexpr bool enums_unsigned = true;
#endif

// Whether a Python int fits the C integer type T, as cffi checks an argument; an OverflowError
// with cffi's message when it does not ("integer 300 does not fit '8-bit unsigned int'"; an enum's
// has its name).
template <class T>
    requires std::is_integral_v<T>
SNAKEHEAD_INLINE bool fits(Int v, const char* name = nullptr)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]] {
        // past the small range (no Int is made here: the host call may not allocate): the
        // value when it fits 64 bits, else no C integer type holds it
        std::int64_t w = 0;
        std::uint64_t u = 0;
        if (v.sign() < 0 && std::is_unsigned_v<T>) {
            negative_unsigned();
            return false;
        }
        if (!bigint::to_i64(v.word(), w)) {
            if (std::is_unsigned_v<T> && sizeof(T) == 8 && bigint::to_u64(v.word(), u))
                return true;
            too_big();
            return false;
        }
    }
#endif
    const std::int64_t x = v.value();
    constexpr int bits = static_cast<int>(sizeof(T) * 8);
    if constexpr (std::is_unsigned_v<T>) {
        if (x < 0) [[unlikely]] {
            negative_unsigned();
            return false;
        }
        if constexpr (bits < 64) {
            if (static_cast<std::uint64_t>(x) > static_cast<std::uint64_t>((std::numeric_limits<T>::max)())) [[unlikely]] {
                overflow(x, bits, true, name);
                return false;
            }
        }
    }
    else if constexpr (bits < 64) {
        if (x < static_cast<std::int64_t>((std::numeric_limits<T>::min)()) || x > static_cast<std::int64_t>((std::numeric_limits<T>::max)())) [[unlikely]] {
            overflow(x, bits, false, name);
            return false;
        }
    }
    return true;
}

// A C result as the Python value cffi gives: an int (as a host function returns one, a
// std::int64_t), a float, a bool.
template <class T>
SNAKEHEAD_INLINE auto result(T r)
{
    if constexpr (std::is_same_v<T, bool>)
        return r;
    else if constexpr (std::is_floating_point_v<T>)
        return static_cast<double>(r);
    else if constexpr (std::is_unsigned_v<T> && sizeof(T) >= sizeof(std::int64_t)) {
#if SNAKEHEAD_BIGINT
        return static_cast<std::uint64_t>(r);   // made into an int after the host call (int_result)
#else
        if (r > static_cast<T>(INT64_MAX)) [[unlikely]] {
            result_overflow();
            return std::int64_t(0);
        }
        return static_cast<std::int64_t>(r);
#endif
    }
    else
        return static_cast<std::int64_t>(r);
}

// What a wrapper returns for a C result of type T.
template <class T>
using result_t = decltype(result(std::declval<T>()));

#if SNAKEHEAD_BIGINT
// A wrapper's int result as an int, after the host call (which may not allocate): an unsigned
// 64-bit one above 2**63 - 1 is that integer (docs/design/integers.md section 6).
SNAKEHEAD_INLINE Int int_result(std::int64_t r) { return Int::fit(r); }
SNAKEHEAD_INLINE Int int_result(std::uint64_t r) { return Int::from_u64(r); }
#endif

// -- cdata ---------------------------------------------------------------------------------
//
// A cdata's C type is known when compiling (Cdata_check), so the operations below take the C++
// type of what they read or write as a template argument, and check only what cffi checks when it
// runs: an index, a null pointer, an integer's range. Their errors are pending exceptions, with
// cffi's classes and messages.

// A C type as cffi names it: what repr(), the error messages and the sizes need of it. Generated
// code defines one, a constant, for each type whose cdata it makes.
enum class CKind : std::uint8_t { void_, number, pointer, array, record, function };

// An enum's enumerator: its value, or the C function that gives the header's (constant())
struct EnumName {
    const char* name;
    std::int64_t value;
    unsigned long long (*header)(int*);
};
struct CType {
    const char* name;            // cffi's: "int *", "char[]", "struct point"
    CKind kind;
    std::size_t bytes;           // its size; a record's is at `layout`, an array's is its items'
    const CType* item;           // what a pointer points to, an array's items
    std::int64_t length;         // T[n]: n; -1 otherwise
    const std::size_t* layout;   // a record: its size, then its fields' offsets, which the C
                                 // compiler computed (Ffi.c_unit); null for an opaque one
    const EnumName* names = nullptr;   // an enum's, ended by a null name
    bool is_unsigned = false;          // a number's: an unsigned integer type
    inline std::size_t size() const
    {
        if (kind == CKind::record)
            return layout != nullptr ? layout[0] : 0;
        if (kind == CKind::array)
            return static_cast<std::size_t>(length < 0 ? 0 : length) * item->size();
        return bytes;
    }
};

// `void *` and `char *`, whose cdata the runtime itself makes (ffi.NULL, a bytes passed to C).
extern const CType void_type, char_type, void_pointer_type, char_pointer_type;

// Memory of ffi.new: a heap object that owns a block of C's heap, freed by its finalizer when
// the collector finds it unreachable. Every cdata made from one refers to it (CData::owner), so
// the block lives as long as any pointer into it that the program holds.
struct CMemory : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    void* block = nullptr;
    std::size_t bytes = 0;
    static void finalize(Object* o) noexcept;
};

// What ffi.from_buffer() gives its cdata as their owner: the bytearray or the array whose bytes they are, lent
// (it cannot be resized) until the collector finds none of them reachable, or ffi.release().
struct Lent : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* array = nullptr;   // null once released
    const void* data = nullptr;
    inline void trace_fields(Tracer& t) const
    {
        t.edge(array);
#ifdef SNAKEHEAD_GC_MINI
        // C holds the address of the bytes, and the count of loans the object's: neither may move
        if (array != nullptr) {
            snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(data));
            snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(array));
        }
#endif
    }
    static void finalize(Object* o) noexcept;
};

// ffi.new_handle(x): the owner of the `void *` it gives, which is this object's address. It keeps x alive;
// ffi.from_handle() finds it by the address while it lives.
struct CData;
struct Handle : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any value;
    inline void trace_fields(Tracer& t) const { trace(t, value); }
    static void finalize(Object* o) noexcept;
};
CData* new_handle(const Any& x);
SNAKEHEAD_RAISES Any from_handle(const CData* c);

// A cdata: a C pointer, an array, a struct, or a number ffi.cast made. Immutable but for the C
// memory it refers to.
struct CData : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    const CType* type = nullptr;
    unsigned char* data = nullptr;   // the pointer's value; an array's or a struct's address
    std::int64_t length = -1;        // an array's length
    Object* owner = nullptr;         // what keeps `data` alive: a CMemory, a bytes; null for C's own
    bool buffer = false;             // ffi.from_buffer's own result
    bool lent = false;               // its memory is a buffer lent: refused once that is released
    bool sliced = false;             // p[a:b]
    bool owns = false;               // ffi.new's own result (cffi: "owning"), indexed by 0 alone
    bool guard = false;              // ffi.gc's own result: its owner is a CGuard
    std::uint64_t number = 0;        // a number's bits (a double's, a signed or unsigned integer's)

    inline void trace_fields(Tracer& t) const
    {
        t.edge(owner);
#ifdef SNAKEHEAD_GC_MINI
        if (owner != nullptr)   // (a bytes' or a bytearray's own bytes stay where they are)
            snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(data));
#endif
    }
    str repr_() const;
    inline bool eq_(const CData* other) const { return data == other->data && number == other->number; }
    // CPython's hash of a pointer: the address, its low bits (zeros of the alignment) rotated away
    inline Int hash_() const
    {
        const auto a = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(data));
        return detail::hash_seen(static_cast<std::int64_t>((a >> 4) | (a << 60)));
    }
    // the bytes of the memory it is (an array's, a struct's) or points to
    inline std::size_t size() const { return type->kind == CKind::array ? static_cast<std::size_t>(length) * type->item->size() : type->size(); }
    inline std::size_t target_size() const { return type->kind == CKind::pointer ? type->item->size() : size(); }
};
inline std::uint64_t hash_key(const CData* c) { return snakehead::hash_key(c->hash_()); }
inline bool key_equal(const CData* a, const CData* b) { return a->eq_(b); }

// ffi.buffer(cdata, size): its memory as bytes, read and written in place.
struct Buffer : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    unsigned char* data = nullptr;
    std::int64_t size = 0;
    Object* owner = nullptr;
    bool lent = false;   // as a cdata's
    inline void trace_fields(Tracer& t) const
    {
        t.edge(owner);
#ifdef SNAKEHEAD_GC_MINI
        if (owner != nullptr)   // (a bytes' or a bytearray's own bytes stay where they are)
            snakehead::gc::mini::mark_maybe(reinterpret_cast<std::uintptr_t>(data));
#endif
    }
    str repr_() const;
};

CData* make_cdata(const CType& type, void* data, std::int64_t length, Object* owner);

namespace detail {
// Memory of C's heap that an object of the collector's owns, taken and freed: it paces the collector.
void outside_taken(std::size_t bytes);
void outside_freed(std::size_t bytes) noexcept;

// The errors, out of line, each a pending exception.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_bad_index(const CData* c, Int i);   // at() below found it bad
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_null(const CData* c);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_released();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_does_not_fit(Int v, bool is_unsigned, const char* name);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_not_one_byte(const char* name);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_too_many(const char* what, const CType* type, std::int64_t given);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_result_overflow();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_bad_bool(unsigned value);
}  // namespace detail

// A C value as the Python value cffi gives: an int, a float, a bool, a bytes of length 1.
SNAKEHEAD_INLINE bytes of_char(char v) { return bytes(std::string_view(&v, 1)); }
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE auto to_python(T v)
{
    if constexpr (std::is_same_v<T, char>)
        return of_char(v);
    else if constexpr (std::is_same_v<T, bool>)
        return v;
    else if constexpr (std::is_floating_point_v<T>)
        return static_cast<double>(v);
    else if constexpr (std::is_unsigned_v<T> && sizeof(T) == 8) {
#if SNAKEHEAD_BIGINT
        return Int::from_u64(v);
#else
        if (v > static_cast<T>(snakehead::detail::word_max)) [[unlikely]]
            return detail::raise_result_overflow(), Int{};
        return Int(static_cast<std::int64_t>(v));
#endif
    }
    else {
        if constexpr (snakehead::detail::word_bits == 32 && sizeof(T) >= 4)
            if (!snakehead::detail::word_holds(static_cast<std::int64_t>(v))) [[unlikely]]
                return detail::raise_result_overflow(), Int{};
        return Int(static_cast<std::int64_t>(v));
    }
}
template <class T>
using python_t = decltype(to_python(std::declval<T>()));
// The C value at p. A bool's byte may be any, and a C++ bool only 0 or 1: cffi's ValueError.
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE python_t<T> read_value(const unsigned char* p)
{
    if constexpr (std::is_same_v<T, bool>) {
        if (*p > 1) [[unlikely]]
            return detail::raise_bad_bool(*p), false;
        return *p != 0;
    }
    else {
        T v;
        std::memcpy(&v, p, sizeof v);
        return to_python(v);
    }
}

// lib.NAME of a constant whose value is the header's: what the C translation unit's function
// for it gives
template <unsigned long long (*F)(int*)>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int constant()
{
    int negative = 0;
    const unsigned long long v = F(&negative);
    return negative != 0 ? to_python(static_cast<std::int64_t>(v)) : to_python(static_cast<std::uint64_t>(v));
}

// of a constant that is no integer: F writes its value
template <class T, void (*F)(void*)>
SNAKEHEAD_INLINE python_t<T> constant_number()
{
    alignas(T) unsigned char v[sizeof(T)];
    F(v);
    return read_value<T>(v);
}
template <const CType& T, void (*F)(void*)>
SNAKEHEAD_INLINE CData* constant_pointer()
{
    void* p = nullptr;
    F(&p);
    return make_cdata(T, p, -1, nullptr);
}

// lib.NAME of a function extern "Python" declares: a pointer to the C function
template <const CType& T, const void* const* A>
SNAKEHEAD_INLINE CData* function()
{
    return make_cdata(T, const_cast<void*>(*A), -1, nullptr);
}

// Runs a function of the program's that C called: f(converting) under a host entry, so that an
// exception it leaves stops here and is printed, as cffi prints it (converting: while the
// result was made a C value). The collector takes no step while it runs: C's frames hold
// references it does not see. The call of C it came from is a wait (threads.hpp), which it leaves meanwhile.
SNAKEHEAD_COLD void callback_failed(const char* name, bool converting, BaseException* e);
template <class F>
void callback(const char* name, F&& f)
{
    const threading::Unblocked running;
    bool converting = false;
    const Outcome r = enter([&] { f(converting); });
    if (r.failed && r.stopped == Fatal::none) [[unlikely]]
        callback_failed(name, converting, r.raised);
}
// After a C function that may have called back: a fatal error that stopped the program's code
// there goes on outward from here.
SNAKEHEAD_INLINE void called_back()
{
    if (stopped() != Fatal::none) [[unlikely]]
        snakehead::detail::stop_again(stopped());
}
// Before one: the destructors that wait and may call the program too (snakehead::Cleanup), as the
// compiler takes the program's code to run here
SNAKEHEAD_INLINE void before_call()
{
    if (snakehead::detail::cleanups_wait(true)) [[unlikely]] {
        snakehead::detail::run_cleanups(true);
        called_back();
    }
}
// A struct argument of a callback: a copy, as C's own ends with the call
SNAKEHEAD_RAISES CData* copied_record(const CType& type, const void* from);
// and a struct result, written where C takes it
SNAKEHEAD_INLINE void give_record(void* to, const CData* c) { std::memcpy(to, c->data, c->size()); }

// Whether v fits the C integer type T, without an error.
template <class T>
SNAKEHEAD_INLINE bool in_range(Int v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]] {
        std::int64_t w = 0;
        std::uint64_t u = 0;
        if constexpr (sizeof(T) < 8)
            return false;
        else if constexpr (std::is_unsigned_v<T>)
            return v.sign() > 0 && bigint::to_u64(v.word(), u);
        else
            return bigint::to_i64(v.word(), w);
    }
#endif
    const std::int64_t x = v.value();
    if constexpr (std::is_unsigned_v<T>)
        return x >= 0 && (sizeof(T) == 8 || static_cast<std::uint64_t>(x) <= static_cast<std::uint64_t>((std::numeric_limits<T>::max)()));
    else
        return x >= static_cast<std::int64_t>((std::numeric_limits<T>::min)()) && x <= static_cast<std::int64_t>((std::numeric_limits<T>::max)());
}

// Writes a Python value at p as a T, checked as cffi checks an initializer of the C type
// [type]; false with an exception pending when it does not fit.
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bool store(unsigned char* p, const python_t<T>& v, const CType* type)
{
    T x;
    if constexpr (std::is_same_v<T, char>) {
        if (v.view().size() != 1) [[unlikely]]
            return detail::raise_not_one_byte(type->name), false;
        x = v.view()[0];
    }
    else if constexpr (std::is_integral_v<T> && !std::is_same_v<T, bool>) {
        if (!in_range<T>(v)) [[unlikely]]
            return detail::raise_does_not_fit(v, std::is_unsigned_v<T>, type->name), false;
        x = static_cast<T>(v.low_bits());
    }
    else
        x = static_cast<T>(v);
    std::memcpy(p, &x, sizeof x);
    return true;
}

// What an owner was made from: past the destructors (ffi.gc) over it
const Object* made_from(const Object* owner);
// Whether c's memory was a buffer lent (ffi.from_buffer) that ffi.release() has given back: c is one made
// from the released cdata, a p[i], a p + n, a p[a:b], a member. Asked by all that reads or writes the memory.
SNAKEHEAD_INLINE bool given_back(const Object* owner)
{
    if (owner->type != &Lent::gc_type) [[unlikely]]
        owner = made_from(owner);   // (a cdata with a destructor, over the buffer)
    return static_cast<const Lent*>(owner)->array == nullptr;
}
SNAKEHEAD_INLINE bool released(const CData* c) { return c->lent && given_back(c->owner); }
SNAKEHEAD_INLINE bool released(const Buffer* b) { return b->lent && given_back(b->owner); }

// An argument of a C function: false with a RuntimeError of the host's kind when its memory was given back
SNAKEHEAD_COLD void refuse_released();
SNAKEHEAD_INLINE bool in_use(const CData* c)
{
    if (released(c)) [[unlikely]]
        return refuse_released(), false;
    return true;
}

// The address of item i of a pointer or an array, its items of `size` bytes: null with cffi's
// error pending where cffi raises (an index out of an array, any but 0 of an owning pointer,
// a null pointer).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE unsigned char* at(const CData* c, Int i, std::size_t size)
{
#if SNAKEHEAD_BIGINT
    if (!i.is_small()) [[unlikely]]
        return detail::raise_bad_index(c, i), nullptr;
#endif
    const std::int64_t k = i.value();
    if (c->length >= 0 ? static_cast<std::uint64_t>(k) >= static_cast<std::uint64_t>(c->length)
                       : (c->data == nullptr || (c->owns && k != 0)))
        [[unlikely]]
        return detail::raise_bad_index(c, i), nullptr;
    if (released(c)) [[unlikely]]
        return detail::raise_released(), nullptr;
    return reinterpret_cast<unsigned char*>(reinterpret_cast<std::uintptr_t>(c->data) + static_cast<std::uintptr_t>(k) * size);
}

// c[i], a number or a char
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE python_t<T> item(const CData* c, Int i)
{
    const unsigned char* p = at(c, i, sizeof(T));
    if (p == nullptr) [[unlikely]]
        return python_t<T>{};
    return read_value<T>(p);
}
// A cdata read from C memory at p: the pointer stored there, or the array or struct that is there
CData* read_cdata(const CType& type, unsigned char* p, Object* owner);
// c[i], a pointer, an array or a struct of the type T
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* item_cdata(const CData* c, Int i)
{
    unsigned char* p = at(c, i, T.size());
    if (p == nullptr) [[unlikely]]
        return nullptr;
    CData* r = read_cdata(T, p, c->owner);
    // ffi.new("struct s *")[0] is the struct it owns (cffi's repr)
    r->owns = c->owns && c->length < 0 && T.kind == CKind::record;
    return r;
}

// A struct's member: the address of the one at offset L[K] of the struct p points to or is, null
// with cffi's RuntimeError pending where p is a null pointer (CPython's cffi does not test it
// there: the program crashes).
template <const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE unsigned char* member(const CData* c)
{
    if (c->data == nullptr || released(c)) [[unlikely]]
        return detail::raise_null(c), nullptr;
    return c->data + L[K];
}
// p.name, a number or a char; a pointer, an array or a struct of the type T
template <class T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE python_t<T> field(const CData* c)
{
    const unsigned char* p = member<L, K>(c);
    if (p == nullptr) [[unlikely]]
        return python_t<T>{};
    return read_value<T>(p);
}
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* field_cdata(const CData* c)
{
    unsigned char* p = member<L, K>(c);
    return p != nullptr ? read_cdata(T, p, c->owner) : nullptr;
}

// c[i].name, where c's items are structs: read and written in place, no cdata of the struct made
template <class T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE python_t<T> field_of_item(const CData* c, Int i)
{
    const unsigned char* p = at(c, i, L[0]);
    if (p == nullptr) [[unlikely]]
        return python_t<T>{};
    return read_value<T>(p + L[K]);
}
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* field_of_item_cdata(const CData* c, Int i)
{
    unsigned char* p = at(c, i, L[0]);
    return p != nullptr ? read_cdata(T, p + L[K], c->owner) : nullptr;
}
template <class T, const CType& F, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_field_of_item(CData* c, Int i, const python_t<T>& v)
{
    unsigned char* p = at(c, i, L[0]);
    if (p != nullptr) [[likely]]
        store<T>(p + L[K], v, &F);
    return c;
}
template <const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_field_of_item_pointer(CData* c, Int i, const CData* v)
{
    unsigned char* p = at(c, i, L[0]);
    if (p != nullptr) [[likely]]
        std::memcpy(p + L[K], &v->data, sizeof(void*));
    return c;
}

// A struct inside C's memory that a local names (o = p[i], o = r.lo) and whose members alone are used:
// where it is, and the cdata it was read from, which keeps the memory alive (Semantic.Cdata_views).
struct StructView {
    const CData* of = nullptr;
    unsigned char* data = nullptr;
    inline void trace_fields(Tracer& t) const { t.edge(of); }
};
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE StructView item_view(const CData* c, Int i)
{
    unsigned char* p = at(c, i, T.size());
    return {c, p};
}
template <const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE unsigned char* member(const StructView& v)
{
    if (v.of->data == nullptr || released(v.of)) [[unlikely]]
        return detail::raise_released(), nullptr;
    return v.data + L[K];
}
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE StructView member_view(const CData* c) { return {c, member<L, K>(c)}; }
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE StructView member_view(const StructView& v) { return {v.of, member<L, K>(v)}; }
template <class T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE python_t<T> field(const StructView& v)
{
    const unsigned char* p = member<L, K>(v);
    if (p == nullptr) [[unlikely]]
        return python_t<T>{};
    return read_value<T>(p);
}
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* field_cdata(const StructView& v)
{
    unsigned char* p = member<L, K>(v);
    return p != nullptr ? read_cdata(T, p, v.of->owner) : nullptr;
}
template <class T, const CType& F, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE const StructView& set_field(const StructView& v, const python_t<T>& x)
{
    unsigned char* p = member<L, K>(v);
    if (p != nullptr) [[likely]]
        store<T>(p, x, &F);
    return v;
}
template <const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE const StructView& set_field_pointer(const StructView& v, const CData* x)
{
    unsigned char* p = member<L, K>(v);
    if (p != nullptr) [[likely]]
        std::memcpy(p, &x->data, sizeof(void*));
    return v;
}

// c[i] = v; gives c, so that an initializer is a chain of them
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_item(CData* c, Int i, const python_t<T>& v)
{
    unsigned char* p = at(c, i, sizeof(T));
    if (p != nullptr) [[likely]]
        store<T>(p, v, c->type->item);
    return c;
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_item_pointer(CData* c, Int i, const CData* v)
{
    unsigned char* p = at(c, i, sizeof(void*));
    if (p != nullptr) [[likely]]
        std::memcpy(p, &v->data, sizeof(void*));
    return c;
}

// p.name = v (F: the member's type)
template <class T, const CType& F, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_field(CData* c, const python_t<T>& v)
{
    unsigned char* p = member<L, K>(c);
    if (p != nullptr) [[likely]]
        store<T>(p, v, &F);
    return c;
}
template <const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_field_pointer(CData* c, const CData* v)
{
    unsigned char* p = member<L, K>(c);
    if (p != nullptr) [[likely]]
        std::memcpy(p, &v->data, sizeof(void*));
    return c;
}
// A whole struct or array stored over another of its type
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* copy(CData* to, const CData* from)
{
    if (released(to) || released(from)) [[unlikely]]
        return detail::raise_released(), to;
    std::memmove(to->data, from->data, to->size());
    return to;
}
// ffi.addressof(p, "name"): a pointer of type T to the member
template <const CType& T, const std::size_t* L, int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* field_address(const CData* c)
{
    unsigned char* p = member<L, K>(c);
    return p != nullptr ? make_cdata(T, p, -1, c->owner) : nullptr;
}
template <const std::size_t* L, int K>
SNAKEHEAD_INLINE Int offset()
{
    return Int(static_cast<std::int64_t>(L[K]));
}

// ffi.new("T *") and ffi.new("T[n]"): zeroed memory the cdata owns
SNAKEHEAD_RAISES CData* new_cdata(const CType& type, Int length);
// the struct a C function returns by value: memory for it, which the cdata owns
SNAKEHEAD_RAISES CData* new_record(const CType& type);
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* new_item()
{
    return new_cdata(T, -1);
}
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* new_array(Int length)
{
    return new_cdata(T, length);
}

// ffi.from_buffer("T[]", b): b's own bytes as the array (T[n]: at least as many), or as a T *
// (b a bytearray or an array; lent before its bytes are looked at, as another thread may resize it)
SNAKEHEAD_RAISES CData* lend_bytes(const CType& type, Object* lent, unsigned char* data, std::size_t size);
template <const CType& T, class B>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* from_buffer(const B& b)
{
    b.lend();
    return lend_bytes(T, b.object(), b.data(), b.object()->items.size());
}
// (a bytes: nothing resizes it, and C is not to write to it)
SNAKEHEAD_RAISES CData* lend_constant(const CType& type, const bytes& b);
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* from_buffer(const bytes& b)
{
    return lend_constant(T, b);
}
SNAKEHEAD_RAISES void release(CData* c);
// `with c:`: c itself, where ffi.release(c) is allowed
SNAKEHEAD_RAISES CData* entered(CData* c);
// ffi.gc(c, None): the destructor taken away, uncalled
SNAKEHEAD_RAISES void no_destructor(CData* c);

// An array's items from a bytes (char, signed char, unsigned char: a NUL after it where there is
// room), or from a list; IndexError past its length.
SNAKEHEAD_RAISES bool fill_bytes(unsigned char* p, const CType* type, std::int64_t length, std::string_view v);
template <class T>
SNAKEHEAD_RAISES bool fill_list(unsigned char* p, const CType* type, std::int64_t length, const list<python_t<T>>& given)
{
    const list<python_t<T>> xs = given.stable();   // (as many as were counted, whatever another thread adds)
    if (xs.size().value() > length) [[unlikely]]
        return detail::raise_too_many("too many initializers for '", type, xs.size().value()), false;
    for (const auto& x : xs) {
        if (!store<T>(p, x, type->item)) [[unlikely]]
            return false;
        p += sizeof(T);
    }
    return true;
}
SNAKEHEAD_RAISES bool fill_pointers(unsigned char* p, const CType* type, std::int64_t length, const list<CData*>& xs);
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_bytes(CData* c, const bytes& v) { return fill_bytes(c->data, c->type, c->length, v.view()), c; }
template <class T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_list(CData* c, const list<python_t<T>>& xs) { return fill_list<T>(c->data, c->type, c->length, xs), c; }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* set_pointers(CData* c, const list<CData*>& xs) { return fill_pointers(c->data, c->type, c->length, xs), c; }
// an array of integers or floats from a list of a fixed width: its items copied as they are where
// they are the same C type, each checked where not
template <class T, class F>
SNAKEHEAD_RAISES CData* set_fixed(CData* c, const list<F>& given)
{
    const list<F> xs = given.stable();   // (at one moment: another thread may change it, T7)
    const auto n = static_cast<std::size_t>(xs.size().value());
    if (static_cast<std::int64_t>(n) > c->length) [[unlikely]]
        return detail::raise_too_many("too many initializers for '", c->type, xs.size().value()), c;
    if constexpr (sizeof(T) == sizeof(F) && std::is_floating_point_v<T> == std::is_floating_point_v<F> && std::is_signed_v<T> == std::is_signed_v<F>) {
        if (n != 0)
            std::memcpy(c->data, xs.object()->items.begin(), n * sizeof(T));
    }
    else {
        unsigned char* p = c->data;
        for (std::size_t i = 0; i < n; ++i, p += sizeof(T)) {
            const F x = xs.unchecked(static_cast<std::int64_t>(i));
            if constexpr (std::is_floating_point_v<F>) {
                if (!store<T>(p, static_cast<double>(x), c->type->item)) [[unlikely]]
                    return c;
            }
#if SNAKEHEAD_BIGINT
            else if constexpr (std::is_same_v<F, std::uint64_t>) {
                if (!store<T>(p, Int::from_u64(x), c->type->item)) [[unlikely]]
                    return c;
            }
#endif
            else {
                if constexpr (snakehead::detail::word_bits == 32 && std::is_integral_v<T> && !std::is_same_v<T, bool> && !std::is_same_v<T, char>) {
                    // (one the C type holds may be past an int of 32 bits)
                    const T y = static_cast<T>(x);
                    if (static_cast<F>(y) == x && (y < T{0}) == (x < F{0})) [[likely]] {
                        std::memcpy(p, &y, sizeof(T));
                        continue;
                    }
                }
                if (!store<T>(p, Int::fit(static_cast<std::int64_t>(x)), c->type->item)) [[unlikely]]
                    return c;
            }
        }
    }
    return c;
}
// ffi.new("T[]", v): as long as v, and a bytes' NUL
template <const CType& T>
SNAKEHEAD_RAISES CData* new_of_bytes(const bytes& v)
{
    CData* c = new_cdata(T, v.size() + Int(1));
    return c != nullptr ? set_bytes(c, v) : c;
}
template <const CType& T, class E>
SNAKEHEAD_RAISES CData* new_of_list(const list<python_t<E>>& given)
{
    const list<python_t<E>> xs = given.stable();
    CData* c = new_cdata(T, xs.size());
    return c != nullptr ? set_list<E>(c, xs) : c;
}
template <const CType& T, class E, class F>
SNAKEHEAD_RAISES CData* new_of_fixed(const list<F>& given)
{
    const list<F> xs = given.stable();
    CData* c = new_cdata(T, xs.size());
    return c != nullptr ? set_fixed<E>(c, xs) : c;
}
template <const CType& T>
SNAKEHEAD_RAISES CData* new_of_pointers(const list<CData*>& given)
{
    const list<CData*> xs = given.stable();
    CData* c = new_cdata(T, xs.size());
    return c != nullptr ? set_pointers(c, xs) : c;
}

// p[lo:hi], of a pointer or an array: an array (of the type T[]) in the same memory
SNAKEHEAD_RAISES CData* slice(const CType& type, const CData* c, Int lo, Int hi);
template <const CType& T>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* slice(const CData* c, Int lo, Int hi)
{
    return slice(T, c, lo, hi);
}
// The address of its first item, and how many
struct Span {
    unsigned char* data = nullptr;
    std::int64_t length = 0;
};
// (to write there: null when an exception is pending)
SNAKEHEAD_RAISES Span span_to_write(const CData* c, Int lo, Int hi, std::size_t size);
namespace detail {
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_slice_count(std::int64_t wanted, std::int64_t given);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_slice_bytes(std::int64_t wanted, std::int64_t given);
}  // namespace detail
// p[lo:hi] = v. A list's items, and a bytes' as integers, are stored one by one, up to one that does
// not fit, or a count that is not the slice's, as cffi does
template <class T>
SNAKEHEAD_RAISES void set_slice_list(CData* c, Int lo, Int hi, const list<python_t<T>>& given)
{
    const list<python_t<T>> xs = given.stable();
    const Span s = span_to_write(c, lo, hi, sizeof(T));
    if (s.data == nullptr) [[unlikely]]
        return;
    const std::int64_t n = xs.size().value();
    for (std::int64_t i = 0; i < n && i < s.length; ++i)
        if (!store<T>(s.data + static_cast<std::size_t>(i) * sizeof(T), xs.unchecked(i), c->type->item)) [[unlikely]]
            return;
    if (n != s.length) [[unlikely]]
        detail::raise_slice_count(s.length, n);
}
template <class T>
SNAKEHEAD_RAISES void set_slice_bytes(CData* c, Int lo, Int hi, ByteView v)
{
    const Span s = span_to_write(c, lo, hi, 1);
    if (s.data == nullptr) [[unlikely]]
        return;
    const auto n = static_cast<std::int64_t>(v.size);
    if constexpr (std::is_same_v<T, char>) {
        if (n != s.length) [[unlikely]]
            return detail::raise_slice_bytes(s.length, n);
        if (n != 0)
            std::memmove(s.data, v.data, v.size);
    }
    else {
        for (std::int64_t i = 0; i < n && i < s.length; ++i)
            if (!store<T>(s.data + i, Int(static_cast<std::int64_t>(v.data[i])), c->type->item)) [[unlikely]]
                return;
        if (n != s.length) [[unlikely]]
            detail::raise_slice_count(s.length, n);
    }
}
SNAKEHEAD_RAISES void set_slice_cdata(CData* c, Int lo, Int hi, const CData* v);

// ffi.unpack(p, n): the n items from p, as a list; of chars, as a bytes. p's length is not looked at (cffi)
SNAKEHEAD_RAISES bool can_unpack(const CData* c, Int n);
SNAKEHEAD_RAISES bytes unpack_bytes(const CData* c, Int n);
template <class T>
SNAKEHEAD_RAISES list<python_t<T>> unpack(const CData* c, Int n)
{
    list<python_t<T>> out;
    if (can_unpack(c, n))
        for (std::int64_t i = 0; i < n.value(); ++i)
            out.append(read_value<T>(c->data + static_cast<std::size_t>(i) * sizeof(T)));
    return out;
}
template <const CType& T>
SNAKEHEAD_RAISES list<CData*> unpack_cdata(const CData* c, Int n)
{
    list<CData*> out;
    if (can_unpack(c, n))
        for (std::int64_t i = 0; i < n.value(); ++i)
            out.append(read_cdata(T, c->data + static_cast<std::size_t>(i) * T.size(), c->owner));
    return out;
}

// ffi.NULL, and what a C function's `T *` parameter takes: a cdata's address, a bytes' own
// bytes (alive while the cdata is; a moving collector would have to pin it for the call)
SNAKEHEAD_INLINE CData* null() { return make_cdata(void_pointer_type, nullptr, -1, nullptr); }
SNAKEHEAD_INLINE CData* of_bytes(const bytes& b)
{
    return make_cdata(char_pointer_type, const_cast<char*>(b.c_str()), -1, b.object());
}
// the bytes of a str of ASCII alone, for C to read; null for another
SNAKEHEAD_INLINE CData* of_ascii(const str& s)
{
    const std::string_view t = s.view();
    if (static_cast<std::int64_t>(t.size()) != s.size().value())
        return nullptr;
    return make_cdata(char_pointer_type, const_cast<char*>(t.data()), -1, s.object());
}
// a bytes literal's: a constant of the program, with its NUL, which C may write to (cffi passes
// the address of the bytes object's own bytes)
template <std::size_t N>
struct Literal {
    char text[N];
    consteval Literal(const char (&s)[N])
    {
        for (std::size_t i = 0; i < N; ++i)
            text[i] = s[i];
    }
};
template <Literal S>
inline constinit auto literal_bytes = S;
template <Literal S>
SNAKEHEAD_INLINE CData* of_literal()
{
    return make_cdata(char_pointer_type, literal_bytes<S>.text, -1, nullptr);
}
// ffi.gc(c, lib.f, size), written Destructor{&f, runs}(c, size): a cdata of its own over the same
// pointer, whose C function is called once: when the collector found it unreachable (not in the
// collection: snakehead::Cleanup), by ffi.release() or the end of a `with`, or at the program's end; what c
// keeps alive lives until it returned. f is the function's wrapper, which takes a cdata: one on the
// stack. It is a value, not a template argument: MSVC refuses the call of one in the module form
// (C2102).
struct Destructor {
    // what it runs: a function of the runtime's own C (io's files, which C's own exit closes), C alone,
    // or C that may call the program (extern "Python")
    enum class Runs : std::uint8_t { system, c, program };
    using Function = void (*)();
    // calls `function`, as its own type, on the pointer; callee: the C function, of a library opened while
    // the program runs (ffi.dlopen), whose wrapper serves every function of its type
    void (*call)(Function, void*, const CData* callee) noexcept = nullptr;
    Function function = nullptr;
    Runs runs = Runs::system;
    inline Destructor() = default;
    template <class F>
    inline explicit Destructor(F* f, Runs what = Runs::system)
        : call([](Function g, void* p, [[maybe_unused]] const CData* callee) noexcept {
              CData d;
              d.data = static_cast<unsigned char*>(p);
              if constexpr (std::is_invocable_v<F*, const CData*, const CData*>)
                  static_cast<void>(reinterpret_cast<F*>(g)(callee, &d));
              else
                  static_cast<void>(reinterpret_cast<F*>(g)(&d));
          }),
          function(reinterpret_cast<Function>(f)), runs(what)
    {
    }
    CData* operator()(const CData* c, Int size = 0) const;
    CData* operator()(const CData* c, const CData* callee, Int size = 0) const;
};
struct Guarded;   // (ffi.cpp) the pointer and its destructor, in C's memory: they outlive the cdata
struct CGuard : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Guarded* record = nullptr;
    Object* owner = nullptr;   // what the cdata was made from
    inline void trace_fields(Tracer& t) const { t.edge(owner); }
    static void finalize(Object* o) noexcept;
};
// A C function's pointer result
template <const CType& T>
SNAKEHEAD_INLINE CData* of_pointer(const void* p)
{
    return make_cdata(T, const_cast<void*>(p), -1, nullptr);
}
// a function pointer's
template <const CType& T, class R, class... A>
SNAKEHEAD_INLINE CData* of_pointer(R (*p)(A...))
{
    return make_cdata(T, reinterpret_cast<void*>(p), -1, nullptr);
}
// Whether a `char` argument is a bytes of length 1; cffi's TypeError otherwise, reported as fits
// reports its error
bool one_byte(const bytes& b);

// p == q, p < q...: the addresses
SNAKEHEAD_INLINE bool same(const CData* a, const CData* b) { return a->data == b->data; }
SNAKEHEAD_INLINE bool less(const CData* a, const CData* b) { return reinterpret_cast<std::uintptr_t>(a->data) < reinterpret_cast<std::uintptr_t>(b->data); }
SNAKEHEAD_INLINE bool is_null(const CData* c) { return c->data == nullptr; }

// p + n, a - n: a pointer of p's own type, which a hint may have called a `void *` (as_declared),
// or of type T, to an array's items; p - q: how many items apart
template <const CType& T>
SNAKEHEAD_INLINE CData* add(const CData* c, Int n)
{
    const CType& t = c->type->kind == CKind::pointer ? *c->type : T;
    const std::uintptr_t step = c->type->item->kind == CKind::void_ ? 1 : c->type->item->size();
    return make_cdata(t, reinterpret_cast<void*>(reinterpret_cast<std::uintptr_t>(c->data) + static_cast<std::uintptr_t>(n.low_bits()) * step), -1, c->owner);
}
template <const CType& T>
SNAKEHEAD_INLINE CData* subtract(const CData* c, Int n)
{
    const CType& t = c->type->kind == CKind::pointer ? *c->type : T;
    const std::uintptr_t step = c->type->item->kind == CKind::void_ ? 1 : c->type->item->size();
    return make_cdata(t, reinterpret_cast<void*>(reinterpret_cast<std::uintptr_t>(c->data) - static_cast<std::uintptr_t>(n.low_bits()) * step), -1, c->owner);
}
SNAKEHEAD_RAISES Int distance(const CData* a, const CData* b);

SNAKEHEAD_INLINE Int length(const CData* c) { return Int(c->length); }
SNAKEHEAD_INLINE Int size_of(const CData* c) { return Int(static_cast<std::int64_t>(c->type->kind == CKind::pointer ? sizeof(void*) : c->size())); }
template <const CType& T>
SNAKEHEAD_INLINE Int size_of_type()
{
    return Int(static_cast<std::int64_t>(T.size()));
}

// list(a) of an array
template <class T>
SNAKEHEAD_RAISES list<python_t<T>> to_list(const CData* c)
{
    list<python_t<T>> out;
    for (std::int64_t i = 0; i < c->length; ++i) {
        out.append(item<T>(c, i));
        if (raised()) [[unlikely]]
            break;
    }
    return out;
}
template <const CType& T>
list<CData*> to_list_cdata(const CData* c)
{
    list<CData*> out;
    for (std::int64_t i = 0; i < c->length; ++i)
        out.append(item_cdata<T>(c, i));
    return out;
}

// ffi.string(p, maxlen) of a char, signed char or unsigned char pointer or array: the bytes up to
// the first NUL, within maxlen (< 0: no limit) and an array's length
SNAKEHEAD_RAISES bytes string(const CData* c, Int maxlen);

// ffi.cast: to a pointer (from a pointer or an integer), to a number (from a number, a pointer)
template <const CType& T>
SNAKEHEAD_INLINE CData* cast_pointer(const CData* c)
{
    return make_cdata(T, c->data, -1, c->owner);
}
// A cdata where the program declares another C type that takes it (an array as a pointer, a
// `void *` as an `int *`): the same object, as under CPython, which converts nothing there
SNAKEHEAD_INLINE CData* as_declared(const CData* c) { return const_cast<CData*>(c); }
// A `void *` where a pointer of type T is declared: the same object when it is null (ffi.NULL).
// Another one could not be read under CPython, whose cffi wants the ffi.cast this makes of it.
template <const CType& T>
SNAKEHEAD_INLINE CData* from_void(const CData* c)
{
    return c != nullptr && c->data != nullptr && c->type->item->kind == CKind::void_ ? make_cdata(T, c->data, -1, c->owner) : const_cast<CData*>(c);
}
template <const CType& T>
SNAKEHEAD_INLINE CData* cast_address(Int v)
{
    return make_cdata(T, reinterpret_cast<void*>(static_cast<std::uintptr_t>(v.low_bits())), -1, nullptr);
}
CData* make_number(const CType& type, std::uint64_t bits);
template <const CType& T, class N>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* cast_int(Int v)
{
    if constexpr (std::is_floating_point_v<N>) {
        const double x = to_float(v);
        if (raised()) [[unlikely]]
            return nullptr;
        const double d = static_cast<double>(static_cast<N>(x));
        std::uint64_t bits;
        std::memcpy(&bits, &d, sizeof bits);
        return make_number(T, bits);
    }
    else if constexpr (std::is_same_v<N, bool>)
        return make_number(T, v.sign() != 0 ? 1 : 0);
    else if constexpr (std::is_same_v<N, char>)
        return make_number(T, static_cast<unsigned char>(v.low_bits()));
    else
        return make_number(T, static_cast<std::uint64_t>(static_cast<std::int64_t>(static_cast<N>(v.low_bits()))));
}
// The low 64 bits of int(v)
SNAKEHEAD_RAISES std::uint64_t truncated_bits(double v);
template <const CType& T, class N>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* cast_float(double v)
{
    if constexpr (std::is_floating_point_v<N>) {
        const double d = static_cast<double>(static_cast<N>(v));
        std::uint64_t bits;
        std::memcpy(&bits, &d, sizeof bits);
        return make_number(T, bits);
    }
    else if constexpr (std::is_same_v<N, bool>)
        return make_number(T, v != 0 ? 1 : 0);
    else {
        const std::uint64_t bits = truncated_bits(v);
        if (raised()) [[unlikely]]
            return nullptr;
        if constexpr (std::is_same_v<N, char>)
            return make_number(T, static_cast<unsigned char>(bits));
        else
            return make_number(T, static_cast<std::uint64_t>(static_cast<std::int64_t>(static_cast<N>(bits))));
    }
}
template <const CType& T, class N>
SNAKEHEAD_INLINE CData* cast_from_pointer(const CData* c)
{
    return make_number(T, static_cast<std::uint64_t>(static_cast<std::int64_t>(static_cast<N>(reinterpret_cast<std::uintptr_t>(c->data)))));
}
// int(x), float(x) of a number cdata whose C type is N
template <class N>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int number_int(const CData* c)
{
    if constexpr (std::is_unsigned_v<N> && sizeof(N) == 8)
        return to_python(c->number);
    else
        return Int::fit(static_cast<std::int64_t>(c->number));
}
SNAKEHEAD_INLINE double number_float(const CData* c)
{
    double d;
    std::memcpy(&d, &c->number, sizeof d);
    return d;
}

// ffi.memmove(to, from, n), of cdata and bytes
SNAKEHEAD_RAISES void move_bytes(void* to, const void* from, Int n);
SNAKEHEAD_INLINE const void* bytes_of(const CData* c) { return c->data; }
SNAKEHEAD_INLINE const void* bytes_of(const Buffer* b) { return b->data; }
SNAKEHEAD_INLINE const void* bytes_of(const ByteView& b) { return b.data; }
template <class T>
SNAKEHEAD_INLINE const void* bytes_of(const array<T>& a) { return a.data(); }
template <class T>
SNAKEHEAD_INLINE bool gone(const T& x)
{
    if constexpr (requires { released(x); })
        return released(x);
    else
        return false;
}
template <class A, class B>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void memmove(const A& to, const B& from, Int n)
{
    if (gone(to) || gone(from)) [[unlikely]]
        return detail::raise_released();
    move_bytes(const_cast<void*>(bytes_of(to)), bytes_of(from), n);
}
// Into a bytearray, which another thread may have made shorter: under its lock, ValueError past its end
SNAKEHEAD_RAISES void move_bytes(const bytearray& to, const void* from, Int n);
template <class B>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void memmove(const bytearray& to, const B& from, Int n)
{
    move_bytes(to, bytes_of(from), n);
}

// ffi.buffer(c, size) (size < 0: the whole of what c points to or is), its bytes and items
SNAKEHEAD_RAISES Buffer* buffer(const CData* c, Int size);
SNAKEHEAD_INLINE Int buffer_length(const Buffer* b) { return Int(b->size); }
SNAKEHEAD_RAISES SNAKEHEAD_INLINE bytes buffer_bytes(const Buffer* b)
{
    if (released(b)) [[unlikely]]
        return detail::raise_released(), bytes();
    return bytes(std::string_view(reinterpret_cast<const char*>(b->data), static_cast<std::size_t>(b->size)));
}
SNAKEHEAD_RAISES bytes buffer_slice(const Buffer* b, Int start, Int stop);
SNAKEHEAD_RAISES bytes buffer_item(const Buffer* b, Int i);
SNAKEHEAD_RAISES void set_buffer_item(const Buffer* b, Int i, const bytes& v);
SNAKEHEAD_RAISES void set_buffer_slice(const Buffer* b, Int start, Int stop, ByteView v);

// -- a library chosen while the program runs: ffi.dlopen of a module whose build file has no C source --
//
// The generated code has a LibraryType for the module: the cdef's functions, each with the C type of a
// pointer to it. A Library holds the system's handle and, for each function, the cdata that lib.NAME
// is, made (and the function looked up) when it is first read. That cdata's owner is the library, by
// which a call finds that ffi.dlclose closed it.

struct LibraryFunction {
    const char* name;
    const CType* type;
};
struct LibraryType {
    const LibraryFunction* functions;
    int count;
};

struct OpenLibrary;   // the system's handle and the locks (ffi.cpp)

struct Library : Object {
    static const GcType gc_type;
    static constexpr bool stays_in_place = true;   // (its hash is its address)
    static const Descriptor descriptor;
    const LibraryType* of = nullptr;
    mutable std::atomic<bool> open{false};
    OpenLibrary* opened = nullptr;                // in C's memory, with what follows
    CData** functions = nullptr;                  // of->count of them, with the name after them
    const char* name = "";
    inline void trace_fields(Tracer& t) const
    {
        for (int k = 0; functions != nullptr && k < of->count; ++k)
            t.edge(functions[k]);
    }
    static void finalize(Object* o) noexcept;   // (the library stays open: a pointer into it may be alive)
    str repr_() const;
    inline bool eq_(const Library* other) const { return this == other; }
    inline Int hash_() const
    {
        const auto a = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(this));
        return snakehead::detail::hash_seen(static_cast<std::int64_t>((a >> 4) | (a << 60)));
    }
};
inline std::uint64_t hash_key(const Library* l) { return snakehead::hash_key(l->hash_()); }
inline bool key_equal(const Library* a, const Library* b) { return a == b; }

namespace detail {
SNAKEHEAD_RAISES Library* open_library(const LibraryType& of, const str* path);
SNAKEHEAD_RAISES CData* find_function(const Library* l, int k);
// A call through a pointer that is null, or into a closed library: reported as fits reports its error
bool refuse_call(const CData* f);
}  // namespace detail

// ffi.dlopen(path): OSError where the system does not load it, as on the web, on iOS and on a board, which load none; without a path (None), what the process holds
template <const LibraryType& T>
SNAKEHEAD_RAISES Library* dlopen(const str& path)
{
    return detail::open_library(T, &path);
}
template <const LibraryType& T>
SNAKEHEAD_RAISES Library* dlopen()
{
    return detail::open_library(T, nullptr);
}
template <const LibraryType& T>
SNAKEHEAD_RAISES Library* dlopen(const std::variant<str, std::monostate>& path)
{
    const str* p = std::get_if<str>(&path);
    return p != nullptr ? dlopen<T>(*p) : dlopen<T>();
}
// ffi.dlclose(lib): nothing the second time
SNAKEHEAD_RAISES void dlclose(const Library* l);

// lib.NAME, the K-th function: ffi.error where the library has none of the name, or is closed
template <int K>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE CData* library_function(const Library* l)
{
    CData* const f = snakehead::load(l->functions[K]);
    if (f == nullptr) [[unlikely]]
        return detail::find_function(l, K);
    return f;
}

// lib.NAME of a constant, whose value the cdef gives
template <std::int64_t V>
SNAKEHEAD_INLINE Int library_constant(const Library*) { return Int::fit(V); }

// What a function is called through: false with the exception reported when it cannot be called
SNAKEHEAD_INLINE bool callable(const CData* f)
{
    const Object* const from = f->owner;
    if (f->data != nullptr && (from == nullptr || (from->type == &Library::gc_type && static_cast<const Library*>(from)->open.load(std::memory_order_acquire)))) [[likely]]
        return true;
    return detail::refuse_call(f);
}

}  // namespace snakehead::ffi
