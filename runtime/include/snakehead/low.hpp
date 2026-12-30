// SPDX-License-Identifier: MIT
// The raw-memory operations of mini-C++'s system profile (docs/design/mini-cpp.md, section 3): a
// closed set, each with one meaning. The runtime's core (runtime/src/core_*.cpp) reaches memory
// through these alone; casts, pointer arithmetic and compilers' built-ins stay in this file.
//
// It needs no C++ standard library: C's headers and what the compiler has built in. (With MSVC the
// atomics take <atomic>, which has no part to link.)
//
// The operations marked "proposed" are not in the note's table yet (docs/design/c-core.md says why
// the core needs them).
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#if defined(_MSC_VER) && !defined(__clang__)
#include <atomic>
#include <intrin.h>
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#define SNK_LOW __forceinline
#define SNK_FORCE_INLINE static __forceinline
#else
#define SNK_LOW [[gnu::always_inline]] inline
// a small function on a hot path of its unit, inlined whatever the compiler thinks of its size
#define SNK_FORCE_INLINE [[gnu::always_inline]] static inline
#endif

namespace snakehead::low {

// -- blocks of bytes ------------------------------------------------------------------------

// The address n bytes on, inside the same block or one past its end.
template <class T>
SNK_LOW T* at(T* p, size_t n) { return reinterpret_cast<T*>(reinterpret_cast<char*>(p) + n); }
template <class T>
SNK_LOW const T* at(const T* p, size_t n) { return reinterpret_cast<const T*>(reinterpret_cast<const char*>(p) + n); }

namespace detail {
// A T whose accesses may alias any other type's, as memcpy's bytes do, and that is aligned as a T
#if defined(__GNUC__) || defined(__clang__)
template <class T>
struct Any {
    typedef T type __attribute__((may_alias));
};
#else
template <class T>
struct Any {   // (MSVC assumes nothing from types)
    typedef T type;
};
#endif
}  // namespace detail

// The i-th T from p, a scalar or a pointer, aligned as a T is.
template <class T>
SNK_LOW T load(const void* p, size_t i) { return static_cast<const typename detail::Any<T>::type*>(p)[i]; }
template <class T>
SNK_LOW void store(void* p, size_t i, T v) { static_cast<typename detail::Any<T>::type*>(p)[i] = v; }

// The same n bytes on, of any alignment.
template <class T>
SNK_LOW T load_at(const void* p, size_t n)
{
    T v;
    memcpy(&v, static_cast<const char*>(p) + n, sizeof v);
    return v;
}
template <class T>
SNK_LOW void store_at(void* p, size_t n, T v) { memcpy(static_cast<char*>(p) + n, &v, sizeof v); }

// n bytes, of which none are read or written when n is 0 (the pointers may then be null).
SNK_LOW void copy(void* d, const void* s, size_t n)
{
    if (n != 0)
        memcpy(d, s, n);
}
SNK_LOW void move(void* d, const void* s, size_t n)   // the two may overlap
{
    if (n != 0)
        memmove(d, s, n);
}
SNK_LOW void fill(void* d, uint8_t b, size_t n)
{
    if (n != 0)
        memset(d, b, n);
}
SNK_LOW bool equal(const void* a, const void* b, size_t n) { return n == 0 || memcmp(a, b, n) == 0; }

// Proposed: where the first byte b of the n at p is, or `none`.
inline constexpr size_t none = SIZE_MAX;
SNK_LOW size_t find_byte(const void* p, uint8_t b, size_t n)
{
    const void* found = n != 0 ? memchr(p, b, n) : nullptr;
    return found != nullptr ? static_cast<size_t>(static_cast<const char*>(found) - static_cast<const char*>(p)) : none;
}

// Proposed: a new block of n bytes, none of them written, null when there is no memory; and it given
// back (null: nothing).
SNK_LOW void* acquire(size_t n) { return malloc(n); }
SNK_LOW void release(void* p) { free(p); }

// The S that lies at p: a plain struct, or (proposed) the first of a run of scalars.
template <class S>
SNK_LOW S* as(void* p) { return static_cast<S*>(p); }
template <class S>
SNK_LOW const S* as(const void* p) { return static_cast<const S*>(p); }

// A pointer as an integer, and back: for an integer that came from address().
SNK_LOW uintptr_t address(const void* p) { return reinterpret_cast<uintptr_t>(p); }
SNK_LOW void* pointer(uintptr_t a) { return reinterpret_cast<void*>(a); }

// -- atomics --------------------------------------------------------------------------------
//
// On integers of 8 to 64 bits and pointers; the order is always written.

#if defined(__GNUC__) || defined(__clang__)
enum class Order : int { relaxed = __ATOMIC_RELAXED, acquire = __ATOMIC_ACQUIRE, release = __ATOMIC_RELEASE, acq_rel = __ATOMIC_ACQ_REL, seq_cst = __ATOMIC_SEQ_CST };
#else
enum class Order : int { relaxed, acquire, release, acq_rel, seq_cst };
#endif

// What compare_exchange found, and whether it was what was expected (and so replaced).
template <class T>
struct Exchanged {
    T found;
    bool done;
};

#if defined(__GNUC__) || defined(__clang__)
template <class T>
SNK_LOW T atomic_load(const T* p, Order o) { return __atomic_load_n(p, static_cast<int>(o)); }
template <class T>
SNK_LOW void atomic_store(T* p, T v, Order o) { __atomic_store_n(p, v, static_cast<int>(o)); }
template <class T>
SNK_LOW T exchange(T* p, T v, Order o) { return __atomic_exchange_n(p, v, static_cast<int>(o)); }
template <class T>
SNK_LOW Exchanged<T> compare_exchange(T* p, T expected, T v, Order done, Order failed)
{
    const bool ok = __atomic_compare_exchange_n(p, &expected, v, false, static_cast<int>(done), static_cast<int>(failed));
    return {expected, ok};
}
template <class T>
SNK_LOW T fetch_add(T* p, T v, Order o) { return __atomic_fetch_add(p, v, static_cast<int>(o)); }
template <class T>
SNK_LOW T fetch_or(T* p, T v, Order o) { return __atomic_fetch_or(p, v, static_cast<int>(o)); }
template <class T>
SNK_LOW T fetch_and(T* p, T v, Order o) { return __atomic_fetch_and(p, v, static_cast<int>(o)); }
SNK_LOW void fence(Order o) { __atomic_thread_fence(static_cast<int>(o)); }
#else
namespace detail {
SNK_LOW std::memory_order order(Order o)
{
    return o == Order::relaxed ? std::memory_order_relaxed : o == Order::acquire ? std::memory_order_acquire
         : o == Order::release ? std::memory_order_release : o == Order::acq_rel ? std::memory_order_acq_rel : std::memory_order_seq_cst;
}
}  // namespace detail
template <class T>
SNK_LOW T atomic_load(const T* p, Order o) { return std::atomic_ref<T>(*const_cast<T*>(p)).load(detail::order(o)); }
template <class T>
SNK_LOW void atomic_store(T* p, T v, Order o) { std::atomic_ref<T>(*p).store(v, detail::order(o)); }
template <class T>
SNK_LOW T exchange(T* p, T v, Order o) { return std::atomic_ref<T>(*p).exchange(v, detail::order(o)); }
template <class T>
SNK_LOW Exchanged<T> compare_exchange(T* p, T expected, T v, Order done, Order failed)
{
    const bool ok = std::atomic_ref<T>(*p).compare_exchange_strong(expected, v, detail::order(done), detail::order(failed));
    return {expected, ok};
}
template <class T>
SNK_LOW T fetch_add(T* p, T v, Order o) { return std::atomic_ref<T>(*p).fetch_add(v, detail::order(o)); }
template <class T>
SNK_LOW T fetch_or(T* p, T v, Order o) { return std::atomic_ref<T>(*p).fetch_or(v, detail::order(o)); }
template <class T>
SNK_LOW T fetch_and(T* p, T v, Order o) { return std::atomic_ref<T>(*p).fetch_and(v, detail::order(o)); }
SNK_LOW void fence(Order o) { std::atomic_thread_fence(detail::order(o)); }
#endif

// -- arithmetic C has no portable word for -----------------------------------------------------

// A sum, a difference or a product, wrapped to T, and whether it left T's range (32 or 64 bits).
template <class T>
struct Checked {
    T value;
    bool overflow;
};
#if defined(__GNUC__) || defined(__clang__)
template <class T>
SNK_LOW Checked<T> add_overflow(T a, T b)
{
    T r;
    const bool o = __builtin_add_overflow(a, b, &r);
    return {r, o};
}
template <class T>
SNK_LOW Checked<T> sub_overflow(T a, T b)
{
    T r;
    const bool o = __builtin_sub_overflow(a, b, &r);
    return {r, o};
}
template <class T>
SNK_LOW Checked<T> mul_overflow(T a, T b)
{
    T r;
    const bool o = __builtin_mul_overflow(a, b, &r);
    return {r, o};
}
#else
SNK_LOW Checked<int64_t> add_overflow(int64_t a, int64_t b)
{
    const int64_t r = static_cast<int64_t>(static_cast<uint64_t>(a) + static_cast<uint64_t>(b));
    return {r, ((a ^ r) & (b ^ r)) < 0};
}
SNK_LOW Checked<uint64_t> add_overflow(uint64_t a, uint64_t b) { return {a + b, a + b < a}; }
SNK_LOW Checked<int64_t> sub_overflow(int64_t a, int64_t b)
{
    const int64_t r = static_cast<int64_t>(static_cast<uint64_t>(a) - static_cast<uint64_t>(b));
    return {r, ((a ^ b) & (a ^ r)) < 0};
}
SNK_LOW Checked<uint64_t> sub_overflow(uint64_t a, uint64_t b) { return {a - b, a < b}; }
#endif

// The 128-bit product.
struct Wide {
    uint64_t lo;
    uint64_t hi;
};
SNK_LOW Wide mul_wide(uint64_t a, uint64_t b)
{
#if defined(__SIZEOF_INT128__) && !(defined(__wasm__) && !defined(__wasm_wide_arithmetic__))   // (there it is a call)
    const unsigned __int128 r = static_cast<unsigned __int128>(a) * b;
    return {static_cast<uint64_t>(r), static_cast<uint64_t>(r >> 64)};
#elif defined(_MSC_VER) && defined(_M_X64)
    uint64_t hi = 0;
    const uint64_t lo = _umul128(a, b, &hi);
    return {lo, hi};
#else
    const uint64_t a0 = a & 0xFFFFFFFFu, a1 = a >> 32, b0 = b & 0xFFFFFFFFu, b1 = b >> 32;
    const uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0;
    const uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFu) + (p10 & 0xFFFFFFFFu);
    return {(mid << 32) | (p00 & 0xFFFFFFFFu), a1 * b1 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)};
#endif
}

#if !defined(__GNUC__) && !defined(__clang__)
// (by the 128-bit product, whose own forms are chosen above: _mul128 is x64's alone)
SNK_LOW Checked<uint64_t> mul_overflow(uint64_t a, uint64_t b)
{
    const Wide w = mul_wide(a, b);
    return {w.lo, w.hi != 0};
}
SNK_LOW Checked<int64_t> mul_overflow(int64_t a, int64_t b)
{
    const uint64_t ua = static_cast<uint64_t>(a), ub = static_cast<uint64_t>(b);
    const Wide w = mul_wide(ua, ub);
    // the signed product's upper half: each negative factor counted 2**64 too much
    const uint64_t hi = w.hi - (a < 0 ? ub : 0) - (b < 0 ? ua : 0);
    return {static_cast<int64_t>(w.lo), hi != (w.lo >> 63 != 0 ? ~uint64_t{0} : 0)};
}
#endif

// The zeros above the highest bit set, the type's width for 0.
SNK_LOW int count_zeros(uint32_t x)
{
#if defined(__GNUC__) || defined(__clang__)
    return x == 0 ? 32 : __builtin_clz(x);
#else
    unsigned long i = 0;
    return _BitScanReverse(&i, x) ? 31 - static_cast<int>(i) : 32;
#endif
}
SNK_LOW int count_zeros(uint64_t x)
{
    const uint32_t hi = static_cast<uint32_t>(x >> 32);
#if defined(__GNUC__) || defined(__clang__)
    (void)hi;
    return x == 0 ? 64 : __builtin_clzll(x);
#else
    return hi != 0 ? count_zeros(hi) : 32 + count_zeros(static_cast<uint32_t>(x));
#endif
}
// The bits set. (Clang writes them out, by vectors in a loop; GCC would call its library where the
// machine's instruction was not asked for.)
SNK_LOW int count_ones(uint64_t x)
{
#if defined(__clang__)
    return __builtin_popcountll(x);
#else
    x = x - ((x >> 1) & 0x5555555555555555u);
    x = (x & 0x3333333333333333u) + ((x >> 2) & 0x3333333333333333u);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0Fu;
    return static_cast<int>((x * 0x0101010101010101u) >> 56);
#endif
}
SNK_LOW uint32_t byte_swap(uint32_t x) { return (x >> 24) | ((x >> 8) & 0xFF00u) | ((x << 8) & 0xFF0000u) | (x << 24); }
SNK_LOW uint64_t byte_swap(uint64_t x)
{
    return static_cast<uint64_t>(byte_swap(static_cast<uint32_t>(x))) << 32 | byte_swap(static_cast<uint32_t>(x >> 32));
}

// Proposed: the eight bytes n bytes on, of any alignment, the first of them the lowest, on every machine.
SNK_LOW uint64_t load_little(const void* p, size_t n)
{
    const uint64_t w = load_at<uint64_t>(p, n);
#if defined(__BYTE_ORDER__) && defined(__ORDER_BIG_ENDIAN__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
    return byte_swap(w);
#else
    return w;
#endif
}

// Proposed: and back.
SNK_LOW void store_little(void* p, size_t n, uint64_t w)
{
#if defined(__BYTE_ORDER__) && defined(__ORDER_BIG_ENDIAN__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
    store_at<uint64_t>(p, n, byte_swap(w));
#else
    store_at<uint64_t>(p, n, w);
#endif
}

// Proposed: a double as its 64 bits, and back.
SNK_LOW uint64_t bits_of(double x) { return load_at<uint64_t>(&x, 0); }
SNK_LOW double double_of(uint64_t bits) { return load_at<double>(&bits, 0); }

}  // namespace snakehead::low
