// SPDX-License-Identifier: MIT
// Built-in functions of Python's beyond the containers' methods: round, divmod, pow with a
// modulus, hash (CPython 3.14's values on 64-bit platforms), frozenset, and the iterators of
// iter(), reversed(), map() and filter().
// The hashes' values are the core's (snakehead/core/hash.hpp).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cmath>
#include <cstdint>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#endif

#include "core.hpp"
#include "dict.hpp"
#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// -- round ---------------------------------------------------------------------------------

// round(x) of a float: the nearest int, a half to the even one; nan is a ValueError and an
// infinity an OverflowError, as CPython raises them (pending, the result 0); a result beyond 64
// bits is a big int (with int = "native" an int's overflow, a fault).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int round_float(double x)
{
    expect_clear();
    if (std::isnan(x)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"), Int{};
    if (std::isinf(x)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"), Int{};
    // the default rounding mode rounds a half to even, as CPython's round_half_even does
    const double r = std::nearbyint(x);
    if (!detail::word_holds(r)) [[unlikely]]
#if SNAKEHEAD_BIGINT
        return Int::of_word(bigint::from_double(r));
#else
        return raise_kind(FaultKind::OverflowError, snakehead::detail::float_past_int), Int{};
#endif
    return Int(static_cast<std::int64_t>(r));
}

// The work of the functions below, out of line; the checks stay inline.
namespace detail {
double round_digits(double x, std::int64_t ndigits);   // an infinity where it is beyond double
std::int64_t round_int_digits(std::int64_t v, std::int64_t ndigits);   // wrapped modulo 2**64
bool pow_mod(std::int64_t base, std::int64_t exp, std::int64_t mod, std::int64_t& out);   // false: no inverse
int hash_double_32(double v);          // a float's hash() on a 32-bit machine (hash_whole_32); not a nan
}  // namespace detail

// round(x, ndigits) of a float: x correctly rounded to ndigits decimal places (a half to
// even, on x's exact binary value), as CPython's double_round gives it; a result beyond
// double is an OverflowError (pending, the result 0).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE double round_float_digits(double x, Int ndigits)
{
    expect_clear();
    const double r = detail::round_digits(x, ndigits.clamped());
    if (std::isinf(r) && !std::isinf(x)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "rounded value too large to represent"), 0.0;
    return r;
}

// round(n, ndigits) of an int: n itself for ndigits >= 0, otherwise rounded to a multiple of
// 10 ** -ndigits, a half to even (with int = "native" a result beyond 64 bits wraps modulo 2**64, as
// int arithmetic does, specification 3.3).
#if SNAKEHEAD_BIGINT
inline Int round_int_digits(Int n, Int ndigits)
{
    if (ndigits.sign() >= 0)
        return n;
    // 10 ** k is above 2 ** (3 * k): past 2 * abs(n) the answer is 0, however large k is
    if (!ndigits.is_small() || -ndigits.value() > bigint::bit_length(n.word()) / 3 + 1)
        return 0;
    const Int p = ipow(Int(10), -ndigits.value());
    Int q = floordiv(n, p);
    const Int r = n - q * p, twice = r + r;
    if (twice > p || (twice == p && (q & Int(1)) != Int(0)))
        q = q + Int(1);
    return q * p;
}
#else
SNAKEHEAD_INLINE Int round_int_digits(Int n, Int ndigits) { return Int::wrapped(detail::round_int_digits(n.value(), ndigits.value())); }
#endif

// -- divmod and pow ------------------------------------------------------------------------

// divmod(a, b): (a // b, a % b), as CPython's int and float divmod compute them; a zero b is a
// ZeroDivisionError (pending, the result (0, 0)).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::pair<Int, Int> divmod_int(Int a, Int b)
{
    Int q;
    if (!floordiv(a, b, q)) [[unlikely]]
        return {};
    return {q, a % b};
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE std::pair<double, double> divmod_float(double a, double b)
{
    double q = 0.0;
    if (!floordiv(a, b, q)) [[unlikely]]
        return {};
    return {q, mod(a, b)};
}

// pow(base, exp, mod) of ints: base ** exp % mod without the power's size, a negative exp
// through base's inverse modulo mod (CPython 3.8's); mod 0 and a base with no inverse are
// ValueErrors (pending, the result 0).
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int pow_mod(Int base, Int exp, Int mod)
{
    expect_clear();
    if (mod == Int(0)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "pow() 3rd argument cannot be 0"), Int{};
#if SNAKEHEAD_BIGINT
    if (!base.is_small() || !exp.is_small() || !mod.is_small()) [[unlikely]]
        return Int::of_word(bigint::pow_mod(base.word(), exp.word(), mod.word()));
#endif
    std::int64_t out;
    if (!detail::pow_mod(base.value(), exp.value(), mod.value(), out)) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "base is not invertible for the given modulus"), Int{};
    return Int(out);
}

// -- id ------------------------------------------------------------------------------------

// id(x) of a value with an identity of its own (the checker takes an object, a list, a dict or a
// set; bytes.hpp a bytearray): the collector's identity number of its heap object
// (snakehead::gc::identity), the same for the object's whole life even if a collector moves it,
// as CPython's id() is the same; not the object's address.
inline std::uint64_t identity_of(const snakehead::gc::Object* o)
{
    std::uint64_t n = 0;
    const snakehead::gc::Status status = object_identity(o, &n);
    if (status != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(status);
    return n;
}
inline Int id_number(const snakehead::gc::Object* o)
{
    const std::uint64_t n = identity_of(o);
    // (an even one is the address of an object in a function's frame, whose low bits say which)
    if constexpr (detail::word_bits == 32)
        if ((n & 1) == 0)
            return Int::wrapped(static_cast<std::int64_t>(n & 0x7fffffff));
    return Int::fit(static_cast<std::int64_t>(n));
}

// object.__hash__ of an object whose class has no __hash__ (dynamic code, both paths): from its
// identity, as CPython's is from its id(): of a number (odd), its half, so that consecutive
// numbers fill a table's slots, on top of a constant whose low bits are 0: an object does not
// meet the small int that another's __hash__ gives, whose __eq__ may call the two equal (nor
// does CPython's, of an address); of an address (even: an object outside every heap), the
// address rotated right by 4 bits, as CPython rotates its id. The caller applies snk_hash_fix.
inline std::int64_t identity_hash(const snakehead::gc::Object* o)
{
    const std::uint64_t n = identity_of(o);
    if ((n & 1) != 0) {
        constexpr std::int64_t base = detail::word_bits == 32 ? 0x2b5d0000 : 0x2b5d4f1a90000000;
        return base + static_cast<std::int64_t>(n >> 1);
    }
    return static_cast<std::int64_t>((n >> 4) | (n << (8 * sizeof(std::uint64_t) - 4)));
}
template <class T>
    requires std::is_base_of_v<snakehead::gc::Object, T>
Int id_of(const T* o)
{
    return id_number(o);
}
template <class T>
Int id_of(const list<T>& xs)
{
    return id_number(xs.object());
}
template <class K, class V>
Int id_of(const dict<K, V>& d)
{
    return id_number(d.object());
}
template <class T>
Int id_of(const set<T>& s)
{
    return id_number(s.object());
}

// -- hash ----------------------------------------------------------------------------------

// hash(x) as CPython 3.14 gives it on a 64-bit platform: of an int, its value modulo the
// Mersenne prime 2 ** 61 - 1 (with its sign); of a float, the same of its exact value (so
// hash(2.0) == hash(2)), infinities +-314159, and a nan's its bits' (CPython hashes the
// float object's identity, which PyPy makes of the bits); of a str, SipHash-1-3 of its code points as CPython stores them
// with the process's secret, random as CPython's (or CPython's of the same seed: SNAKEHEAD_HASH_SEED);
// of a tuple, CPython's xxHash-based combination; of a frozenset, CPython's
// shuffled exclusive or. -1 is never a hash: CPython gives -2 instead.
namespace detail {
// A whole number's hash() with an int of 32 bits: CPython's on a 32-bit machine, modulo 2**31 - 1
inline Int hash_whole_32(bool negative, std::uint64_t magnitude)
{
    const auto h = static_cast<int>(magnitude % 0x7fffffffu);
    return Int(!negative ? h : h == 1 ? -2 : -h);
}
}  // namespace detail
inline Int hash_int(Int v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) [[unlikely]]
        return bigint::hash(v.word());
#endif
    if constexpr (detail::word_bits == 32)
        return detail::hash_whole_32(v.value() < 0, static_cast<std::uint64_t>(v.value() < 0 ? -v.value() : v.value()));
    return Int(snk_hash_i64(v.value()));
}
// hash(x) of a u64: its value modulo 2 ** 61 - 1, above 2**63 - 1 too (never -1)
inline Int hash_u64(std::uint64_t v)
{
    if constexpr (detail::word_bits == 32)
        return detail::hash_whole_32(false, v);
    return Int(snk_hash_u64(v));
}
// ... of an i64 beside an int of 32 bits
inline Int hash_i64(std::int64_t v)
{
    if constexpr (detail::word_bits == 32)
        return detail::hash_whole_32(v < 0, v < 0 ? 0 - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v));
    return Int(snk_hash_i64(v));
}
SNAKEHEAD_RAISES SNAKEHEAD_INLINE Int hash_float(double v)
{
    expect_clear();
    return detail::word_bits == 32 ? Int(detail::hash_double_32(v)) : Int(snk_hash_double(v));
}
Int hash_str(const str& s);
class bytes;
namespace detail {
// hash() of a str and of a bytes, with no Int made (a big one is an object of the heap)
std::int64_t hash_text(const str& s);
std::int64_t hash_binary(const bytes& b);
}  // namespace detail
SNAKEHEAD_INLINE Int hash_bool(bool v) { return v ? 1 : 0; }
// hash(obj) of an object with its own __hash__: what it gives, as CPython's slot_tp_hash takes it: as it
// is in 64 bits, an int's hash above them, and -1 made -2
namespace detail {
inline std::int64_t hash_word(Int h)
{
    std::int64_t v;
#if SNAKEHEAD_BIGINT
    if (!h.is_small()) {
        if (!bigint::to_i64(h.word(), v)) [[unlikely]]
            v = bigint::hash(h.word());
    } else
#endif
        v = h.value();
    return v == -1 ? -2 : v;
}
}  // namespace detail
SNAKEHEAD_INLINE Int hash_result(Int h) { return Int(detail::hash_word(h)); }

namespace detail {
inline std::int64_t hash_of(Int v) { return hash_int(v).value(); }
inline std::int64_t hash_of(double v) { return hash_float(v).value(); }
inline std::int64_t hash_of(bool v) { return v ? 1 : 0; }
inline std::int64_t hash_of(const str& s) { return hash_seen_word(hash_text(s)); }
template <class A, class B>
std::int64_t hash_of(const std::pair<A, B>& p);
template <class... Ts>
std::int64_t hash_of(const std::tuple<Ts...>& t);

// None's hash as the program sees it (generated code names it)
inline constexpr std::int64_t hash_of_none = hash_seen_word(snk_hash_none);
// The __hash__ @dataclass generates: of the fields as a tuple hashes
template <class T>
std::int64_t field_hash(const T& v)
{
    return element_hash(v);
}
template <class T>
std::int64_t field_hash(const member<T>& v)
{
    return element_hash(static_cast<T*>(v));
}
template <class... Ts>
std::int64_t hash_of_fields(const Ts&... xs)
{
    std::uint64_t acc = snk_hash_tuple_start;
    static_cast<void>(((acc = snk_hash_tuple_add(acc, field_hash(xs)), hashes_on<Ts>()) && ...));
    return snk_hash_tuple_end(acc, sizeof...(Ts));
}
template <class A, class B>
std::int64_t hash_of(const std::pair<A, B>& p)
{
    std::uint64_t acc = snk_hash_tuple_start;
    acc = snk_hash_tuple_add(acc, element_hash(p.first));
    if (hashes_on<A>())
        acc = snk_hash_tuple_add(acc, element_hash(p.second));
    return snk_hash_tuple_end(acc, 2);
}
template <class... Ts>
std::int64_t hash_of(const std::tuple<Ts...>& t)
{
    std::uint64_t acc = snk_hash_tuple_start;
    std::apply([&](const auto&... xs) { static_cast<void>(((acc = snk_hash_tuple_add(acc, element_hash(xs)), hashes_on<std::decay_t<decltype(xs)>>()) && ...)); }, t);
    return snk_hash_tuple_end(acc, sizeof...(Ts));
}
}  // namespace detail

template <class A, class B>
Int hash_tuple(const std::pair<A, B>& p)
{
    return Int(detail::hash_of(p));
}
template <class... Ts>
Int hash_tuple(const std::tuple<Ts...>& t)
{
    return Int(detail::hash_of(t));
}

// -- frozenset -----------------------------------------------------------------------------

// frozenset[T]: a set no method changes, so it is hashable: a dict key, a set's element. It
// shares the set's table (SetObject); made from a set or a list (a copy), or empty.
template <class T>
class frozenset {
public:
    frozenset() : o_(make<SetObject<T>>()) {}
    explicit constexpr frozenset(SetObject<T>* o) : o_(o) {}
    // a handle on an object (null: a local that has no value yet, snakehead::unset and unfilled)
    static constexpr frozenset of_object(SetObject<T>* o) { return frozenset(o); }

    Int size() const { return Int::of_size(static_cast<std::size_t>(o_->table.used)); }
    SNAKEHEAD_INLINE bool contains(const T& item) const
    {
        return o_->table.find(item) >= 0;
    }

    // sorted(s): the one way to walk it, as a set's
    list<T> sorted() const
    {
        std::vector<T> items;
        each([&](const T& item) { items.push_back(item); });
        list<T> out;
        for (const T& item : items)
            out.append(item);
        out.sort();   // (CPython's sort: a float that is no number is in no order with the others, which std::sort may not be given)
        return out;
    }

    // a | b, a & b, a - b, a ^ b: new frozensets, as a set's
    friend frozenset operator|(const frozenset& a, const frozenset& b)
    {
        frozenset out;
        out.o_->table.union_of(a.o_->table, b.o_->table);
        return out;
    }
    friend frozenset operator&(const frozenset& a, const frozenset& b)
    {
        frozenset out;
        out.o_->table.intersection(a.o_->table, b.o_->table);
        return out;
    }
    friend frozenset operator-(const frozenset& a, const frozenset& b)
    {
        frozenset out;
        out.o_->table.difference(a.o_->table, b.o_->table);
        return out;
    }
    friend frozenset operator^(const frozenset& a, const frozenset& b)
    {
        frozenset out;
        out.o_->table.merge(b.o_->table);
        out.o_->table.symmetric_difference_update(a.o_->table);
        return out;
    }
    // ==: the same elements
    friend bool operator==(const frozenset& a, const frozenset& b) { return a.set_() == b.set_(); }
    // a <= b: a is a subset of b (issubset); a < b a proper one
    friend bool operator<=(const frozenset& a, const frozenset& b) { return a.size() <= b.size() && a.set_().within(b.set_()); }
    friend bool operator<(const frozenset& a, const frozenset& b) { return a.size() < b.size() && a <= b; }
    friend bool operator>=(const frozenset& a, const frozenset& b) { return b <= a; }
    friend bool operator>(const frozenset& a, const frozenset& b) { return b < a; }
    bool isdisjoint(const frozenset& b) const { return (set_() & b.set_()).size() == Int(0); }

    // each element, and with its table's hash
    template <class F>
    void each(F&& f) const
    {
        o_->table.each([&](const T& item, std::int64_t) { return f(item), !raised(); });
    }

    // made only while it is built: no frozenset changes after it is made
    void add_(const T& item) const
    {
        o_->table.add(item);
    }
    // the elements of a set's or frozenset's table (CPython's set_merge)
    void merge_(const SetObject<T>* s) const { o_->table.merge(s->table); }
    SetObject<T>* object() const { return o_; }

    void trace_fields(Tracer& t) const { t.edge(o_); }

private:
    // the table's other class, and back: a set no program sees
    set<T> set_() const { return set<T>::of_object(o_); }
    SetObject<T>* o_;
};

// Whether xs[i] is there, and whether a number divides another: asked before the operation where the clause of its try
// cannot tell its exception from a jump (branch: docs/design/exceptions.md)
template <class C, class I>
SNAKEHEAD_INLINE bool reaches(const C& xs, I i) { return detail::in_reach(i, xs.size().value()); }
template <class T>
SNAKEHEAD_INLINE bool divides(const T& by) { return !(by == T(0)); }

template <class T>
Int len(const frozenset<T>& s)
{
    return s.size();
}

// A frozenset's text (print, str(), repr()): its elements in its table's order, as CPython's
template <class T>
std::string to_text(const frozenset<T>& s)
{
    if (s.size() == 0)
        return "frozenset()";
    const detail::text_guard<T> guard(s.object());
    if (guard.running())
        return "frozenset(...)";
    std::string text = "frozenset({";
    bool first = true, whole = true;
    s.each([&](const T& item) {
        if (!whole) [[unlikely]]
            return;
        text += first ? "" : ", ";
        whole = detail::add_repr(text, item);
        first = false;
    });
    return text + "})";
}

template <class T>
bool frozenset_isdisjoint(const frozenset<T>& a, const frozenset<T>& b)
{
    return a.isdisjoint(b);
}

// frozenset(xs) of a list, frozenset(s) of a set or a frozenset
template <class T>
frozenset<T> frozenset_of(const list<T>& xs)
{
    frozenset<T> out;
    const list<T> items = xs.stable();
    std::size_t begun = 0;
    if constexpr (decltype(out.object()->table)::begins)
        begun = out.object()->table.begin(items.object()->items.begin(), items.object()->items.size());
    for (std::size_t i = begun; i < items.object()->items.size(); ++i) {
        out.add_(items.unchecked(static_cast<std::int64_t>(i)));
        if (raised()) [[unlikely]]
            break;
    }
    return out;
}
template <class T>
frozenset<T> frozenset_of(const set<T>& s)
{
    frozenset<T> out;
    out.merge_(s.stable().object());
    return out;
}

// set(xs) of a list, set(s) of a set (a copy) or a frozenset: a nan element is a ValueError
// fault, as in a set's add
template <class T>
set<T> set_of(const list<T>& xs)
{
    set<T> out;
    const list<T> items = xs.stable();   // (at one moment, T7)
    std::size_t begun = 0;
    if constexpr (decltype(out.object()->table)::begins)
        begun = out.object()->table.begin(items.object()->items.begin(), items.object()->items.size());
    for (std::size_t i = begun; i < items.object()->items.size(); ++i) {
        out.add(items.unchecked(static_cast<std::int64_t>(i)));
        if (raised()) [[unlikely]]
            break;
    }
    return out;
}
// set(d) of a dict, its keys given: CPython sizes the table for them first (set_update_dict)
template <class T>
set<T> set_of_keys(const list<T>& keys)
{
    set<T> out;
    out.object()->table.expect(keys.size().value());
    for (std::int64_t i = 0; i < keys.size().value() && !raised(); ++i)
        out.add(keys.unchecked(i));
    return out;
}
template <class T>
set<T> set_of(const set<T>& s)
{
    set<T> out;
    out.object()->table.merge(s.stable().object()->table);
    return out;
}
template <class T>
set<T> set_of(const frozenset<T>& s)
{
    set<T> out;
    out.object()->table.merge(s.object()->table);
    return out;
}

// A frozenset as a dict key or a set's element: equal sets hash alike whatever their order.
template <class T>
std::uint64_t hash_key(const frozenset<T>& s)
{
    std::uint64_t h = static_cast<std::uint64_t>(s.size().value()) * 0x9e3779b97f4a7c15ULL;
    s.each([&](const T& item) { h ^= hash_key(item); });
    return detail::key_mix(detail::key_bits(static_cast<std::int64_t>(h)));
}
template <class T>
bool key_equal(const frozenset<T>& a, const frozenset<T>& b)
{
    return a == b;
}

namespace detail {
template <class T>
std::int64_t hash_of(const frozenset<T>& s)
{
    std::uint64_t h = 0;
    s.each([&](const T& item) { h = snk_hash_set_add(h, element_hash(item)); });
    return snk_hash_set_end(h, static_cast<std::uint64_t>(s.size().value()));
}

// hash(x) of an element of a set (SetTable): CPython's of None, a number, a str, a bytes, and a
// tuple, a frozenset or a union of them, and an object's own __hash__; of another key (a plain
// Enum's member, a dataclass hashed by its fields) hash_key's, which agrees with equality but
// gives another order than CPython's (the checker prints no set of these).
template <class T>
std::int64_t element_hash(const T& v)
{
    if constexpr (std::is_same_v<T, bool>)
        return v ? 1 : 0;
    else if constexpr (std::is_same_v<T, std::uint64_t>)
        return hash_u64(v).value();
    else if constexpr (std::is_integral_v<T>)
        return hash_i64(static_cast<std::int64_t>(v)).value();
    else if constexpr (std::is_floating_point_v<T>)
        return hash_of(static_cast<double>(v));
    else if constexpr (std::is_same_v<T, bytes>)
        return hash_seen_word(hash_binary(v));
    else if constexpr (std::is_same_v<T, std::monostate>)
        return snk_hash_none;
    else if constexpr (requires { tuple_hash(v); })   // a dataclass with a generated __hash__
        return tuple_hash(v);
    else if constexpr (requires { v->hash_(); })
        return hash_word(v->hash_());
    else if constexpr (requires { v.hash_(); })
        return hash_word(v.hash_());
    else if constexpr (requires { std::variant_size<T>::value; })
        return std::visit([](const auto& x) -> std::int64_t { return element_hash(x); }, v);
    else if constexpr (std::is_pointer_v<T>)
        return static_cast<std::int64_t>(hash_key(v));   // (not hash_of(v): a pointer converts to bool)
    else if constexpr (requires { hash_of(v); })
        return hash_of(v);
    else
        return static_cast<std::int64_t>(hash_key(v));
}
}  // namespace detail

template <class T>
Int hash_frozenset(const frozenset<T>& s)
{
    return detail::hash_seen(detail::hash_of(s));
}
// hash(x) of a type parameter's value
template <class T>
Int hash_param(const T& x)
{
    return Int(detail::element_hash(x));
}

// a is b of two objects (either may be None): the same object. The checker passes classes one
// of which derives from the other, so C++ converts the pointers to the base before comparing; or
// two lists, dicts, sets or bytearrays of one type.
namespace detail {
template <class T>
SNAKEHEAD_INLINE T* object_pointer(T* p)
{
    return p;
}
template <class T>
SNAKEHEAD_INLINE T* object_pointer(const member<T>& r)   // a field
{
    return r.get();
}
template <class T>
    requires requires(const T& c) { c.object(); }
SNAKEHEAD_INLINE auto object_pointer(const T& c)   // a list, a dict, a set, a bytearray
{
    return c.object();
}
}  // namespace detail
template <class A, class B>
    requires(!std::is_same_v<A, Any> && !std::is_same_v<B, Any>)
SNAKEHEAD_INLINE bool same_object(const A& a, const B& b)
{
    return detail::object_pointer(a) == detail::object_pointer(b);
}

// -- iterators -----------------------------------------------------------------------------

// The iterators iter(), reversed(), map() and filter() give: script-heap objects with the
// Iterator protocol a generator has (next(out): true with a value, false at the end or with
// an exception pending). `state` is 0 before the first next(), 1 while it runs on, -1 at
// its end. Closing one (a for loop letting go of it: next() with GeneratorExit pending)
// closes what map() and filter() took, unless it was held elsewhere (borrowed).

// A source map() or filter() holds elsewhere too (a local, a field): not closed with it.
template <class T>
struct Borrowed {
    Iterator<T>* it;
    void trace_fields(Tracer& t) const { t.edge(it); }
};
template <class T>
Borrowed<T> borrow(Iterator<T>* it)
{
    return {it};
}

namespace detail {
template <class T>
Iterator<T>* source(Iterator<T>* it)
{
    return it;
}
template <class T>
Iterator<T>* source(const Borrowed<T>& b)
{
    return b.it;
}
template <class T>
void close_source(Iterator<T>* it)
{
    close_generator(it);
}
template <class T>
void close_source(const Borrowed<T>&)
{
}
template <class S>
struct SourceType;
template <class T>
struct SourceType<Iterator<T>*> {
    using type = T;
};
template <class T>
struct SourceType<Borrowed<T>> {
    using type = T;
};
// A source as map(), zip(), enumerate() and filter() hold it: a generator's own class pointer (a
// call's, a Generator[Y, S, R] variable's) as the Iterator<T>* it derives from.
template <class T>
Iterator<T>* as_source(Iterator<T>* it)
{
    return it;
}
template <class T>
Borrowed<T> as_source(const Borrowed<T>& b)
{
    return b;
}
template <class S>
using held_source_t = decltype(as_source(std::declval<S>()));
template <class S>
using source_t = typename SourceType<held_source_t<S>>::type;
template <class T>
void trace_source(Tracer& t, Iterator<T>* const& it)
{
    t.edge(it);
}
template <class T>
void trace_source(Tracer& t, const Borrowed<T>& b)
{
    t.edge(b.it);
}

// A value as Python's truth test takes it: filter() keeps the elements its function finds true.
inline bool truthy(bool v) { return v; }
inline bool truthy(Int v) { return v != Int(0); }
inline bool truthy(double v) { return v != 0.0; }
inline bool truthy(const str& s) { return s.size().value() != 0; }
template <class T>
bool truthy(const list<T>& xs)
{
    return xs.size().value() != 0;
}
template <class K, class V>
bool truthy(const dict<K, V>& d)
{
    return len(d).value() != 0;
}
template <class T>
bool truthy(const set<T>& s)
{
    return s.size().value() != 0;
}
template <class T>
bool truthy(T* p)
{
    return p != nullptr;
}
// what an __exit__ returned, where it is no bool (errors.hpp's call_exit)
template <class T>
bool exit_suppresses(BaseException* e, const T& result)
{
    return e != nullptr && truthy(result);
}
}  // namespace detail

// The truth of an Optional: it holds a value, and that value is true.
template <class T>
SNAKEHEAD_INLINE bool truthy(const std::variant<T, std::monostate>& v)
{
    if (v == none)
        return false;
    if constexpr (requires { len(*v); })
        return len(*v) != 0;
    else if constexpr (std::is_same_v<T, double>)
        return *v != 0.0;
    else
        return *v != 0;
}

// (The iterators below keep where they are in words that are read and stored whole: two threads that step one get some
// element each, which may be the same one, and nothing worse; SPEC.md 5.3 T7.)
//
// iter(xs) of a list: CPython's list iterator, which reads the element at its next index
// while the list has one (so it sees appends), and stays at its end once it got there.
template <class T>
struct ListIter final : Iterator<T> {
    bool closes() const override { return false; }
    static const GcType gc_type;
    static const Descriptor descriptor;
    list<T> xs;
    std::int64_t at = 0;
    explicit ListIter(list<T> items) : xs(items) {}
    bool next(T& out) override
    {
        if (load(this->state) < 0 || raised())
            return (store(this->state, -1), false);
        const std::int64_t i = load(at);
        if (xs.read_at(i, out)) {
            store(at, i + 1);
            store(this->state, 1);
            return true;
        }
        store(this->state, -1);
        return false;
    }
    void trace_fields(Tracer& t) const { trace(t, xs); }
};
#if defined(SNAKEHEAD_THREADS)
// (what the compiler takes for one word: Lower.Decls.by_words)
static_assert(detail::one_word<Int> && detail::one_word<str> && detail::one_word<list<Int>> && detail::one_word<dict<Int, Int>> && detail::one_word<Object*>);
#endif
template <class T>
const GcType ListIter<T>::gc_type = heap_type<ListIter<T>>();
template <class T>
const Descriptor ListIter<T>::descriptor = detail::runtime_descriptor<ListIter<T>>("list_iterator");

// reversed(xs) of a list: CPython's reverse iterator, from the last index down, stopping
// where the index is no longer in the list (one that shrank).
template <class T>
struct ReversedIter final : Iterator<T> {
    bool closes() const override { return false; }
    static const GcType gc_type;
    static const Descriptor descriptor;
    list<T> xs;
    std::int64_t at;
    explicit ReversedIter(list<T> items) : xs(items), at(items.size().value() - 1) {}
    bool next(T& out) override
    {
        if (load(this->state) < 0 || raised())
            return (store(this->state, -1), false);
        const std::int64_t i = load(at);
        if (xs.read_at(i, out)) {
            store(at, i - 1);
            store(this->state, 1);
            return true;
        }
        store(this->state, -1);
        return false;
    }
    void trace_fields(Tracer& t) const { trace(t, xs); }
};
template <class T>
const GcType ReversedIter<T>::gc_type = heap_type<ReversedIter<T>>();
template <class T>
const Descriptor ReversedIter<T>::descriptor = detail::runtime_descriptor<ReversedIter<T>>("list_reverseiterator");

template <class T>
Iterator<T>* iter_list(const list<T>& xs)
{
    return make<ListIter<T>>(xs);
}
template <class T>
Iterator<T>* reversed_list(const list<T>& xs)
{
    return make<ReversedIter<T>>(xs);
}

// iter(v) of a dict view (dict_keys, dict_values, dict_items; zip(), map(), enumerate()... over
// one take it): the dict's own iterator, live as CPython's, which faults with RuntimeError when the
// dict gains or loses a key between two steps.
template <class View, class T>
struct ViewIter final : Iterator<T> {
    bool closes() const override { return false; }
    static const GcType gc_type;
    static const Descriptor descriptor;
    View view;
    typename View::iterator it;
    explicit ViewIter(View v) : view(v), it(v.begin()) {}
    bool next(T& out) override
    {
        if (load(this->state) < 0 || raised())
            return (store(this->state, -1), false);
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY)
        {   // (another thread may step it too: each a copy of its own)
            typename View::iterator mine;
            {
                const LockedRead hold(this);
                mine = it;
            }
            const auto step = mine.step();
            const bool more = step == View::iterator::Step::found;
            if (more) {
                out = *mine;
                ++mine;
            }
            {
                const Locked hold(this);
                it = mine;
                store(this->state, more ? 1 : step == View::iterator::Step::ended ? -1 : load(this->state));
            }
            return View::iterator::told(step);
        }
#else
        if (it != view.end()) {
            out = *it;
            ++it;
            store(this->state, 1);
            return true;
        }
        store(this->state, -1);
        return false;
#endif
    }
    void trace_fields(Tracer& t) const
    {
        trace(t, view);
        trace(t, it);
    }
};
template <class View, class T>
const GcType ViewIter<View, T>::gc_type = heap_type<ViewIter<View, T>>();
template <class View, class T>
const Descriptor ViewIter<View, T>::descriptor = detail::runtime_descriptor<ViewIter<View, T>>("dict_keyiterator");

template <class K, class V>
Iterator<K>* iter_view(const dict_keys<K, V>& v)
{
    return make<ViewIter<dict_keys<K, V>, K>>(v);
}
template <class K, class V>
Iterator<V>* iter_view(const dict_values<K, V>& v)
{
    return make<ViewIter<dict_values<K, V>, V>>(v);
}
template <class K, class V>
Iterator<std::pair<K, V>>* iter_view(const dict_items<K, V>& v)
{
    return make<ViewIter<dict_items<K, V>, std::pair<K, V>>>(v);
}

// reversed(v) of a dict view: the entries from the last, as CPython's reverse iterator walks
// them, with its RuntimeError when the dict's size changed between two steps.
template <class View, class T>
struct ReversedViewIter final : Iterator<T> {
    bool closes() const override { return false; }
    static const GcType gc_type;
    static const Descriptor descriptor;
    View view;
    std::int64_t at;
    std::int64_t used;
    explicit ReversedViewIter(View v)
        : view(v)
    {
        const LockedRead hold(v.object());
        at = static_cast<std::int64_t>(v.object()->table.entries.size()) - 1;
        used = v.object()->table.used;
    }
    bool next(T& out) override
    {
        if (load(this->state) < 0 || raised())
            return (store(this->state, -1), false);
        if (!step(out)) [[unlikely]] {
            store(this->state, -1);
            raise_kind(FaultKind::RuntimeError, "dictionary changed size during iteration");
        }
        return load(this->state) > 0;
    }
    void trace_fields(Tracer& t) const { trace(t, view); }

private:
    // One step, under the dict's lock; false when its size changed.
    bool step(T& out)
    {
        const LockedRead hold(view.object());
        const auto& table = view.object()->table;
        if (table.used != used) [[unlikely]]
            return false;
        std::int64_t i = load(at);
        while (i >= 0 && (i >= static_cast<std::int64_t>(table.entries.size()) || !table.entries[static_cast<std::size_t>(i)].live))
            --i;
        if (i < 0) {
            store(at, i);
            store(this->state, -1);
            return true;
        }
        const auto& e = table.entries[static_cast<std::size_t>(i)];
        if constexpr (std::is_same_v<View, dict_keys<typename View::key_type, typename View::mapped_type>>)
            out = e.key;
        else if constexpr (std::is_same_v<View, dict_values<typename View::key_type, typename View::mapped_type>>)
            out = e.value;
        else
            out = T{e.key, e.value};
        store(at, i - 1);
        store(this->state, 1);
        return true;
    }
};
template <class View, class T>
const GcType ReversedViewIter<View, T>::gc_type = heap_type<ReversedViewIter<View, T>>();
template <class View, class T>
const Descriptor ReversedViewIter<View, T>::descriptor = detail::runtime_descriptor<ReversedViewIter<View, T>>("dict_reversekeyiterator");

template <class K, class V>
Iterator<K>* reversed_view(const dict_keys<K, V>& v)
{
    return make<ReversedViewIter<dict_keys<K, V>, K>>(v);
}
template <class K, class V>
Iterator<V>* reversed_view(const dict_values<K, V>& v)
{
    return make<ReversedViewIter<dict_values<K, V>, V>>(v);
}
template <class K, class V>
Iterator<std::pair<K, V>>* reversed_view(const dict_items<K, V>& v)
{
    return make<ReversedViewIter<dict_items<K, V>, std::pair<K, V>>>(v);
}

namespace detail {
// The function of a map() or a filter() raised: a StopIteration ends the step as the iterator's end
// does (CPython's tp_iternext gives no value, and what takes it cannot tell the two), and a later
// step goes on with the next element. Its args are kept for a next() (Iterator::stop_args). False,
// as next() gives.
SNAKEHEAD_COLD inline bool function_stopped(Object* owner, Object*& args)
{
    if (raised_is<StopIteration>())
        store(args, stored(owner, take_raised()->args()));
    return false;
}
}  // namespace detail

// map(f, *sources): f of the next element of each source, until one of them ends (the
// sources taken in order, as CPython takes them) or f raises StopIteration. Another exception of
// f is pending when next() gives false.
template <class F, class R, class... S>
struct MapIter final : Iterator<R> {
    bool closes() const override { return false; }
    static const GcType gc_type;
    static const Descriptor descriptor;
    F f;
    std::tuple<S...> sources;
    Object* stop = nullptr;   // the args of f's StopIteration in the last step
    explicit MapIter(F fn, S... srcs) : f(fn), sources(srcs...) {}
    bool next(R& out) override
    {
        const Unrooted held;   // (what the sources gave is in no root while the function runs)
        if (load(this->state) < 0)
            return false;
        if (raised()) {   // closed: what it took goes too
            store(this->state, -1);
            std::apply([](const auto&... s) { (detail::close_source(s), ...); }, sources);
            return false;
        }
        store(this->state, 1);
        store(stop, nullptr);
        return take(out, std::index_sequence_for<S...>{});
    }
    void trace_fields(Tracer& t) const
    {
        trace(t, f);
        t.edge(stop);
        std::apply([&](const auto&... s) { (detail::trace_source(t, s), ...); }, sources);
    }
    Object* stop_args() override { return load(stop); }

private:
    template <std::size_t... I>
    bool take(R& out, std::index_sequence<I...>)
    {
        std::tuple<detail::source_t<S>...> xs;
        bool more = true;
        ((more = more && detail::source(std::get<I>(sources))->next(std::get<I>(xs))), ...);
        if (!more) {
            // one source ended: the others, which nothing else holds, are dropped here, and
            // CPython would close a generator among them now (its finally runs)
            store(this->state, -1);
            std::apply([](const auto&... s) { (detail::close_source(s), ...); }, sources);
            return false;
        }
        out = f(std::get<I>(xs)...);
        return !raised() || detail::function_stopped(this, stop);
    }
};
template <class F, class R, class... S>
const GcType MapIter<F, R, S...>::gc_type = heap_type<MapIter<F, R, S...>>();
template <class F, class R, class... S>
const Descriptor MapIter<F, R, S...>::descriptor = detail::runtime_descriptor<MapIter<F, R, S...>>("map");

template <class F, class... S>
auto map_iter(F f, S... sources)
{
    using R = std::decay_t<std::invoke_result_t<F&, detail::source_t<S>...>>;
    return static_cast<Iterator<R>*>(make<MapIter<F, R, detail::held_source_t<S>...>>(f, detail::as_source(sources)...));
}

namespace detail {
// The C++ type of a Python tuple of these items: a pair is a std::pair, another a std::tuple.
template <class... T>
struct PyTuple {
    using type = std::tuple<T...>;
};
template <class A, class B>
struct PyTuple<A, B> {
    using type = std::pair<A, B>;
};
template <class... T>
using py_tuple_t = typename PyTuple<T...>::type;
}  // namespace detail

// zip(*sources): a tuple of the next element of each source, until one of them ends (the
// sources taken in order, as CPython takes them: the elements taken before the one that ended
// are dropped).
template <class... S>
struct ZipIter final : Iterator<detail::py_tuple_t<detail::source_t<S>...>> {
    bool closes() const override { return false; }
    using R = detail::py_tuple_t<detail::source_t<S>...>;
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::tuple<S...> sources;
    explicit ZipIter(S... srcs) : sources(srcs...) {}
    bool next(R& out) override
    {
        const Unrooted held;   // (what the sources gave is in no root while the next one runs)
        if (load(this->state) < 0)
            return false;
        if (raised()) {   // closed: what it took goes too
            store(this->state, -1);
            std::apply([](const auto&... s) { (detail::close_source(s), ...); }, sources);
            return false;
        }
        store(this->state, 1);
        return take(out, std::index_sequence_for<S...>{});
    }
    void trace_fields(Tracer& t) const
    {
        std::apply([&](const auto&... s) { (detail::trace_source(t, s), ...); }, sources);
    }

private:
    template <std::size_t... I>
    bool take(R& out, std::index_sequence<I...>)
    {
        std::tuple<detail::source_t<S>...> xs;
        bool more = true;
        ((more = more && detail::source(std::get<I>(sources))->next(std::get<I>(xs))), ...);
        if (!more) {
            // one source ended: the others, which nothing else holds, are dropped here, and
            // CPython would close a generator among them now (its finally runs)
            store(this->state, -1);
            std::apply([](const auto&... s) { (detail::close_source(s), ...); }, sources);
            return false;
        }
        out = R(std::get<I>(xs)...);
        return true;
    }
};
template <class... S>
const GcType ZipIter<S...>::gc_type = heap_type<ZipIter<S...>>();
template <class... S>
const Descriptor ZipIter<S...>::descriptor = detail::runtime_descriptor<ZipIter<S...>>("zip");

template <class... S>
auto zip_iter(S... sources)
{
    using R = detail::py_tuple_t<detail::source_t<S>...>;
    return static_cast<Iterator<R>*>(make<ZipIter<detail::held_source_t<S>...>>(detail::as_source(sources)...));
}

// enumerate(source, start): (count, element) pairs, the count from start up by one.
template <class S>
struct EnumerateIter final : Iterator<std::pair<Int, detail::source_t<S>>> {
    bool closes() const override { return false; }
    using T = detail::source_t<S>;
    static const GcType gc_type;
    static const Descriptor descriptor;
    S source;
    Int count;
    EnumerateIter(S src, Int start) : source(src), count(start) {}
    bool next(std::pair<Int, T>& out) override
    {
        if (load(this->state) < 0)
            return false;
        if (raised()) {
            store(this->state, -1);
            detail::close_source(source);
            return false;
        }
        store(this->state, 1);
        T x;
        if (!detail::source(source)->next(x)) {
            store(this->state, -1);
            return false;
        }
        const Int at = load(count);
        out = std::pair<Int, T>(at, x);
        store(count, stored(this, at + Int(1)));
        return true;
    }
    void trace_fields(Tracer& t) const
    {
        detail::trace_source(t, source);
        trace(t, count);
    }
};
template <class S>
const GcType EnumerateIter<S>::gc_type = heap_type<EnumerateIter<S>>();
template <class S>
const Descriptor EnumerateIter<S>::descriptor = detail::runtime_descriptor<EnumerateIter<S>>("enumerate");

template <class S>
auto enumerate_iter(S source, Int start)
{
    using T = detail::source_t<S>;
    return static_cast<Iterator<std::pair<Int, T>>*>(make<EnumerateIter<detail::held_source_t<S>>>(detail::as_source(source), start));
}

// filter(f, source): the elements f finds true; filter(None, source) (filter_true) the
// elements that are true themselves.
template <class F, class S>
struct FilterIter final : Iterator<detail::source_t<S>> {
    bool closes() const override { return false; }
    using T = detail::source_t<S>;
    static const GcType gc_type;
    static const Descriptor descriptor;
    F f;
    S source;
    Object* stop = nullptr;   // the args of f's StopIteration in the last step
    explicit FilterIter(F fn, S src) : f(fn), source(src) {}
    bool next(T& out) override
    {
        const Unrooted held;   // (what the source gave is in no root while the function runs)
        if (load(this->state) < 0)
            return false;
        if (raised()) {
            store(this->state, -1);
            detail::close_source(source);
            return false;
        }
        store(this->state, 1);
        store(stop, nullptr);
        while (detail::source(source)->next(out)) {
            bool keep;
            if constexpr (std::is_same_v<F, std::nullptr_t>)
                keep = detail::truthy(out);
            else {
                keep = detail::truthy(f(out));
                if (raised()) [[unlikely]]
                    return detail::function_stopped(this, stop);
            }
            if (keep)
                return true;
        }
        store(this->state, -1);
        return false;
    }
    void trace_fields(Tracer& t) const
    {
        if constexpr (!std::is_same_v<F, std::nullptr_t>)
            trace(t, f);
        t.edge(stop);
        detail::trace_source(t, source);
    }
    Object* stop_args() override { return load(stop); }
};
template <class F, class S>
const GcType FilterIter<F, S>::gc_type = heap_type<FilterIter<F, S>>();
template <class F, class S>
const Descriptor FilterIter<F, S>::descriptor = detail::runtime_descriptor<FilterIter<F, S>>("filter");

template <class F, class S>
Iterator<detail::source_t<S>>* filter_iter(F f, S source)
{
    return make<FilterIter<F, detail::held_source_t<S>>>(f, detail::as_source(source));
}
template <class S>
Iterator<detail::source_t<S>>* filter_true(S source)
{
    return make<FilterIter<std::nullptr_t, detail::held_source_t<S>>>(nullptr, detail::as_source(source));
}

#if SNAKEHEAD_BIGINT
namespace detail {
void range_bounds_big(Int from, Int to, std::int64_t step, std::int64_t& a, std::int64_t& b, Int* base, bool* cut);
void range_reversed_big(Int start, Int stop, Int step, std::int64_t& last, std::uint64_t& count);
Int range_last_big(Int start, Int stop, Int step);
bool range_past_big(Int start, Int stop, Int step);
}  // namespace detail

// A range() loop's bounds as its 64-bit counter runs them (big integers on: either may be past
// 64 bits; docs/design/integers.md section 8): the counter runs from a to b by step, and the
// loop's value is *base + the counter (base stays 0 unless a value is past 64 bits). An empty
// range runs not at all; a range past 64 bits counts from its start as the base, every value
// exact (more than 2**63 - 1 steps are cut there, never reached). A counter that is the variable
// itself (base null; generated code passes cut instead) runs to the 64-bit edge with *cut set:
// the loop's condition then faults where it ends there (range_cut), a value past 64 bits being
// one the counter cannot hold; a start past 64 bits faults at once.
SNAKEHEAD_INLINE void range_bounds(Int from, Int to, std::int64_t step, std::int64_t& a, std::int64_t& b, Int* base,
                                   bool* cut = nullptr)
{
    if (from.is_small() && to.is_small()) [[likely]] {
        a = from.value();
        b = to.value();
        return;
    }
    detail::range_bounds_big(from, to, step, a, b, base, cut);
}
// A range() loop whose bounds may be big integers and whose variable is an int (docs/design/
// integers.md section 8): the counter is a machine integer while the values are in the small
// range, the body gets each value as a tagged word made by a shift, and the cold more() goes on
// with big-integer arithmetic past it, through the same body, to the true stop (range(2**70,
// 2**70 + 3) runs three times through more()). Up is the step's sign (a constant). The bounds
// are read once and kept; in a generator's frame the loop is a field, its words traced.
template <bool Up>
class RangeLoop {
public:
    RangeLoop() = default;
    RangeLoop(Int from, Int to, std::int64_t step) : step_(step), stop_(to)
    {
        // a step past 2**61 could carry the counter past 64 bits from the small range's edge:
        // such a loop runs on big integers throughout (a few values at most)
        const bool fast_step = step >= -(std::int64_t{1} << 61) && step <= (std::int64_t{1} << 61);
        if (!from.is_small() || !fast_step) {
            past_ = Past::slow;
            nxt_ = from;
            return;
        }
        cur_ = from.value();
        if (to.is_small())
            lim_ = to.value();
        else if (Up ? to.sign() > 0 : to.sign() < 0) {
            // the stop past the small range: the counter runs to its edge, more() goes on
            lim_ = Up ? bigint::small_max + 1 : bigint::small_min - 1;
            past_ = Past::pending;
        }
        else
            lim_ = cur_;   // past it the other way: empty
    }
    // (more() works on a copy and gives the value beside it: neither the loop nor the variable has its address taken, so both
    // stay in registers over the calls of the body)
    SNAKEHEAD_INLINE bool next(Int& i)
    {
        if (Up ? cur_ < lim_ : cur_ > lim_) [[likely]] {
            if (past_ == Past::slow)
                snakehead::unreachable();   // (its counter is at the limit from then on: past_small() need not ask)
            i = Int::of_word(bigint::from_small(cur_));
            cur_ += step_;
            return true;
        }
        if (past_ == Past::none) [[likely]]
            return false;
        const Step s = more(*this);
        *this = s.at;
        if (s.given)
            i = s.value;
        return s.given;
    }
    SNAKEHEAD_INLINE bool past_small() const { return past_ == Past::slow; }
    // What a frame of the shadow stack keeps of the loop
    struct Words {
        Int next, stop;
    };
    SNAKEHEAD_INLINE Words words() const { return {nxt_, stop_}; }
    void trace_words(Tracer& t) const
    {
        trace(t, nxt_);
        trace(t, stop_);
    }

private:
    // none: the counter's end is the loop's. pending: the loop goes on past the small range. slow: it is there
    enum class Past : unsigned char { none, pending, slow };
    struct Step;
    SNAKEHEAD_COLD static Step more(RangeLoop r)
    {
        if (r.past_ == Past::pending) {
            // the counter left the small range: the next value is cur_ (at most 2**62 + 2**61)
            r.past_ = Past::slow;
            r.nxt_ = Int(r.cur_);
        }
        if (Up ? r.nxt_ < r.stop_ : r.stop_ < r.nxt_) {
            const Int value = r.nxt_;
            r.nxt_ = r.nxt_ + Int(r.step_);
            return {r, value, true};
        }
        r.past_ = Past::none;
        return {r, Int(), false};
    }
    std::int64_t cur_ = 0, lim_ = 0, step_ = 1;
    Past past_ = Past::none;
    Int nxt_, stop_;
};
template <bool Up>
struct RangeLoop<Up>::Step {
    RangeLoop at;
    Int value;
    bool given;
};
namespace shadow {
// A range() loop's slot: the ints that may be big, and not its counter, which moves
template <bool Up>
struct Slot<RangeLoop<Up>> {
    typename RangeLoop<Up>::Words words{};
    SNAKEHEAD_INLINE void set(const RangeLoop<Up>& r) noexcept { words = r.words(); }
    SNAKEHEAD_INLINE void clear() noexcept { words = {}; }
    SNAKEHEAD_INLINE void trace_slot(Tracer& t) const noexcept
    {
        trace(t, words.next);
        trace(t, words.stop);
    }
};
}  // namespace shadow
template <bool Up>
SNAKEHEAD_INLINE void trace(Tracer& t, const RangeLoop<Up>& r) { r.trace_words(t); }

// The end of a range() loop whose 64-bit counter range_bounds cut at the edge: the next value
// passes 64 bits (OverflowError, left pending); false (the loop ends) where it was not cut. A break leaves the
// loop without it.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_range_cut();
SNAKEHEAD_INLINE bool range_cut(bool cut)
{
    if (cut) [[unlikely]]
        raise_range_cut();
    return false;
}
#endif

// list(range(from, to, step))
list<Int> range_list(Int from, Int to, std::int64_t step);

// reversed(range(start, stop, step)) in a for loop: the loop's first value, the last one
// the range gives (start - step when it gives none, the stop of the loop back). The distance from start to stop is taken on 64 unsigned bits, where it always fits,
// so a range across most of the 64-bit span gives CPython's value too.
SNAKEHEAD_INLINE Int range_last(Int start, Int stop, Int step)
{
#if SNAKEHEAD_BIGINT
    if (!(start.is_small() && stop.is_small() && step.is_small())) [[unlikely]]
        return detail::range_last_big(start, stop, step);
#endif
    const auto a = static_cast<std::uint64_t>(start.value()), b = static_cast<std::uint64_t>(stop.value());
    const auto s = static_cast<std::uint64_t>(step.value());
    if (step.value() > 0 ? stop.value() > start.value() : start.value() > stop.value()) {
        // the steps after the first: (|stop - start| - 1) // |step|
        const std::uint64_t k = step.value() > 0 ? (b - a - 1) / s : (a - b - 1) / (std::uint64_t(0) - s);
        return static_cast<std::int64_t>(a + k * s);
    }
    return start - step;
}

#if SNAKEHEAD_BIGINT
// Whether a value of range(start, stop, step) is past 64 bits (or how many there are): the loop
// over reversed() of it is then a RangeLoop.
SNAKEHEAD_INLINE bool range_past(Int start, Int stop, Int step)
{
    return !(start.is_small() && stop.is_small()) && detail::range_past_big(start, stop, step);
}
#endif

// The number of values of range(start, stop, step), on 64 unsigned bits (at most 2**64 - 1):
// reversed(range(...)) counts its loop down by it.
SNAKEHEAD_INLINE std::uint64_t range_count(Int start, Int stop, Int step)
{
#if SNAKEHEAD_BIGINT
    if (!(start.is_small() && stop.is_small() && step.is_small())) [[unlikely]] {
        std::int64_t last = 0;
        std::uint64_t count = 0;
        detail::range_reversed_big(start, stop, step, last, count);
        return count;
    }
#endif
    const auto a = static_cast<std::uint64_t>(start.value()), b = static_cast<std::uint64_t>(stop.value());
    const auto s = static_cast<std::uint64_t>(step.value());
    if (step.value() > 0)
        return stop.value() > start.value() ? (b - a - 1) / s + 1 : 0;
    return start.value() > stop.value() ? (a - b - 1) / (std::uint64_t(0) - s) + 1 : 0;
}

// i + step, wrapped: a reversed range's counter after its last value (never read)
SNAKEHEAD_INLINE std::int64_t range_next(std::int64_t i, std::int64_t step)
{
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(i) + static_cast<std::uint64_t>(step));
}

// The next value of a range() loop's counter i < stop (> stop for a negative step) whose step
// is not 1 or -1: stop itself where i + step would reach or pass it, so that a counter near
// the 64-bit limit ends the loop instead of wrapping (CPython's range stops there).
SNAKEHEAD_INLINE std::int64_t range_step(std::int64_t i, std::int64_t step, std::int64_t stop)
{
    const auto u = static_cast<std::uint64_t>(i), t = static_cast<std::uint64_t>(stop);
    const auto s = static_cast<std::uint64_t>(step);
    if (step > 0)
        return t - u <= s ? stop : static_cast<std::int64_t>(u + s);
    return u - t <= std::uint64_t(0) - s ? stop : static_cast<std::int64_t>(u + s);
}
SNAKEHEAD_INLINE std::int64_t range_step(std::int64_t i, std::int64_t step, Int stop) { return range_step(i, step, stop.value()); }

}  // namespace snakehead
