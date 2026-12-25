// What the runtime would gain for the readable form: the reviewer's variant (rd3) of rd2/e1/fin3/snk_read.hpp.
// Differences: slots have names, not numbers (SNK_ROOTS, SNK_KEEP, SNK_DROP); the words SNK_OK and
// SNK_LOOP are gone (SNK_CHECK, SNK_GC, SNK_POLL say each thing once); a few words for the program's
// own operations (py::new_, py::owned, py::raise_).
#pragma once
#include <variant>
#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"
#undef SNK_ROOTS
#if defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
#define SNK_POLL_() true
#else
#define SNK_POLL_() snakehead::safepoint()
#endif
#undef SNK_POLL
#undef SNK_SAFEPOINT
#define SNK_SAFEPOINT(line) SNK_REQUIRE(SNK_POLL_(), line)

// ---- a macro applied to each element of a list (C++20 __VA_OPT__): a chain of 512 macros, as a macro
// cannot call itself; the rescanning loop (EXPAND(EXPAND(...))) took 7 ms a use ----
#define SNK_EACH_(M, ...) __VA_OPT__(SNK_E1_(M, __VA_ARGS__))
#include "snk_each.hpp"   // SNK_E1_ ... SNK_E512_, one line each (generated)
#define SNK_CAT_(A, B) SNK_CAT2_(A, B)
#define SNK_CAT2_(A, B) A##B
// whether an element starts with a parenthesis: (str) text
#define SNK_IS_PAREN_(X) SNK_SECOND_(SNK_PAREN_PROBE_ X, 0, )
#define SNK_PAREN_PROBE_(...) ~, 1,
#define SNK_SECOND_(...) SNK_SECOND2_(__VA_ARGS__)
#define SNK_SECOND2_(A, B, ...) B
// of (T) name: T, and name
#define SNK_TYPE_OF_(X) SNK_HEAD_(SNK_TYPE_PROBE_ X, )
#define SNK_TYPE_PROBE_(...) (__VA_ARGS__),
#define SNK_HEAD_(...) SNK_HEAD2_(__VA_ARGS__)
#define SNK_HEAD2_(X, ...) SNK_REM_ X
#define SNK_REM_(...) __VA_ARGS__
#define SNK_NAME_OF_(X) SNK_EAT_ X
#define SNK_EAT_(...)

// ---- a function's head ----
// SNK_DEF("add", 16, void): the traceback's record, what a failed test returns, the depth count.
#define SNK_DEF(NAME, LINE, ...)                                                                   \
    static constexpr snakehead::Function fn_{NAME, snk_file_, LINE};                               \
    SNK_FRAME(__VA_ARGS__);                                                                        \
    SNK_ENTER()
// The same in a function on a cycle of calls (it also asks for a pending interrupt).
#define SNK_DEF_RECURSIVE(NAME, LINE, ...)                                                         \
    static constexpr snakehead::Function fn_{NAME, snk_file_, LINE};                               \
    SNK_FRAME(__VA_ARGS__);                                                                        \
    SNK_ENTER_POLL()

// ---- the collector's roots, by name ----
// SNK_ROOTS(this, item, n, (str) text): the frame of the references the function keeps across a call.
// A bare name is a parameter or a local declared above: its slot has its type, and it is stored at
// once. (T) name is a local declared later: SNK_KEEP(name) stores it where it gets a value.
// The frame is the one of today (snakehead::shadow::Roots<T...>), the names an enumeration over it.
#define SNK_ROOTS(...)                                                                             \
    struct snk_k_ { enum { SNK_EACH_(SNK_ROOT_NAME_, __VA_ARGS__) }; };              \
    snakehead::Context& snk_roots_ctx_ = depth_.context();                                         \
    snakehead::shadow::RootsAfter<void SNK_EACH_(SNK_ROOT_TYPE_, __VA_ARGS__)> snk_roots_{snk_roots_ctx_}; \
    snakehead::shadow::Unlink snk_unlink_{snk_roots_ctx_, snk_roots_.prev};                        \
    ((void)0 SNK_EACH_(SNK_ROOT_STORE_, __VA_ARGS__))
#define SNK_ROOT_NAME_(X) SNK_CAT_(SNK_ROOT_NAME_, SNK_IS_PAREN_(X))(X)
#define SNK_ROOT_NAME_0(X) k_##X,
#define SNK_ROOT_NAME_1(X) SNK_CAT_(k_, SNK_NAME_OF_(X)),
#define SNK_ROOT_TYPE_(X) SNK_CAT_(SNK_ROOT_TYPE_, SNK_IS_PAREN_(X))(X)
#define SNK_ROOT_TYPE_0(X) , decltype(X)
#define SNK_ROOT_TYPE_1(X) , SNK_TYPE_OF_(X)
#define SNK_ROOT_STORE_(X) SNK_CAT_(SNK_ROOT_STORE_, SNK_IS_PAREN_(X))(X)
#define SNK_ROOT_STORE_0(X) , snakehead::shadow::root<snk_k_::k_##X>(snk_roots_, X)
#define SNK_ROOT_STORE_1(X)
// SNK_KEEP(text), SNK_KEEP(a, b): the locals' values into their slots (after a declaration or an assignment).
// (One to eight names, picked by their number: no loop of the preprocessor's, which is slow.)
#define SNK_KEEP(...) (SNK_PICK_(__VA_ARGS__, SNK_K8_, SNK_K7_, SNK_K6_, SNK_K5_, SNK_K4_, SNK_K3_, SNK_K2_, SNK_K1_, )(__VA_ARGS__))
#define SNK_PICK_(A, B, C, D, E, F, G, H, N, ...) N
#define SNK_K1_(X) snakehead::shadow::root<snk_k_::k_##X>(snk_roots_, X)
#define SNK_K2_(X, ...) SNK_K1_(X), SNK_K1_(__VA_ARGS__)
#define SNK_K3_(X, ...) SNK_K1_(X), SNK_K2_(__VA_ARGS__)
#define SNK_K4_(X, ...) SNK_K1_(X), SNK_K3_(__VA_ARGS__)
#define SNK_K5_(X, ...) SNK_K1_(X), SNK_K4_(__VA_ARGS__)
#define SNK_K6_(X, ...) SNK_K1_(X), SNK_K5_(__VA_ARGS__)
#define SNK_K7_(X, ...) SNK_K1_(X), SNK_K6_(__VA_ARGS__)
#define SNK_K8_(X, ...) SNK_K1_(X), SNK_K7_(__VA_ARGS__)
// SNK_KEEP_AS(result, result = a): a value into a slot that is not spelt as the slot's name.
#define SNK_KEEP_AS(NAME, ...) snakehead::shadow::root<snk_k_::k_##NAME>(snk_roots_, __VA_ARGS__)
// SNK_DROP(item, n): the locals are not used again; their slots are emptied.
#define SNK_DROP(...) (SNK_PICK_(__VA_ARGS__, SNK_D8_, SNK_D7_, SNK_D6_, SNK_D5_, SNK_D4_, SNK_D3_, SNK_D2_, SNK_D1_, )(__VA_ARGS__))
#define SNK_D1_(X) snakehead::shadow::unroot<snk_k_::k_##X>(snk_roots_)
#define SNK_D2_(X, ...) SNK_D1_(X), SNK_D1_(__VA_ARGS__)
#define SNK_D3_(X, ...) SNK_D1_(X), SNK_D2_(__VA_ARGS__)
#define SNK_D4_(X, ...) SNK_D1_(X), SNK_D3_(__VA_ARGS__)
#define SNK_D5_(X, ...) SNK_D1_(X), SNK_D4_(__VA_ARGS__)
#define SNK_D6_(X, ...) SNK_D1_(X), SNK_D5_(__VA_ARGS__)
#define SNK_D7_(X, ...) SNK_D1_(X), SNK_D6_(__VA_ARGS__)
#define SNK_D8_(X, ...) SNK_D1_(X), SNK_D7_(__VA_ARGS__)

// ---- the three things that happen between statements ----
//   SNK_CHECK(line)   an exception is pending: return (the traceback gets this line)   [check.hpp, as today]
//   SNK_GC()          the collector may run here (a safe point)
//   SNK_POLL(line)    at a loop's head: KeyboardInterrupt is pending: return            [today's SNK_SAFEPOINT]
// and the two pairs that stand together 20,000 and 5,600 times, each one statement, named as the pair:
//   SNK_CHECK_GC(line) = SNK_CHECK(line); SNK_GC();      SNK_GC_POLL(line) = SNK_GC(); SNK_POLL(line);
#define SNK_GC() snakehead::shadow::safe_point()
#define SNK_POLL(LINE) SNK_SAFEPOINT(LINE)
#define SNK_CHECK_GC(LINE)                                                                         \
    if (snakehead::raised()) [[unlikely]] {                                                        \
        SNK_HERE_(LINE);                                                                           \
        return snk_ret_();                                                                         \
    } else                                                                                         \
        snakehead::shadow::safe_point()
#define SNK_GC_POLL(LINE)                                                                          \
    if (snakehead::shadow::safe_point(), !SNK_POLL_()) [[unlikely]] {                              \
        SNK_HERE_(LINE);                                                                           \
        return snk_ret_();                                                                         \
    } else                                                                                         \
        (void)0
// in a function without a frame: the references it holds here, put into a frame only if a collection runs
#define SNK_GC_WITH(...) snakehead::shadow::safe_point_with(__VA_ARGS__)

namespace snakehead::shadow {
template <class, class... Ts>
using RootsAfter = Roots<Ts...>;
}  // namespace snakehead::shadow

namespace snakehead {
// Optional[T], the type it is today.
template <class T>
using Optional = std::variant<T, std::monostate>;
// None in comparisons and where a value is given: x == none, x != none.
struct none_t {
    template <class T>
    SNAKEHEAD_INLINE constexpr operator T*() const noexcept { return nullptr; }
    template <class... Ts>
        requires(std::is_same_v<Ts, std::monostate> || ...)
    SNAKEHEAD_INLINE constexpr operator std::variant<Ts...>() const noexcept { return std::variant<Ts...>{std::in_place_type<std::monostate>}; }
};
inline constexpr none_t none{};
template <class T>
SNAKEHEAD_INLINE constexpr bool operator==(T* p, none_t) noexcept { return p == nullptr; }
template <class T>
SNAKEHEAD_INLINE constexpr bool operator==(const member<T>& p, none_t) noexcept { return p == nullptr; }
template <class... Ts>
SNAKEHEAD_INLINE constexpr bool operator==(const std::variant<Ts...>& v, none_t) noexcept { return std::holds_alternative<std::monostate>(v); }
// The value of an optional known to hold one (after a test): *x.
template <class T>
SNAKEHEAD_INLINE constexpr T& operator*(std::variant<T, std::monostate>& v) noexcept { return *std::get_if<0>(&v); }
template <class T>
SNAKEHEAD_INLINE constexpr const T& operator*(const std::variant<T, std::monostate>& v) noexcept { return *std::get_if<0>(&v); }
// Optional<T>{some, x}: the optional that holds x, made in place.
inline constexpr std::in_place_index_t<0> some{};
inline constexpr std::in_place_index_t<1> nothing{};
// A class's fields, traced.
template <class... Ts>
SNAKEHEAD_INLINE void trace_all(Tracer& t, const Ts&... fields) { (trace(t, fields), ...); }
// The truth of an optional str or int: it holds a value, and that value is true.
SNAKEHEAD_INLINE bool truthy(const Optional<str>& v) { return !(v == none) && len(*v) != 0; }
SNAKEHEAD_INLINE bool truthy(const Optional<Int>& v) { return !(v == none) && *v != 0; }

// Item("pen", 120, tags): the object made and its __init__ run. (make<T>() and init(), in one word.)
template <class T, class... A>
SNAKEHEAD_INLINE T* new_(A&&... args) { return init(make<T>(), std::forward<A>(args)...); }
// The same where __init__ may allocate: a slot keeps the new object while it runs.
template <class T, class... A>
SNAKEHEAD_INLINE T* new_kept(A&&... args) { return init_rooted(make<T>(), std::forward<A>(args)...); }
// The same for an object whose storage is in the function's frame.
template <class T, class... A>
SNAKEHEAD_INLINE T* new_in(stack<T>& storage, A&&... args) { return init(storage.make(), std::forward<A>(args)...); }
template <class T, class... A>
SNAKEHEAD_INLINE T* new_kept_in(stack<T>& storage, A&&... args) { return init_rooted(storage.make(), std::forward<A>(args)...); }

// owned(n) += x: n's old value is this function's alone, so the sum may reuse it (own::add<1>).
struct owned {
    Int& x;
    SNAKEHEAD_INLINE explicit owned(Int& v) noexcept : x(v) {}
    SNAKEHEAD_INLINE void operator+=(const Int& b) { x = own::add<1>(x, b); }
    SNAKEHEAD_INLINE void operator-=(const Int& b) { x = own::sub<1>(x, b); }
    SNAKEHEAD_INLINE void operator*=(const Int& b) { x = own::mul<1>(x, b); }
};
}  // namespace snakehead

namespace snakehead {
// ValueError(text), to raise: the exception made of its arguments (boxed, as exception_with takes them).
template <class E, class... A>
SNAKEHEAD_INLINE E* exception(const A&... a) { return exception_with<E>(box(a)...); }
// item_or(count, key, 0) += n: d[key] = d.get(key, 0) + n in one lookup (dict's add_or).
template <class K, class V>
struct item_or {
    const dict<K, V>& d;
    const K& key;
    const V& otherwise;
    SNAKEHEAD_INLINE item_or(const dict<K, V>& d_, const K& k, const V& o) noexcept : d(d_), key(k), otherwise(o) {}
    SNAKEHEAD_INLINE void operator+=(const V& x) const { d.add_or(key, otherwise, x); }
};
template <class K, class V, class K2, class V2>
item_or(const dict<K, V>&, const K2&, const V2&) -> item_or<K, V>;
}  // namespace snakehead

// A class's tables for the collector and for reflection (the usual case: no finalizer, no base).
#define SNK_CLASS_TABLES(C, NAME, MODULE)                                                          \
    const snakehead::GcType C::gc_type{sizeof(C), &snakehead::trace_object<C>, nullptr, false, 0, &C::descriptor}; \
    const snakehead::Descriptor C::descriptor{NAME, nullptr, &C::gc_type, MODULE, snakehead::type_id(MODULE, NAME), \
                                              snakehead::Kind::Class, 0, snakehead::object_offset_of<C>}
#define SNK_CLASS                                                                                  \
    static const snakehead::GcType gc_type;                                                        \
    static const snakehead::Descriptor descriptor;                                                 \
    void trace_fields(snakehead::Tracer& t) const
// try / except as blocks. The bodies are lambdas of snakehead::try_, as before.
#define SNK_TRY snakehead::try_([&] { SNK_FRAME(void);
#define SNK_EXCEPT(T, NAME) }, snakehead::except<T>([&](T* NAME) { SNK_FRAME(void);
#define SNK_END_TRY })); SNK_PASS
