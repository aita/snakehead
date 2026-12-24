// SPDX-License-Identifier: MIT
// Dynamic code's operations on Any (docs/design/microcontroller.md, 9.8): what `a + b`, `a < b`,
// `len(a)`, `str(a)`, `a[i]`... do when the compiler does not know the operands' types, with
// CPython's results and CPython's error texts. They know the values every engine shares: None,
// bool, int, float and str. A value they do not know (an engine's list, dict or object) makes
// them answer false; the engine (the register VM) then does what its own values do, and calls
// the *_error functions here when they do nothing either, so that the texts stay CPython's.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cmath>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>
#endif

#include "any.hpp"
#include "bytes.hpp"
#include "generators.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::dyn {

// The operations, numbered as the compiler numbers them (compiler/lib/vm/vmgen.ml, dyn_ops):
// keep the two in the same order.
enum class Op : std::uint8_t {
    Add, Sub, Mul, MatMul, TrueDiv, FloorDiv, Mod, Pow, LShift, RShift, And, Or, Xor,   // binary
    Eq, Ne, Lt, Le, Gt, Ge, Contains, NotContains, Is, IsNot,                             // comparisons
    Neg, Pos, Invert, Abs, Truth, Len, Str, Repr, Int, Float,                             // unary
    Format, GetAttr, SetAttr, CallMethod, Call, GetItem, SetItem, AsList, BoxList, Next, Iter, GetSlice, SetSlice, DelItem, DelSlice, Unpack, Builtin,   // the rest
    IAdd, ISub, IMul, IMatMul, ITrueDiv, IFloorDiv, IMod, IPow, ILShift, IRShift, IAnd, IOr, IXor,   // a op= b, in the binary ones' order
    Count
};

// "+", "<", "unary -" ...: as CPython's messages spell them
const char* op_symbol(Op op);
// type(a).__name__
const char* type_name(const Any& a);
// None, bool, int, float or str: a value these operations know
bool known(const Any& a);

inline constexpr const char* range_past_64 = "range() of an int past 64 bits is not supported in dynamic code (Snakehead)";
// How many values range(start, stop, step) has (step is not 0): up to 2**64 - 1
inline std::uint64_t range_count(std::int64_t start, std::int64_t stop, std::int64_t step)
{
    const auto from = static_cast<std::uint64_t>(start), to = static_cast<std::uint64_t>(stop), by = static_cast<std::uint64_t>(step);
    if (step > 0)
        return start < stop ? (to - from - 1) / by + 1 : 0;
    return start > stop ? (from - to - 1) / (0 - by) + 1 : 0;
}
// its i-th value
inline std::int64_t range_at(std::int64_t start, std::int64_t step, std::uint64_t i)
{
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(start) + i * static_cast<std::uint64_t>(step));
}
#if SNAKEHEAD_BIGINT
inline Int range_size(std::uint64_t n) { return Int(static_cast<std::int64_t>(n >> 1)) * Int(2) + Int(static_cast<std::int64_t>(n & 1)); }
using RangeInt = Int;   // what a range's bounds and places are computed in
#else
inline Int range_size(std::uint64_t n)
{
    if (n > static_cast<std::uint64_t>(detail::word_max)) [[unlikely]]
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C ssize_t"), Int(0);
    return Int(static_cast<std::int64_t>(n));
}
#ifdef __SIZEOF_INT128__
__extension__ typedef __int128 RangeInt;
#else
using RangeInt = std::int64_t;
#endif
#endif
// range(start, stop, step)[lo:hi:by] of n values (by is not 0): its start, stop and step in out, as
// CPython computes them (PySlice_AdjustIndices); false where one is past 64 bits
inline bool range_slice_of(std::int64_t start, std::int64_t step, std::uint64_t n, const Bound& lo, const Bound& hi, Int by, std::int64_t (&out)[3])
{
#if SNAKEHEAD_BIGINT
    const RangeInt size = range_size(n), step_by = by;
#else
    const RangeInt size = static_cast<RangeInt>(n), step_by = by.value();
#endif
    const RangeInt none(0), one(1), low = step_by < none ? none - one : none, high = step_by < none ? size - one : size;
    auto place = [&](const Bound& b, RangeInt otherwise) {
        if (!b.given)
            return otherwise;
        const RangeInt at = b.value < 0 ? RangeInt(b.value) + size : RangeInt(b.value);
        return at < low ? low : high < at ? high : at;
    };
    const RangeInt from = place(lo, step_by < none ? high : low), to = place(hi, step_by < none ? low : high);
    const RangeInt values[3] = {RangeInt(start) + from * RangeInt(step), RangeInt(start) + to * RangeInt(step), RangeInt(step) * step_by};
    for (int i = 0; i < 3; i++) {
#if SNAKEHEAD_BIGINT
        out[i] = values[i].clamped();
#else
        out[i] = static_cast<std::int64_t>(values[i]);
#endif
        if (RangeInt(out[i]) != values[i])
            return false;
    }
    return true;
}
// len() of it: CPython's OverflowError past a machine integer
SNAKEHEAD_RAISES inline std::int64_t range_len_of(std::uint64_t n)
{
    std::int64_t size = 0;
    (void)detail::value_fits(range_size(n), size);
    return size;
}

// a op b of two values they know (false otherwise: an operand is the engine's). Raises
// CPython's error where CPython raises one (1 + "a", 1 / 0).
// (inplace: a += b, which its error's text spells `+=`)
bool binary(Op op, const Any& a, const Any& b, Any& out, bool inplace = false);
// a == b, a < b...: the same (Eq and Ne of values of different types are an answer, not an error)
bool compare(Op op, const Any& a, const Any& b, bool& out);
// -a, +a, ~a, abs(a), bool(a), len(a), str(a), repr(a), int(a), float(a)
bool unary(Op op, const Any& a, Any& out);
// format(a, spec), f"{a:spec}"
bool format(const Any& a, std::string_view spec, Any& out);
// a[key] of a str
bool getitem(const Any& a, const Any& key, Any& out);
// x in a, a a str
bool contains(const Any& a, const Any& x, bool& out);
// x in the range of n values from start by step (a range object of dynamic code, both paths):
// subtracted on unsigned bits, once x is known to be on the right side of start
inline bool range_holds(Int x, std::int64_t start, std::int64_t step, std::uint64_t n)
{
    const std::int64_t v = x.clamped();
    if (n == 0 || Int(v) != x || (step > 0 ? v < start : v > start))
        return false;
    const auto from = static_cast<std::uint64_t>(start), at = static_cast<std::uint64_t>(v), by = static_cast<std::uint64_t>(step);
    const std::uint64_t d = step > 0 ? at - from : from - at, stride = step > 0 ? by : 0 - by;
    return d % stride == 0 && d / stride < n;
}
// range(start, stop, step)[key]: false where the key is outside
inline bool range_item(Int key, std::int64_t start, std::int64_t step, std::uint64_t n, Int& out)
{
#if SNAKEHEAD_BIGINT
    if (key < Int(0))
        key = key + range_size(n);
    if (key < Int(0) || key >= range_size(n))
        return false;
    out = Int(start) + key * Int(step);
#else
    const std::int64_t k = key.value();
    const std::uint64_t from_end = 0 - static_cast<std::uint64_t>(k);
    if (k < 0 ? from_end > n : static_cast<std::uint64_t>(k) >= n)
        return false;
    out = Int(range_at(start, step, k < 0 ? n - from_end : static_cast<std::uint64_t>(k)));
#endif
    return true;
}

// fmt % args: CPython's printf-style formatting of n values. arg(i) is the i-th; text(v, repr)
// the str() (or repr()) of one these operations do not know (the engine's list, object...);
// mapping(key) the value %(key)s takes, where args is a mapping (null: it is not one).
str percent(std::string_view fmt, std::size_t n, const std::function<Any(std::size_t)>& arg,
            const std::function<std::string(const Any&, bool)>& text, const std::function<Any(const str&)>* mapping = nullptr);

// A call of a built-in type's method by name, self.name(npos arguments, nkw of them by keyword):
// CPython's TypeError where it does not take so many. False for a method not in its table.
bool check_method_args(const Any& self, std::string_view name, std::size_t npos, std::size_t nkw);

// s.name(args...) of a str, its keyword arguments last in args and named in kw, their number
// checked (check_method_args): every method but join, startswith and endswith of a tuple (an
// engine's values), format, encode, translate and maketrans, for which it answers false.
struct StrResult {
    enum Shape : std::uint8_t { Value, List, Tuple } shape = Value;
    Any value;         // Value
    list<str> parts;   // the strs of a List or a Tuple
};
bool str_call(const str& s, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
              StrResult& r);

// a str's method str_call answers false for: one not built yet (a TypeError that says so) or none
SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_str_method(const Any& self, std::string_view name);

// whether CPython's type of a (a built-in one) has the attribute: hasattr()'s answer, which
// attribute_error tells from an attribute that is not built here yet
bool builtin_attribute(const Any& a, std::string_view name);
// and all of them, for dir(): CPython's of the built-in type named (each between blanks), after what
// every object has; what every object has alone for a type that is none of those
std::string builtin_names(std::string_view type);

// a slice's (or find()'s) start or stop: None, or an int, one of any size at the end it is past
Bound bound_of(const Any& a);
// an int as a machine integer: past 64 bits CPython's IndexError (item: x[i]) or OverflowError
std::int64_t index_sized(const Any& a, bool item);
// pow(b, e, m); round(x, ndigits) of a number (ndigits None: an int), false for another value;
// hex(), oct() and bin() (base 'x', 'o', 'b'); chr()
Any pow_mod_any(const Any& b, const Any& e, const Any& m);
bool round_any(const Any& x, const Any& ndigits, Any& out);
Any base_text(const Any& x, char base);
Any chr_any(const Any& x);
// sum() of floats, as CPython 3.14 adds them (Neumaier's compensated sum)
struct FloatSum {
    double high = 0, low = 0;
    inline void add(double x)
    {
        const double t = high + x;
        low += std::fabs(high) >= std::fabs(x) ? (high - t) + x : (x - t) + high;
        high = t;
    }
    inline double value() const { return low != 0 && std::isfinite(low) ? high + low : high; }
};

// s.translate(table): lookup gives what a code point maps to, false for one the table lacks
std::string translate(const str& s, const std::function<bool(const Any& code, Any& to)>& lookup);
// str.maketrans(x[, y[, z]]) (a dict as a list of its keys and values by turns): the table's keys and
// values by turns
list<Any> maketrans(const Any* args, std::size_t n);

// -- bytes and bytearray (dynamic_bytes.cpp), for both engines --
inline bool is_bytes(const Any& a) { return a.type() == &BytesObject::descriptor; }
inline bool is_bytearray(const Any& a) { return a.type() == &ByteArrayObject::descriptor; }
inline bool is_bytes_like(const Any& a) { return is_bytes(a) || is_bytearray(a); }
std::string_view byte_view(const Any& a);
// What these ask of an engine: the values of an iterable of its (false for no iterable), what an
// object's __index__ gives (another value as it is), and an object's truth
struct BytesHost {
    bool (*items)(const Any& a, list<Any>& out);
    Any (*index)(const Any& a);
    bool (*truth)(const Any& a);
};
// a op b with a bytes or a bytearray on either side (false: no operation of theirs), and a op= b of
// a bytearray changed in place
// a + b of a str, a bytes or a bytearray and something else, once no __radd__ took it
SNAKEHEAD_RAISES SNAKEHEAD_COLD void concat_error(const Any& a, const Any& b);
bool bytes_binary(Op op, const Any& a, const Any& b, Any& out);
bool bytes_inplace(Op op, const Any& a, const Any& b);
Any bytes_getitem(const Any& a, const Any& key);
bool bytes_contains(const Any& a, const Any& x);
Any bytes_slice(const Any& a, const Bound& lo, const Bound& hi, Int step);
// a[key] = x, del a[key], a[lo:hi:step] = x, del a[lo:hi:step]: CPython's TypeError for a bytes
void bytes_setitem(const Any& a, const Any& key, const Any& x, const BytesHost& host);
void bytes_delitem(const Any& a, const Any& key, const BytesHost& host);
void bytes_setslice(const Any& a, const Bound& lo, const Bound& hi, Int step, const Any& x, const BytesHost& host);
void bytes_delslice(const Any& a, const Bound& lo, const Bound& hi, Int step);
// b.name(args...), the number of arguments checked (check_method_args); false for a method not built
struct BytesResult {
    enum Shape : std::uint8_t { Value, List, Tuple } shape = Value;
    Any value;
    list<Any> parts;   // the items of a List or a Tuple
};
bool bytes_call(const Any& self, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
                const BytesHost& host, BytesResult& r);
// bytes(...) and bytearray(...); s.encode(...); str(b, encoding, errors); int(b) and float(b)
Any bytes_new(bool array, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, const BytesHost& host);
Any str_encode(const str& s, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw);
Any str_decoded(const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw);
Any bytes_number(const Any& a, bool floating);
// n.to_bytes(...) of an int or a bool; a class or static method of a built-in type: int.from_bytes,
// bytes.fromhex and bytearray.fromhex (false for another)
Any int_to_bytes(const Any& self, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, const BytesHost& host);
bool type_method(std::string_view type, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
                 const BytesHost& host, Any& out);

// -- the C++ path's engine (the register VM has its own: runtime/vm/dynamic.inc) -----------
// Lowered dynamic code calls these: op on the arguments, `name` the operation's text after its
// ':' in the compiler's spelling ("upper" of "callmethod:upper", "" for none). The values the
// operations above know, and lists of Anys and dict[str, Any] in part, are handled; another
// operand raises CPython's error, or a TypeError naming what the C++ path does not run yet.
Any eval(Op op, std::string_view name, std::initializer_list<Any> args);
// An operation's typed result (a comparison's bool, len()'s int, str()'s str)
bool as_bool(const Any& a);
Int as_int(const Any& a);
double as_float(const Any& a);
str as_str(const Any& a);
// An Any where a T is expected (Hir.DynTo): an int where a float is, None where an Optional is;
// another type a TypeError ("expected int, got str")
Int to_int(const Any& a);
double to_float(const Any& a);
bool to_bool(const Any& a);
str to_str(const Any& a);
bytes to_bytes(const Any& a);
bytearray to_bytearray(const Any& a);
list<Any> to_list(const Any& a);
tuple_of<Any> to_tuple(const Any& a);
list<Int> to_list_int(const Any& a);
list<double> to_list_float(const Any& a);
list<bool> to_list_bool(const Any& a);
list<str> to_list_str(const Any& a);
dict<str, Any> to_dict(const Any& a);
// What an Any holds, as a member of a union in typed code (an int where only a float is one: no)
template <class T>
struct AnyTo {   // an object of class T'
    using C = std::remove_pointer_t<T>;
    static inline bool fits(const Any& a) { return any_is_object<C>(a); }
    static inline T get(const Any& a)
    {
        if constexpr (BoxedValue<C>)
            return *boxed_value<C>(a.object());
        else
            return static_cast<T>(a.object());
    }
};
// ... and a member of an Enum that has a class of dynamic code beside it (any.hpp, enum_twin_)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void expected(const Any& a, const char* type);
template <class E>
inline bool is_enum(const Any& a) { return enum_position(enum_number<E>(), a) >= 0; }
template <class E>
E to_enum(const Any& a, const char* type)
{
    const int at = enum_position(enum_number<E>(), a);
    if (at < 0)
        return expected(a, type), E{};
    return static_cast<E>(at);
}
template <class T>
    requires (std::is_enum_v<T>)
struct AnyTo<T> {
    static inline bool fits(const Any& a) { return is_enum<T>(a); }
    static inline T get(const Any& a) { return to_enum<T>(a, "an Enum's member"); }
};
#define SNK_ANY_TO(T, FITS, GET)                                                                                       \
    template <>                                                                                                        \
    struct AnyTo<T> {                                                                                                  \
        static inline bool fits([[maybe_unused]] const Any& a) { return FITS; }                                               \
        static inline T get([[maybe_unused]] const Any& a) { return GET; }                                                    \
    }
SNK_ANY_TO(std::monostate, a.is_none(), {});
SNK_ANY_TO(Int, a.kind() == Kind::Int, to_int(a));
SNK_ANY_TO(bool, a.kind() == Kind::Bool, to_bool(a));
SNK_ANY_TO(double, a.kind() == Kind::Float, to_float(a));
SNK_ANY_TO(str, a.kind() == Kind::Str, to_str(a));
SNK_ANY_TO(bytes, is_bytes(a), to_bytes(a));
SNK_ANY_TO(bytearray, is_bytearray(a), to_bytearray(a));
SNK_ANY_TO(list<Any>, any_is_list(a), to_list(a));
// (a NamedTuple too: a tuple of its fields)
bool is_any_tuple(const Any& a);
SNK_ANY_TO(tuple_of<Any>, is_any_tuple(a), to_tuple(a));
#undef SNK_ANY_TO
template <>
struct AnyTo<dict<str, Any>> {
    static inline bool fits(const Any& a) { return any_is_dict(a); }
    static inline dict<str, Any> get(const Any& a) { return to_dict(a); }
};
// The TypeError "expected T, got U"
SNAKEHEAD_RAISES SNAKEHEAD_COLD void expected(const Any& a, const char* type);
// a, which must be a tuple of n items
Any tuple_sized(const Any& a, std::int64_t n, const char* type);
template <class V, std::size_t I = 0>
V to_union(const Any& a, const char* type)
{
    if constexpr (I == std::variant_size_v<V>) {
        // a bool where an int is a member, an int where a float is one
        if constexpr (requires { V(std::in_place_type<Int>, Int()); })
            if (a.kind() == Kind::Bool)
                return V(std::in_place_type<Int>, to_int(a));
        if constexpr (requires { V(std::in_place_type<double>, 0.0); })
            if (a.kind() == Kind::Int)
                return V(std::in_place_type<double>, to_float(a));
        return expected(a, type), unfilled<V>();
    } else {
        using T = std::variant_alternative_t<I, V>;
        if (AnyTo<T>::fits(a))
            return V(std::in_place_index<I>, AnyTo<T>::get(a));
        return to_union<V, I + 1>(a, type);
    }
}
template <class T>
auto to_object(const Any& a, [[maybe_unused]] bool optional) -> std::conditional_t<BoxedValue<T>, T, T*>
{
    if constexpr (!BoxedValue<T>)
        if (optional && a.is_none())
            return nullptr;
    if (!any_is_object<T>(a))
        return expected(a, type_short_name(&T::descriptor)), unfilled<std::conditional_t<BoxedValue<T>, T, T*>>();
    if constexpr (BoxedValue<T>)
        return *boxed_value<T>(a.object());
    else
        return static_cast<T*>(a.object());
}
// str(a) and repr(a)
std::string text(const Any& a, bool as_str);
// a typed list where dynamic code takes an Any (s.split()): a copy into a list[Any], as the VM's
template <class T>
Any boxed(const T& x);
template <class T>
Any box_copy(const list<T>& given)
{
    const list<T> xs = given.stable();
    list<Any> out;
    for (const T& x : xs)
        out.append(boxed(x));
    return box(out);
}
// A typed value boxed for dynamic code with what it holds: a list and a tuple are copies, their
// items boxed the same way; a null list, tuple or dict is None
template <class T>
Any boxed(const T& x);
namespace boxing {
template <class T>
struct Boxed {
    static Any of(const T& x) { return box(x); }
};
template <class T>
struct Boxed<list<T>> {
    static Any of(const list<T>& xs)
    {
        if (xs.object() == nullptr)
            return Any();
        if constexpr (std::is_same_v<T, Any>)
            return box(xs);
        else {
            const list<T> now = xs.stable();
            list<Any> out;
            for (const T& x : now)
                out.append(boxed(x));
            return box(out);
        }
    }
};
template <class T>
struct Boxed<tuple_of<T>> {
    static Any of(const tuple_of<T>& xs)
    {
        if (xs.object() == nullptr)
            return Any();
        tuple_of<Any> out;
        for (const T& x : xs)
            out.append(boxed(x));
        return box(out);
    }
};
template <class K, class V>
struct Boxed<dict<K, V>> {
    static Any of(const dict<K, V>& d) { return d.object() == nullptr ? Any() : box(d); }
};
template <class... Ts>
struct Boxed<std::tuple<Ts...>> {
    static Any of(const std::tuple<Ts...>& t)
    {
        tuple_of<Any> out;
        std::apply([&](const auto&... xs) { (out.append(boxed(xs)), ...); }, t);
        return box(out);
    }
};
template <class A, class B>
struct Boxed<std::pair<A, B>> {
    static Any of(const std::pair<A, B>& p)
    {
        tuple_of<Any> out;
        out.append(boxed(p.first));
        out.append(boxed(p.second));
        return box(out);
    }
};
template <class... Ts>
struct Boxed<std::variant<Ts...>> {
    static Any of(const std::variant<Ts...>& v)
    {
        return std::visit([](const auto& x) { return boxed(x); }, v);
    }
};
}  // namespace boxing
template <class T>
Any boxed(const T& x) { return boxing::Boxed<T>::of(x); }
// ... a typed list that a field holds
template <class T>
Any box_field_list(const list<T>& xs)
{
    FieldList* out = make<FieldList>();
    out->of = stored_new(out, xs.object());
    list<Any> items = list<Any>::of_object(out);
    const list<T> now = xs.stable();
    for (const T& x : now)
        items.append(boxed(x));
    return Any::of_object(&FieldList::descriptor, out);
}
// ... and a list of dynamic code where a list[T] is expected, for a T no function below converts
template <class T, class F>
list<T> to_list_by(const Any& a, const char* type, F convert);
// repr(a) of a dict of any key, a set, a dict view or a range into out (errors.cpp's report of an
// exception's args); false for any other value
bool repr_dynamic(std::string& out, const Any& a);
// s.format(...) of dynamic code: the fields {name.attr[key]!r:spec} replaced. The engine gives the
// values (V) and what is done with them: of.positional(i) and of.named(name) an argument,
// of.attr(v, name) and of.item(v, key) (a str or an index), and of.text(v, conversion, spec) its text.
template <class V, class Of>
struct FieldFormatter {
    Of& of;
    std::int64_t next = 0;   // the next {}'s argument; -1 once a field gave its number

    SNAKEHEAD_RAISES static void bad(const char* message) { raise_text<ValueError>(message, std::char_traits<char>::length(message)); }
    // the int of decimal digits
    static std::int64_t number(std::string_view digits)
    {
        std::int64_t n = 0;
        for (const char c : digits) {
            const int d = c - '0';
            if (n > (detail::word_max - d) / 10)   // (sys.maxsize, as CPython's)
                return bad("Too many decimal digits in format string"), 0;
            n = n * 10 + d;
        }
        return n;
    }
    V value(std::string_view field)
    {
        auto digits = [](std::string_view s) { return !s.empty() && s.find_first_not_of("0123456789") == std::string_view::npos; };
        std::size_t end = field.find_first_of(".[");
        if (end == std::string_view::npos)
            end = field.size();
        const std::string_view first = field.substr(0, end);
        auto argument = [&]() -> V {
            if (first.empty()) {
                if (next < 0)
                    return bad("cannot switch from manual field specification to automatic field numbering"), V();
                return of.positional(next++);
            }
            if (digits(first)) {
                if (next > 0)
                    return bad("cannot switch from automatic field numbering to manual field specification"), V();
                next = -1;
                const std::int64_t at = number(first);
                return raised() ? V() : of.positional(at);
            }
            return of.named(first);
        };
        V v = argument();
        while (!raised() && end < field.size()) {
            const bool attribute = field[end] == '.';
            const std::size_t start = end + 1;
            end = attribute ? field.find_first_of(".[", start) : field.find(']', start);
            if (end == std::string_view::npos) {
                if (!attribute)
                    return bad("Missing ']' in format string"), V();
                end = field.size();
            }
            const std::string_view name = field.substr(start, end - start);
            if (name.empty())
                return bad("Empty attribute in format string"), V();
            if (attribute)
                v = of.attr(v, name);
            else {
                const std::int64_t at = digits(name) ? number(name) : 0;
                if (raised())
                    return V();
                v = digits(name) ? of.item(v, at) : of.item(v, name);
                if (raised())
                    return V();
                end++;
                if (end < field.size() && field[end] != '.' && field[end] != '[')
                    return bad("Only '.' or '[' may follow ']' in format field specifier"), V();
            }
        }
        return v;
    }
    std::string run(std::string_view fmt, int depth = 2)
    {
        if (depth == 0)
            return bad("Max string recursion exceeded"), std::string();
        std::string out;
        for (std::size_t i = 0; i < fmt.size(); i++) {
            const char c = fmt[i];
            if (c != '{' && c != '}') {
                out += c;
                continue;
            }
            if (i + 1 < fmt.size() && fmt[i + 1] == c) {
                out += fmt[i++];
                continue;
            }
            if (c == '}')
                return bad("Single '}' encountered in format string"), std::string();
            if (i + 1 >= fmt.size())
                return bad("Single '{' encountered in format string"), std::string();
            // the field ends at the brace that closes it, those of a spec's own fields inside
            std::size_t end = i + 1, mark = std::string_view::npos;
            for (int open = 1; end < fmt.size(); end++) {
                if (fmt[end] == '[' && mark == std::string_view::npos) {   // a key may hold any character
                    while (end < fmt.size() && fmt[end] != ']')
                        end++;
                    continue;
                }
                open += fmt[end] == '{' ? 1 : fmt[end] == '}' ? -1 : 0;
                if (open == 0)
                    break;
                if (mark == std::string_view::npos && (fmt[end] == ':' || fmt[end] == '!'))
                    mark = end;
            }
            if (end >= fmt.size())
                return bad("expected '}' before end of string"), std::string();
            const V v = value(fmt.substr(i + 1, std::min(mark, end) - i - 1));
            if (raised())
                return std::string();
            char conversion = 0;
            std::string spec;
            if (mark < end) {
                if (fmt[mark] == '!') {
                    if (mark + 1 >= end)
                        return bad("unmatched '{' in format spec"), std::string();
                    if (std::string_view("rsa").find(fmt[mark + 1]) == std::string_view::npos)
                        return bad(("Unknown conversion specifier " + std::string(1, fmt[mark + 1])).c_str()), std::string();
                    conversion = fmt[mark + 1];
                    mark += 2;
                    if (mark < end && fmt[mark] != ':')
                        return bad("expected ':' after conversion specifier"), std::string();
                }
                if (mark < end)
                    spec = run(fmt.substr(mark + 1, end - mark - 1), depth - 1);
            }
            if (raised())
                return std::string();
            out += of.text(v, conversion, spec);
            if (raised())
                return std::string();
            i = end;
        }
        return out;
    }
};
// a, b = v: the tuple eval(Op::Unpack) gives, as the pair or the items the C++ holds
std::pair<Any, Any> as_pair(const Any& a);
Any item(const Any& a, std::int64_t i);
template <class T, class F>
list<T> to_list_by(const Any& a, const char* type, F convert)
{
    if (!any_is_list(a))
        return expected(a, type), unfilled<list<T>>();
    list<T> out;
    for (const Any& x : list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()))) {
        const T made = convert(x);
        if (raised())
            break;
        out.append(made);
    }
    return out;
}
// a tuple of dynamic code (its *args) where a tuple[T, ...] is expected
template <class T, class F>
tuple_of<T> to_tuple_by(const Any& a, const char* type, F convert)
{
    if (!is_any_tuple(a))
        return expected(a, type), unfilled<tuple_of<T>>();
    tuple_of<T> out;
    for (const Any& x : to_tuple(a)) {
        const T made = convert(x);
        if (raised())
            break;
        out.append(made);
    }
    return out;
}

// -- the classes of dynamic code on the C++ path ---------------------------------------------
//
// The compiler writes one ClassTable for each class of a dynamic module: its own fields, methods
// and class attributes (class C: x = 1, the module variable _dyncls_C$_x) by name, each reached
// through a function it writes, and, on the root of a chain of plain classes, where an object
// keeps the attributes set after __init__ (`p.y = 5`: CPython's instance dict). register_class
// files it when the program starts; getattr, setattr, a method call and the operators' dunder
// methods find it by the object's class and its bases, as the VM finds its image's classes.

// A field (get and set the object's member) or a class attribute (the object is not read). A
// null set: a field of a type dynamic code does not write yet.
struct Field {
    const char* name;
    Any (*get)(Object* self);
    void (*set)(Object* self, const Any& v);
    bool immutable = false;   // a deep copy leaves it as it is (a number, a str, an Enum's member)
    // of a typed list: the list it holds, after making it `set` (not null, of its type) or, with
    // `fill`, appending set's items to it
    Object* (*list_held)(Object* self, Object* set, bool fill) = nullptr;
    // whether an object has it, of a field that may not be set yet; null: each has
    bool (*has)(Object* self) = nullptr;
    // of a property (`set` is property_set): its setter, or null
    void (*put)(Object* self, const Any& v) = nullptr;
};
template <class T>
Object* field_list(Object* self, snakehead::list<T>& f, Object* set, bool fill)
{
    if (set != nullptr) {
        if (set->type != &ListObject<T>::gc_type)
            return nullptr;
        const auto l = snakehead::list<T>::of_object(static_cast<ListObject<T>*>(set));
        if (fill)
            f.extend(l);
        else
            f = stored(self, l);
    }
    return f.object();
}

// A method's parameter, after self: how a call passes it (0 by position or keyword, 1 only by
// position, 2 only by keyword, 3 *args, a tuple, 4 **kwargs, a dict) and whether it has a default.
struct Param {
    const char* name;
    std::uint8_t kind;
    bool has_default;
};

// A method: its parameters, and the function that converts the arguments bound to them (one an
// omitted default left as missing()) and calls it. A null call: a method whose parameters or
// result dynamic code does not pass yet.
struct Method {
    const char* name;
    const Param* params;
    std::uint16_t nparams;
    Any (*call)(Object* self, const Any* args);
};

// A dataclass's field, and the generated methods it takes part in; which of them the class has.
struct DataField {
    const char* name;
    std::uint8_t in;   // DataMethod's: repr, eq (the order methods' too), hash
};
enum DataMethod : std::uint8_t { data_repr = 1, data_eq = 2, data_hash = 4, data_order = 8,
                                 data_tuple_bit = 16, data_frozen = 32 };   // (order: over the fields of eq; the last two: a NamedTuple, a frozen dataclass)

struct ClassTable {
    const Descriptor* type;
    const Field* fields;
    std::uint16_t nfields;
    const Method* methods;
    std::uint16_t nmethods;
    const Field* attrs;
    std::uint16_t nattrs;
    Any* (*extras)(Object* self);   // the attributes set after __init__ (None, or a dict); null: none
    // its constructor, for a call of the class as a value (t(args) of a type object): __init__'s
    // parameters after self, and the function that converts the arguments bound to them and
    // makes the object; a null make: one dynamic code cannot make yet
    const Param* init_params = nullptr;
    std::uint16_t ninit = 0;
    Any (*make)(const Any* args) = nullptr;
    const char* init_name = "";   // as CPython's errors name it (A.__init__ of the class A it is of)
    // the methods @dataclass generates for it (DataMethod's), which the runtime runs over these
    // fields, its bases' among them
    std::uint8_t generated = 0;
    const DataField* data = nullptr;
    std::uint16_t ndata = 0;
    // an object like o, its fields holding the same values (copy.copy); null: of no plain class
    Any (*clone)(const Object* o) = nullptr;
};
template <class T>
Any clone_object(const Object* o)
{
    if constexpr (BoxedValue<T>)
        return box(static_cast<const ValueBox<T>*>(o)->value);
    else if constexpr (!std::is_copy_constructible_v<T> || std::is_abstract_v<T>)
        return Any();
    else if constexpr (snakehead::detail::has_init<T>) {
        T* made = make<T>().object;
        *made = *static_cast<const T*>(o);
        return box(static_cast<const Object*>(made));
    } else
        return box(static_cast<const Object*>(make<T>(*static_cast<const T*>(o))));
}

// Files a class's table (the value is for a static initialiser).
bool register_class(const ClassTable* t);
// Whether an argument was omitted: its parameter's default is taken.
bool missing(const Any& a);
// What a table's function cannot do yet: the TypeError "... does not run on the C++ path yet".
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_supported(const char* what);
// Dynamic code changing (`what`: "append()") the list read from a typed object's field: a TypeError.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void refuse_field_list(std::string_view what);
// Whether list.`name`() changes the list.
bool changes_list(std::string_view name);

// -- function values and iterators of dynamic code on the C++ path ---------------------------

// A function as a value (g = f, a lambda, a nested def): its name as CPython's errors show it,
// its parameters, and `invoke`, which converts the arguments bound to them (an omitted one
// missing()) and calls it. The compiler writes the conversion where it boxes the function
// (Lexpr.box_value): FnBox<Sig> keeps the snakehead::fn it boxed.
struct FuncInfo {
    const char* name;
    const Param* params;
    std::uint16_t nparams;
};

struct FuncObj : Object {
    const FuncInfo* info = nullptr;
    Any (*invoke)(FuncObj* self, const Any* args) = nullptr;
    const Object* (*closure)(const FuncObj* self) = nullptr;   // what it boxes: a variable's is boxed again at each read
};

template <class Sig>
struct FnBox final : FuncObj {
    static const GcType gc_type;
    static const Descriptor descriptor;
    using Thunk = Any (*)(const fn<Sig>& f, const Any* args);
    fn<Sig> f;
    Thunk thunk;
    FnBox(fn<Sig> f_, const FuncInfo* info_, Thunk thunk_) : f(stored_new(this, f_)), thunk(thunk_)
    {
        info = info_;
        closure = [](const FuncObj* self) { return static_cast<const FnBox*>(self)->f.object(); };
        invoke = [](FuncObj* self, const Any* args) -> Any {
            FnBox* b = static_cast<FnBox*>(self);
            if (b->thunk == nullptr)
                return not_supported("calling this function from dynamic code"), Any();
            return b->thunk(b->f, args);
        };
    }
    void trace_fields(Tracer& t) const { f.trace_fields(t); }
};
template <class Sig>
const GcType FnBox<Sig>::gc_type = heap_type<FnBox<Sig>>();
template <class Sig>
const Descriptor FnBox<Sig>::descriptor{"function", nullptr, &FnBox<Sig>::gc_type, "builtins", 0, Kind::Function,
                                        DescFlags::dyn_function, object_offset_of<FnBox<Sig>>};

// f as an Any: thunk converts the arguments and calls it (null: its parameters or result are of a
// type dynamic code does not pass yet)
template <class Sig>
Any function(fn<Sig> f, const FuncInfo* info, typename FnBox<Sig>::Thunk thunk)
{
    FnBox<Sig>* b = make<FnBox<Sig>>(f, info, thunk);
    return Any::of_object(&FnBox<Sig>::descriptor, b);
}

// The object of a module's function as a value, one for all who read it, as CPython's (h is h):
// Tag is a type of the function's own, the slot is filled where it is first read.
struct FuncSlot {
    std::atomic<FuncObj*> value{nullptr};
    FuncSlot* next = nullptr;   // of the filled ones, which are roots
};
template <class Tag>
inline FuncSlot function_slot;
// Keeps `made` in the slot, unless another thread was first; gives the one that is there.
FuncObj* keep_function(FuncSlot& slot, FuncObj* made);
template <class Fn>
struct fn_signature;
template <class Sig>
struct fn_signature<fn<Sig>> {
    using type = Sig;
};
// The Tag of a function (std::integral_constant, which generated modules do not see)
template <auto F>
struct FunctionTag;
template <class Tag, class Fn, class F>
Any module_function(F f, const FuncInfo* info, typename FnBox<typename fn_signature<Fn>::type>::Thunk thunk)
{
    using Box = FnBox<typename fn_signature<Fn>::type>;
    FuncObj* o = function_slot<Tag>.value.load(std::memory_order_acquire);
    if (o == nullptr)
        o = keep_function(function_slot<Tag>, make<Box>(Fn(f), info, thunk));
    return Any::of_object(&Box::descriptor, o);
}

// An iterator of dynamic code: iter(), enumerate(), zip(), reversed() of an Any, and a generator
// boxed into an Any (GenAdapter). next() gives the next value, or false at the end (or with an
// exception pending, a generator's). A for over an Any walks one (iterate), a step at a time, as
// CPython does: an endless generator can be left with break, a list appended to is read up to its
// current end.
struct DynIterator : Iterator<Any> {};

template <class T>
struct GenAdapter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Iterator<T>* it;
    explicit GenAdapter(Iterator<T>* i) : it(stored_new(this, i)) {}
    bool next(Any& out) override
    {
        T v{};
        if (!it->next(v))
            return false;
        if constexpr (std::is_same_v<T, Any>)
            out = v;
        else
            out = boxed(v);
        return true;
    }
    void trace_fields(Tracer& t) const { t.edge(it); }
};
template <class T>
const GcType GenAdapter<T>::gc_type = heap_type<GenAdapter<T>>();
template <class T>
const Descriptor GenAdapter<T>::descriptor{"generator", nullptr, &GenAdapter<T>::gc_type, "builtins", 0, Kind::Class,
                                           DescFlags::dyn_iterator, object_offset_of<GenAdapter<T>>};

// a generator (an Iterator[T]) as an Any
template <class T>
Any from_iterator(Iterator<T>* it)
{
    if (it == nullptr)
        return Any();
    GenAdapter<T>* g = make<GenAdapter<T>>(it);
    return Any::of_object(&GenAdapter<T>::descriptor, static_cast<Object*>(static_cast<DynIterator*>(g)));
}

// The iterator eval(Op::Iter) gave, for a for loop
Iterator<Any>* iterate(const Any& it);

// The type object of a built-in type by its name (int, frozenset, generator...), null for another
const Descriptor* builtin_type(std::string_view name);
// type(a): a class's own type object, a built-in type's by its name
const Descriptor* type_of_value(const Any& a);
// NotImplemented: a type object of its own, which the operators' dispatch looks for in what a
// dunder method gives. A method whose result is typed bool (__eq__, __lt__) gives false and sets
// `declined` (errors.hpp), which the dispatch clears before a call and reads after it.
extern const Descriptor not_implemented;
// What stands in a function's defaults for one its def computed (Semantic.Dynamic.defaults): the function
// reads the variable that holds it. No program can name it.
extern const Descriptor omitted;
// Setting an attribute of a named tuple: its field, a method of its class, or a new one
SNAKEHEAD_RAISES void namedtuple_set_error(std::string_view cls, std::string_view name, bool field, bool method);
using snakehead::declined;
// Whether a dunder method's result says that it does not take these operands
inline bool said_no(Asking& asking, const Any& result)
{
    return asking.no() || (result.kind() == Kind::Type && result.type_value() == &not_implemented);
}
// pow(b, e, m) of ints, as CPython's: the inverse for a negative e
Any pow_mod(const Any& b, const Any& e, const Any& m);
// A number's attribute (numerator, real), or the call of its method that takes no arguments; a
// pair for as_integer_ratio(). False where it has none of that name
bool number_attr(const Any& x, std::string_view name, Any& out);
// An exception's args, and an OSError's errno, strerror and filename: its arguments, where it has two
// to five of them, as CPython's OSError reads them; None otherwise
bool exception_attr(Object* e, std::string_view name, Any& out);
struct NumberResult {
    Any value, second;
    bool pair = false;
};
bool number_method(const Any& x, std::string_view name, NumberResult& out);
// math.floor(x), ceil and trunc of a number
bool number_whole(const Any& x, std::string_view name, Any& out);
// isinstance(a, t)
bool instance_of(const Any& a, const Descriptor* t);
bool collections_class(const Any& v, std::string_view base);
// Whether a is a member of an IntEnum of stdlib/_enum.py (text: of a StrEnum), and the int or the str it is
bool enum_prim(const Any& a, bool text, Any& out);
void enum_members_given(int twin, Object* members);   // what <enum_twin> gives (any.hpp, enum_member)
extern bool (*enum_member_value)(const Any& a, Any& out);   // the engine's read of a member's _value_
// isinstance(a, int) and isinstance(a, str) in dynamic code, where such a member is one
inline bool is_int(const Any& a)
{
    Any x;
    return any_is_int(a) || (a.kind() == Kind::Class && enum_prim(a, false, x));
}
inline bool is_str(const Any& a)
{
    Any x;
    return any_is_str(a) || (a.kind() == Kind::Class && enum_prim(a, true, x));
}
// object(): an object of its own, which a module compares with `is`
struct PlainObject final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    inline void trace_fields(Tracer&) const {}
};
// Whether CPython's built-in type (by its name: "list", "str", an iterator's) has that public
// method, or one of the dunder methods dynamic code calls by name: so that `add = xs.append` is a
// bound method and hasattr(d, "keys") is true
bool has_builtin_method(std::string_view type, std::string_view name);
bool is_namedtuple_method(std::string_view name);   // what a NamedTuple has besides its class's own
std::string unexpected_keyword_text(std::string_view shown, std::string_view given, const std::vector<std::string_view>& names);
std::string positional_only_text(std::string_view shown, const std::string& names);
std::string too_many_text(std::string_view shown, std::size_t lo, std::size_t hi, std::size_t given, std::size_t kwonly);
// The operation a dunder method of a built-in type is (xs.__len__()), its operands the object and
// the arguments; false for another name
bool dunder_operation(std::string_view name, std::size_t nargs, Op& op);

// CPython's errors, for the engine's values too
SNAKEHEAD_RAISES SNAKEHEAD_COLD void binary_error(Op op, const Any& a, const Any& b, bool inplace = false);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void compare_error(Op op, const Any& a, const Any& b);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void unary_error(Op op, const Any& a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void attribute_error(const Any& a, std::string_view name);
// CPython's AttributeError for setting a read-only property: "property 'n' of 'C' object has no setter"
SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_setter(const Any& a, std::string_view name);
// A class table's set for a property (listed with the class attributes): it is never called; a
// setattr that finds it raises no_setter
void property_set(Object* self, const Any& v);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_callable(const Any& a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_subscriptable(const Any& a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_item_assignment(const Any& a);
// a[i:j], a[i:j] = x and del a[i:j] of an a that takes none; keys: a takes other keys (a dict, an
// object with the method), where CPython hands it a slice object, which dynamic code does not have
enum class SliceUse { Get, Set, Del };
SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_slice(const Any& a, SliceUse use, bool keys);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_iterable(const Any& a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_container(const Any& a);

}  // namespace snakehead::dyn

SNAKEHEAD_EXPORT namespace snakehead {

// print(), str() and repr() of an Any in generated code (dynamic code's print(x)): found by
// argument-dependent lookup from str.hpp's str_text and repr_text
inline std::string to_text(const Any& a) { return dyn::text(a, true); }
inline std::string repr_text(const Any& a) { return dyn::text(a, false); }
// repr() of an Any the shared runtime makes itself (errors.cpp)
std::string any_repr_text(const Any& a);

}  // namespace snakehead
