// SPDX-License-Identifier: MIT
// Dynamic code's operations on Any (docs/design/microcontroller.md, 9.8): what `a + b`, `a < b`,
// `len(a)`, `str(a)`, `a[i]`... do when the compiler does not know the operands' types, with
// CPython's results and CPython's error texts. They know the values every engine shares: None,
// bool, int, float and str. A value they do not know (an engine's list, dict or object) makes
// them answer false; the engine (the register VM) then does what its own values do, and calls
// the *_error functions here when they do nothing either, so that the texts stay CPython's.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <iterator>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
#endif

#include "any.hpp"
#include "array.hpp"
#include "builtins.hpp"
#include "bytes.hpp"
#include "generators.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead {
template <class T>
class frozenset;   // (builtins.hpp)
// an array.array of dynamic code: itself, by reference
template <class T>
inline Any box(const array<T>& a) { return Any::of_object(&ArrayObject::descriptor, a.object()); }
}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::dyn {

// The operations, numbered as the compiler numbers them (compiler/ocaml/src/vm/vmgen.ml, dyn_ops):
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
std::string tp_name(const Any& a);   // (with its module where CPython has it: datetime.date)
// CPython's words for `del o[key]` of an object of this type that has no items to delete: a sequence is asked by an
// int key, as a place in it, and any other object by its key
inline const char* no_item_deletion(std::string_view type, bool int_key)
{
    if (type.starts_with("datetime."))
        int_key = false;
    for (const std::string_view other : {"NoneType", "int", "float", "bool", "function", "method", "builtin_function_or_method", "generator"})
        if (type == other)
            int_key = false;
    return int_key ? "doesn't support item deletion" : "does not support item deletion";
}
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
// Whether a list can hold a range's n values: more are the errors CPython gives before it makes the first (SPEC.md 4.3).
// False: one is pending
inline bool range_fits(std::uint64_t n)
{
    return n <= max_request / 8 || ((void)range_len_of(n), raised() || (raise_kind(FaultKind::MemoryError, ""), false), false);
}

// a op b of two values they know (false otherwise: an operand is the engine's). Raises
// CPython's error where CPython raises one (1 + "a", 1 / 0).
// (inplace: a += b, which its error's text spells `+=`)
bool binary(Op op, const Any& a, const Any& b, Any& out, bool inplace = false);
bool complex_power(Op op, const Any& a, const Any& b);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_complex_power();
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
// v.name, which v has not here: noted (snakehead test) where CPython's object, class, function or module has it
void note_absent(const Any& v, std::string_view name);
// and all of them, for dir(): CPython's of the built-in type named (each between blanks), after what
// every object has; what every object has alone for a type that is none of those
std::string builtin_names(std::string_view type);
// [its base or None, those names in one str or None for a class of the program or of its library]: of a type (stdlib/_dyn_classes.py)
Any about_type(const Any& type);
// the dict of the attributes that the program gave a function, or None for another value (the same)
Any function_attributes(const Any& f);
void about_type(const Any& type, Any& base, Any& names);
// whether CPython has the attribute __name__ of what no list above tells: an object of a class of the program (has_dict: one
// without __slots__), an exception, or, by its type's name, a function, a method, a generator, an iterator or a class
// (class_name: which)
struct Whose {
    std::string_view type, class_name;
    bool of_program = false, has_dict = false, exception = false;
    // whether what it has not is known too
    SNAKEHEAD_INLINE bool known() const { return of_program || exception || type == "type" || type == "function" || type == "method" || type == "generator"; }
};
bool special_attribute(const Whose& a, std::string_view name);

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
// What sum() is at, as CPython's goes on: ints while each and the sum fit 64 bits; after another value floats, where that gave one, whose
// rounding is made up for, an int's too; and after what is neither, a + b of each. It never goes back.
enum class SumStage { Ints, Floats, Others };

// s.translate(table): lookup gives what a code point maps to, false for one the table lacks; `once`: it runs no code
// of the program's
std::string translate(const str& s, const std::function<bool(const Any& code, Any& to)>& lookup, bool once = false);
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
    Any (*real)(const Any& a);   // float(a) of a number or an object with __float__ or __index__, None for another value
    bool (*as_bytes)(const Any& a, Any& out);   // a.__bytes__(), of an object of the program's that has it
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

// A Protocol of dynamic code, noted as its class is made: isinstance(x, d) looks for its methods and its other members (names with
// a blank between) and those of the Protocols it derives from. `has`: the engine's, whether x has the attribute (2: it is None)
void note_protocol(const Descriptor* d, std::string_view methods, std::string_view others, bool checkable, int (*has)(const Any& x, std::string_view name));
bool is_protocol(const Descriptor* d);
// A class of dynamic code that is abstract (below abc.ABC), noted as its module starts: a call of it as a value raises `text`
void note_abstract(const Descriptor* d, std::string_view text);
// A class of dynamic code that has several bases derives from copies of them (Syntax.Several_bases): `copy` answers as `of` where a class is asked
// for, and has its class attributes. No program sees it as a value
void note_copy(const Descriptor* of, const Descriptor* copy);
const Descriptor* next_copy(const Descriptor* of, const Descriptor* after = nullptr);   // the copies of a class, one after another; null: no more
const Descriptor* seen_as(const Descriptor* d, const Descriptor* of);   // the copy of `of` that d derives from, else `of`
const std::string* abstract_text(const Descriptor* d);   // null: it is not

// -- array.array (dynamic_array.cpp), for both engines --
inline bool is_array(const Any& a) { return a.type() == &ArrayObject::descriptor; }
inline bool is_buffer(const Any& a) { return is_bytes_like(a) || is_array(a); }
// What these ask of an engine: f of each value of an iterable of its until it says false (false for no iterable), what an
// object's __index__ gives (another value as it is), the float of an object with a __float__ (another value as it is), and ==
struct ArrayHost {
    bool (*each)(const Any& a, bool (*f)(void* with, const Any& x), void* with);
    Any (*index)(const Any& a);
    Any (*real)(const Any& a);
    bool (*equal)(const Any& a, const Any& b);
};
std::int64_t array_size(const Any& a);
bool array_read(const Any& a, std::int64_t i, Any& out);   // the item at i, false past the end
list<Any> array_items(const Any& a);
bytes array_bytes(const Any& a);
str array_shown(const Any& a);
// a op b with an array on either side (false: no operation of theirs), a op= b of an array, and two arrays compared
bool array_binary(Op op, const Any& a, const Any& b, Any& out);
bool array_inplace(Op op, const Any& a, const Any& b);
bool array_compare(Op op, const Any& a, const Any& b);
bool array_contains(const Any& a, const Any& x, const ArrayHost& host);
Any array_getitem(const Any& a, const Any& key, const ArrayHost& host);
void array_setitem(const Any& a, const Any& key, const Any& given, const ArrayHost& host);
void array_delitem(const Any& a, const Any& key, const ArrayHost& host);
Any array_slice(const Any& a, const Bound& lo, const Bound& hi, Int step);
void array_setslice(const Any& a, const Bound& lo, const Bound& hi, Int step, const Any& given);
void array_delslice(const Any& a, const Bound& lo, const Bound& hi, Int step);
bool array_attribute(const Any& a, std::string_view name, Any& out);   // typecode, itemsize
// a.name(args...), the number of arguments checked (check_method_args); false for a method not built
bool array_call(const Any& self, std::string_view name, const Any* args, std::size_t npos, const ArrayHost& host, Any& out);
// array(code, *initial)
Any array_new(const Any& code, const Any* initial, const ArrayHost& host);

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
void note_rounded(Int n, double x);   // n was given for a float: noted (snakehead test) where x is not it
bool to_bool(const Any& a);
str to_str(const Any& a);
bytes to_bytes(const Any& a);
bytes to_bytes_taken(const Any& a);   // (Given::Bytes)
bytearray to_bytearray(const Any& a);
ArrayObject* to_array_object(const Any& a, bool floats);   // ("array[int]" and "array[float]", by the typecode)
template <class T>
array<T> to_array(const Any& a)
{
    ArrayObject* const o = to_array_object(a, std::is_same_v<T, double>);
    return o == nullptr ? array<T>() : array<T>::of_object(o);
}
list<Any> to_list(const Any& a);
tuple_of<Any> to_tuple(const Any& a);
list<Int> to_list_int(const Any& a);
list<double> to_list_float(const Any& a);
list<double> given_floats(const Any& x);   // list(x) as one, of any iterable
list<Int> given_ints(const Any& x);
list<str> given_strs(const Any& x);
list<bool> to_list_bool(const Any& a);
list<str> to_list_str(const Any& a);
dict<str, Any> to_dict(const Any& a);
dict<str, Any> to_dict_read(const Any& a);   // (for typed code that only reads it)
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
SNK_ANY_TO(NoneType, a.is_none(), {});   // (a dict[str, None]'s values)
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
// int(x, base) of the type held as a value
Any int_of_base(const Any& x, const Any& base);
// what __fspath__ gives of an object that has one, else the value
Any fspath(const Any& a);
// "n/d" of an object, no Fraction, whose as_integer_ratio() gives (n, d); any other value itself
Any ratio_text(const Any& a);
template <class T, class... Us>
concept OneOf = (std::is_same_v<T, Us> || ...);
template <class T>
concept ReadOfAny = (std::is_pointer_v<T> && requires { std::remove_pointer_t<T>::descriptor; }) || std::is_enum_v<T> || BoxedValue<T>
    || OneOf<T, std::monostate, NoneType, Int, double, bool, str, bytes, bytearray, list<Any>, tuple_of<Any>, dict<str, Any>>;
// the int, str... that a is as an object of a class below one, or an IntEnum's or a StrEnum's member
bool plain_value(const Any& a, Any& out);
template <class V, std::size_t I = 0>
V to_union(const Any& a, const char* type)
{
    if constexpr (I == std::variant_size_v<V>) {
        // a bool where an int is a member, an int or a bool where a float is one
        if constexpr (requires { V(std::in_place_type<Int>, Int()); })
            if (a.kind() == Kind::Bool)
                return V(std::in_place_type<Int>, to_int(a));
        if constexpr (requires { V(std::in_place_type<double>, 0.0); })
            if (a.kind() == Kind::Int || a.kind() == Kind::Bool)
                return V(std::in_place_type<double>, to_float(a));
        if (Any x; plain_value(a, x))
            return to_union<V>(x, type);
        return expected(a, type), unfilled<V>();
    } else {
        using T = std::variant_alternative_t<I, V>;
        if constexpr (ReadOfAny<T>)   // (a Protocol's wrapper is made of no Any)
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
// a traceback of dynamic code (e.__traceback__) where typed code takes one; `optional`: or None
Traceback* traceback_of(const Any& a, bool optional);
Any with_traceback_of(const Any& e, const Any& tb);
// str(a) and repr(a)
std::string text(const Any& a, bool as_str);
// a typed list where dynamic code takes an Any (s.split()): a copy into a list[Any], as the VM's
template <class T>
Any boxed(const T& x);
template <class T>
Any box_copy(const list<T>& given)
{
    const list<T> xs = given.stable();
    list<Any> out = list<Any>::with_room(snakehead::room_of(xs));
    for (const T& x : xs)
        out.append(boxed(x));
    return box(out);
}
// x as an item of a list[T]; false where it is of another type
bool item_from(const Any& x, Int& out);
bool item_from(const Any& x, double& out);
bool item_from(const Any& x, bool& out);
bool item_from(const Any& x, str& out);
inline bool item_from(const Any& x, NoneType&) { return x.is_none(); }
bool item_from(const Any& x, bytes& out);
bool item_from(const Any& x, bytearray& out);
template <class E>
    requires (std::is_enum_v<E>)
bool item_from(const Any& x, E& out) { return is_enum<E>(x) && (out = to_enum<E>(x, ""), true); }
template <ReadOfAny... Ts>
bool item_from(const Any& x, std::variant<Ts...>& out)
{
    const Kind k = x.kind();   // (a bool as an int, an int as a float: to_union)
    if (!((AnyTo<Ts>::fits(x) || (k == Kind::Bool && std::is_same_v<Ts, Int>) || (k == Kind::Int && std::is_same_v<Ts, double>)) || ...))
        return false;
    out = to_union<std::variant<Ts...>>(x, "");
    return true;
}
template <BoxedValue C>
bool item_from(const Any& x, C& out) { return any_is_object<C>(x) && (out = *boxed_value<C>(x.object()), true); }
// A value of typed code that something else holds, as an Any: a list by reference, a tuple a copy, its
// items boxed the same way; a null list, tuple or dict is None
template <bool OrNone = false, class T>
Any box_list(const list<T>& xs, const char* text);
template <class T>
struct HeldText;
// A hint's type where the C++ type does not say it all: Maybe<C*> is an object or None (C | None), where a C* alone is an
// object. A dict's keys and values, a set's elements and a tuple's items of these
template <class T>
struct Maybe;
template <class H>
struct Hint {
    using type = H;                     // what C++ holds
    static constexpr std::uint64_t nones = 0;   // another number for each arrangement of what may be None in it; 0: nothing may
};
template <class H>
using Stored = typename Hint<H>::type;
constexpr std::uint64_t nones_of(std::initializer_list<std::uint64_t> parts)
{
    std::uint64_t n = 0, at = 1;
    for (const std::uint64_t p : parts)
        n = n * 1000003 + (p == 0 ? 0 : p * 31 + at), at++;
    return n;
}
template <class T>
struct Hint<Maybe<T>> {
    using type = T;
    static constexpr std::uint64_t nones = 1;
};
template <class K, class V>
struct Hint<dict<K, V>> {
    using type = dict<Stored<K>, Stored<V>>;
    static constexpr std::uint64_t nones = nones_of({Hint<K>::nones, Hint<V>::nones});
};
template <class T>
struct Hint<set<T>> {
    using type = set<Stored<T>>;
    static constexpr std::uint64_t nones = nones_of({Hint<T>::nones});
};
template <class T>
struct Hint<frozenset<T>> {
    using type = frozenset<Stored<T>>;
    static constexpr std::uint64_t nones = nones_of({Hint<T>::nones});
};
template <class... Ts>
struct Hint<std::tuple<Ts...>> {
    using type = std::tuple<Stored<Ts>...>;
    static constexpr std::uint64_t nones = nones_of({Hint<Ts>::nones...});
};
template <class A, class B>
struct Hint<std::pair<A, B>> {
    using type = std::pair<Stored<A>, Stored<B>>;
    static constexpr std::uint64_t nones = nones_of({Hint<A>::nones, Hint<B>::nones});
};
template <class H>
Any box_table(Object* of);   // a typed dict, set or frozenset, by reference (below); H: its hint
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
        if constexpr (std::is_same_v<T, Any>) {
            return box(xs);
        } else {
            static const std::string text = HeldText<list<T>>::of();
            return box_list(xs, text.c_str());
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
    static Any of(const dict<K, V>& d)
    {
        if (d.object() == nullptr)
            return Any();
        if constexpr (std::is_same_v<K, str> && std::is_same_v<V, Any>)
            return box(d);
        else
            return box_table<dict<K, V>>(d.object());
    }
};
template <class T>
struct Boxed<set<T>> {
    static Any of(const set<T>& s) { return s.object() == nullptr ? Any() : box_table<set<T>>(s.object()); }
};
template <class T>
struct Boxed<frozenset<T>> {
    static Any of(const frozenset<T>& s) { return s.object() == nullptr ? Any() : box_table<frozenset<T>>(s.object()); }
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
// ... x of the hint H
template <class H>
Any boxed_as(const Stored<H>& x)
{
    if constexpr (Hint<H>::nones == 0)
        return boxed(x);
    else if constexpr (requires { x.object(); x.size(); })
        return x.object() == nullptr ? Any() : box_table<H>(x.object());
    else
        return boxed(x);
}
// A list where a list[T] is an item: the same one where it is such a list held by an Any, else a new one
template <class T>
bool item_from(const Any& x, tuple_of<T>& out);
template <class T>
bool item_from(const Any& x, list<T>& out);
template <class T>
struct ItemMade;
template <class T>
concept ItemOfAny = ItemMade<T>::value;
template <class... Ts>
    requires (ItemOfAny<Ts> && ...)
bool item_from(const Any& x, std::tuple<Ts...>& out);
template <class A, class B>
    requires (ItemOfAny<A> && ItemOfAny<B>)
bool item_from(const Any& x, std::pair<A, B>& out);
template <bool OrNone, class T>
bool item_as(const Any& x, T& out)
{
    if constexpr (std::is_pointer_v<T>) {
        if (OrNone && x.is_none()) {
            out = nullptr;
            return true;
        }
        if constexpr (std::is_same_v<T, const Descriptor*>) {   // (a class)
            if (x.kind() != Kind::Type)
                return false;
            out = x.type_value();
            return true;
        } else {
        if (!any_is_object<std::remove_pointer_t<T>>(x))
            return false;
        out = static_cast<T>(x.object());
        return true;
        }
    } else {
        return item_from(x, out);
    }
}
template <class T>
struct ItemMade : std::bool_constant<std::is_pointer_v<T> || requires(const Any& x, T& out) { item_from(x, out); }> {};
// ... a tuple where each of its items is one
list<Any> items_given(const Any& a);   // (a list's or a tuple's)
template <class... Ts>
struct ItemMade<std::tuple<Ts...>> : std::conjunction<ItemMade<Ts>...> {};
template <class A, class B>
struct ItemMade<std::pair<A, B>> : std::conjunction<ItemMade<A>, ItemMade<B>> {};
template <class... Ts>
    requires (ItemOfAny<Ts> && ...)
bool item_from(const Any& x, std::tuple<Ts...>& out)
{
    if (!is_any_tuple(x))
        return false;
    const list<Any> xs = items_given(x);
    std::int64_t i = 0;
    return xs.size() == Int(static_cast<std::int64_t>(sizeof...(Ts))) && std::apply([&](auto&... ys) { return (item_as<false>(xs[Int(i++)], ys) && ...); }, out);
}
template <class A, class B>
    requires (ItemOfAny<A> && ItemOfAny<B>)
bool item_from(const Any& x, std::pair<A, B>& out)
{
    if (!is_any_tuple(x))
        return false;
    const list<Any> xs = items_given(x);
    return xs.size() == Int(2) && item_as<false>(xs[Int(0)], out.first) && item_as<false>(xs[Int(1)], out.second);
}
// A list of dynamic code where a list[T] is expected: one that has just such items is the typed list from then on, for both
// (docs/design/list-item-types.md). What typed code does with it (Semantic.Given) says for how long the list takes no other value
enum class Given : std::uint8_t {
    Keep,     // it holds it: always
    Read,     // it only reads it: not at all. It has a copy, where the list is none of that type yet
    Hold,     // it reads it, and dynamic code may run meanwhile: until give_back. (Of other items, which the type takes: a copy, and a change of the list is a TypeError until then)
    Back,     // it changes it and does not keep it: until give_back
    Refuse,   // (in a dict that typed code changes: as Keep)
    Bytes,    // no list: a standard function's `data: bytes`, which takes the bytes of what holds bytes, as they are now
    Loop,     // the copy of a loop that is written for a list of such items (Typed_loops): it reads and changes it, and none of the program's code runs meanwhile
    Inside,   // (the runtime's own) a list in one that is given to Hold or Back: a typed one, which is held with that (hold_within)
};
template <class T>
void lend_all(const Any& a, const T& typed, Given how);
template <bool OrNone, class T>
T given_item(const Any& x)
{
    if constexpr (std::is_same_v<T, Any>) {
        return x;
    } else {
        T v{};
        (void)item_as<OrNone>(x, v);
        lend_all(x, v, Given::Keep);
        return v;
    }
}
// Whether x is just v, its type and its value: what a list of dynamic code and the typed one made of it may both hold. (It runs no code of
// the program's. A list is the same one; or one with just such items, where typed code has not taken it yet)
Object* typed_table_in(const Any& x);
template <class T>
bool just_same(const Any& x, const T& v);
template <class T>
bool just_same_list(const Any& x, const list<T>& v);
template <class T>
bool just_same_items(const list<Any>& xs, const T* vs)
{
    for (std::int64_t i = 0; i < xs.size().value(); i++)
        if (!just_same(xs.unchecked(i), vs[i]))
            return false;
    return true;
}
template <class>
inline constexpr bool is_typed_list = false;
template <class T>
inline constexpr bool is_typed_list<list<T>> = !std::is_same_v<T, Any>;
template <class>
inline constexpr bool is_typed_tuple = false;
template <class T>
inline constexpr bool is_typed_tuple<tuple_of<T>> = !std::is_same_v<T, Any>;
template <class T>
bool just_same(const Any& x, const T& v)
{
    if constexpr (std::is_same_v<T, Any>)
        return x.type() == v.type() && x.same_bits(v);
    else if constexpr (std::is_same_v<T, Int>)
        return x.type() == &int_type && x.int_value() == v;
    else if constexpr (std::is_same_v<T, double>)
        return x.type() == &float_type && std::bit_cast<std::uint64_t>(x.float_value()) == std::bit_cast<std::uint64_t>(v);
    else if constexpr (std::is_same_v<T, bool>)
        return x.type() == &bool_type && x.bool_value() == v;
    else if constexpr (std::is_same_v<T, NoneType> || std::is_same_v<T, std::monostate>)
        return x.is_none();
    else if constexpr (std::is_same_v<T, str>)
        return x.type() == &StrObject::descriptor && x.object() == v.object();
    else if constexpr (std::is_same_v<T, const Descriptor*>)
        return x.kind() == Kind::Type && x.type_value() == v;
    else if constexpr (std::is_pointer_v<T>)
        return v == nullptr ? x.is_none() : x.object() == static_cast<const Object*>(v);
    else if constexpr (is_typed_list<T>)
        return any_is_list(x) && just_same_list(x, v);
    else if constexpr (is_typed_tuple<T>) {
        if (!is_any_tuple(x))
            return false;
        const list<Any> xs = items_given(x);
        if (xs.size() != v.size())
            return false;
        for (std::int64_t i = 0; i < xs.size().value(); i++)
            if (!just_same(xs[Int(i)], T(v)[Int(i)]))
                return false;
        return true;
    } else if constexpr (requires { v.index(); std::variant_size<T>::value; })
        return std::visit([&](const auto& w) { return just_same(x, w); }, v);
    else if constexpr (requires { std::tuple_size<T>::value; }) {   // (a tuple, a pair)
        if (!is_any_tuple(x))
            return false;
        const list<Any> xs = items_given(x);
        if (xs.size().value() != static_cast<std::int64_t>(std::tuple_size_v<T>))
            return false;
        std::int64_t i = 0;
        return std::apply([&](const auto&... ws) { return (just_same(xs[Int(i++)], ws) && ...); }, v);
    } else if constexpr (requires { v.object(); })   // (bytes, a dict, a set: the object itself)
        return x.object() == static_cast<const Object*>(v.object()) || typed_table_in(x) == static_cast<const Object*>(v.object());
    else
        return true;   // (an enum's member, a value class's object: its type was asked)
}
template <bool OrNone, class T>
struct ListOf {
    static list<T> at(Object* of) { return list<T>::of_object(static_cast<ListObject<T>*>(of)); }
    static std::size_t size(Object* of) { return static_cast<std::size_t>(at(of).size().value()); }
    static bool read(Object* of, std::size_t i, Any& out)
    {
        const std::optional<T> v = at(of).at_now(i);
        if (v)
            out = boxed(*v);
        return v.has_value();
    }
    static Any slice(Object* of, Bound lo, Bound hi, Int step)
    {
        list<Any> out;
        for (const T& x : at(of).slice(lo, hi, step))
            out.append(boxed(x));
        return box(out);
    }
    static bool item_as_one(const Any& x)
    {
        T v{};
        return item_as<OrNone>(x, v);
    }
    static bool fits(const Any& x)
    {
        if constexpr (std::is_same_v<T, Any>)   // (a list of Anys that was a typed one: loosen)
            return true;
        else
            return item_as_one(x);
    }
    static void set(Object* of, std::size_t i, const Any& x)
    {
        if (const T v = given_item<OrNone, T>(x); !raised())
            at(of).set(Int(static_cast<std::int64_t>(i)), v);
    }
    static void append(Object* of, const Any& x)
    {
        if (const T v = given_item<OrNone, T>(x); !raised())
            at(of).append(v);
    }
    static void erase(Object* of, Bound lo, Bound hi, Int step) { at(of).erase_slice(lo, hi, step); }
    static const Kinds* held();
    static void splice(Object* of, Bound lo, Bound hi, Int step, const list<Any>& xs)
    {
        list<T> now;
        for (const Any& x : xs)
            now.append(given_item<OrNone, T>(x));
        if (!raised())
            at(of).set_slice(lo, hi, step, now);
    }
    static bool take(Object* of, std::int64_t i, Any* out)
    {
        T was{};
        if (!at(of).take_at(i, was))
            return false;
        if (out != nullptr)
            *out = boxed(was);
        return true;
    }
    static bool just_one(const Any& x)
    {
        T v{};
        return item_as<OrNone>(x, v) && just_same(x, v);
    }
    template <class Items>
    static bool just_items(const Items& items, const list<Any>& was)
    {
        if (was.size().value() != static_cast<std::int64_t>(items.size()))
            return false;
        for (std::size_t i = 0; i < items.size(); i++)
            if (!just_same(was.unchecked(static_cast<std::int64_t>(i)), T(snakehead::detail::ListSlot<T>::get(items[i]))))
                return false;
        return true;
    }
    static bool just(Object* of, const list<Any>& was)
    {
        return just_items(static_cast<const ListObject<T>*>(of)->items, was);
    }
    static bool exchange(Object* of, const list<Any>& was, const list<Any>& xs)
    {
        list<T> now;
        for (const Any& x : xs)
            now.append(given_item<OrNone, T>(x));
        return raised() || at(of).replace_slice_if([&](const auto& items) { return just_items(items, was); }, nullptr, nullptr, 1, now);
    }
};
// Whether a T has lists of dynamic code's in it
template <class T>
inline constexpr bool has_lists = false;
template <class T>
inline constexpr bool has_lists<list<T>> = !std::is_same_v<T, Any>;
template <class T>
inline constexpr bool has_lists<tuple_of<T>> = has_lists<T>;
template <class... Ts>
inline constexpr bool has_lists<std::tuple<Ts...>> = (has_lists<Ts> || ...);
template <class A, class B>
inline constexpr bool has_lists<std::pair<A, B>> = has_lists<A> || has_lists<B>;
template <bool OrNone, class T>
constexpr ListKind kind_of_list()
{
    using L = ListOf<OrNone, T>;
    if constexpr (ItemOfAny<T> || std::is_same_v<T, Any>)
        return {&ListObject<T>::descriptor, &L::size, &L::read, &L::slice, &L::erase, &L::fits, &L::set, &L::append, &L::splice, &L::take, &L::just_one, &L::just, &L::exchange, &L::held, has_lists<T>};
    else
        return {&ListObject<T>::descriptor, &L::size, &L::read, &L::slice, &L::erase, nullptr, nullptr, nullptr, nullptr, &L::take, nullptr, &L::just, nullptr, &L::held, has_lists<T>};
}
template <bool OrNone, class T>
inline constexpr ListKind list_kind = kind_of_list<OrNone, T>();
// What is done most with a list that typed_list_of made, at the place, where it is one of ints, floats or strs, typed code does not hold it
// and no other thread reaches it; else false or null: the list's ListKind does it, or says what is wrong.
template <class T>
inline constexpr FieldList::Plain plain_of = std::is_same_v<T, Int> ? FieldList::Ints : std::is_same_v<T, double> ? FieldList::Floats : std::is_same_v<T, str> ? FieldList::Strs : FieldList::Other;
template <class T>
SNAKEHEAD_INLINE bool plain_is(const FieldList* f) { return !snakehead::detail::shared_now(f->of) && f->plain == plain_of<T>; }
template <class T>
SNAKEHEAD_INLINE ListObject<T>& plain_items(const FieldList* f) { return *static_cast<ListObject<T>*>(f->of); }
template <class T>
SNAKEHEAD_INLINE ListObject<T>* plain_list(const FieldList* f) { return plain_is<T>(f) ? &plain_items<T>(f) : nullptr; }
SNAKEHEAD_INLINE bool plain_length(const FieldList* f, std::int64_t& n)
{
    if (plain_is<Int>(f))
        n = static_cast<std::int64_t>(plain_items<Int>(f).items.size());
    else if (plain_is<double>(f))
        n = static_cast<std::int64_t>(plain_items<double>(f).items.size());
    else if (plain_is<str>(f))
        n = static_cast<std::int64_t>(plain_items<str>(f).items.size());
    else
        return false;
    return true;
}
// (item i of one whose length was asked, i within it)
SNAKEHEAD_INLINE Any plain_part(const FieldList* f, std::int64_t i)
{
    if (f->plain == FieldList::Ints)
        return Any::of_int(static_cast<const ListObject<Int>*>(f->of)->items.begin()[i]);
    if (f->plain == FieldList::Floats)
        return Any::of_float(static_cast<const ListObject<double>*>(f->of)->items.begin()[i]);
    return Any::of_object(&StrObject::descriptor, static_cast<const ListObject<str>*>(f->of)->items.begin()[i].object());
}
// Whether a list that typed code has is one that dynamic code made (and may be one of Anys again by now, where the call that had it is over)
inline bool made_by_dynamic(const Object* l)
{
    const GcType* const t = l->type;
    return t->id == snakehead::detail::went_type_id || t->size == ListObject<Any>::gc_type.size;
}
// ... a typed list that typed code holds too: the list itself (OrNone: its items may be None), its
// type as it is written
template <bool OrNone, class T>
Any box_list(const list<T>& xs, const char* text)
{
    if (made_by_dynamic(xs.object()))   // (itself)
        return Any::of_object(&ListObject<Any>::descriptor, static_cast<Object*>(xs.object()));
    FieldList* out = make<FieldList>();
    out->of = stored_new(out, xs.object());
    out->kind = &list_kind<OrNone, T>;
    out->text = text;
    return Any::of_object(&FieldList::descriptor, out);
}
// a type as a hint writes it, for a list in another one
template <class T>
struct HeldText {
    static std::string of()
    {
        if constexpr (std::is_same_v<T, Int>) return "int";
        else if constexpr (std::is_same_v<T, double>) return "float";
        else if constexpr (std::is_same_v<T, bool>) return "bool";
        else if constexpr (std::is_same_v<T, str>) return "str";
        else if constexpr (std::is_same_v<T, bytes>) return "bytes";
        else if constexpr (std::is_same_v<T, bytearray>) return "bytearray";
        else if constexpr (std::is_same_v<T, const Descriptor*>) return "type";
        else if constexpr (std::is_pointer_v<T>) return type_short_name(&std::remove_pointer_t<T>::descriptor);
        else if constexpr (OneOf<T, std::monostate, NoneType>) return "None";
        else return "Any";
    }
};
template <class... Ts>
struct HeldText<std::variant<Ts...>> {
    static std::string of()
    {
        std::string s;
        ((s += s.empty() ? "" : " | ", s += HeldText<Ts>::of()), ...);   // (+= alone: as below)
        return s;
    }
};
template <class T>
struct HeldText<Maybe<T>> {
    static std::string of() { return HeldText<T>::of() += " | None"; }
};
template <class T>
struct HeldText<list<T>> {
    static std::string of()
    {
        std::string s = "list[";   // (no `"list[" + ...`: MSVC finds no std::operator+ from a module)
        return (s += HeldText<T>::of()) += "]";
    }
};
template <class... Ts>
struct HeldText<std::tuple<Ts...>> {
    static std::string of()
    {
        std::string s = "tuple[";
        const std::size_t none = s.size();
        ((s += s.size() == none ? "" : ", ", s += HeldText<Ts>::of()), ...);
        return s += "]";
    }
};
template <class A, class B>
struct HeldText<std::pair<A, B>> : HeldText<std::tuple<A, B>> {};
template <class T>
struct HeldText<tuple_of<T>> {
    static std::string of()
    {
        std::string s = "tuple[";
        return (s += HeldText<T>::of()) += ", ...]";
    }
};
template <class K, class V>
struct HeldText<dict<K, V>> {
    static std::string of()
    {
        std::string s = "dict[";
        return (((s += HeldText<K>::of()) += ", ") += HeldText<V>::of()) += "]";
    }
};
template <class T>
struct HeldText<set<T>> {
    static std::string of()
    {
        std::string s = "set[";
        return (s += HeldText<T>::of()) += "]";
    }
};
template <class T>
struct HeldText<frozenset<T>> {
    static std::string of()
    {
        std::string s = "frozenset[";
        return (s += HeldText<T>::of()) += "]";
    }
};

// -- typed dicts and sets held by an Any, by reference (docs/design/typed-tables.md) --
// How one is read and changed. A place is an entry's of a dict, a slot's of a set, in the order that iteration has.
struct TableKind {
    const Descriptor* type;   // DictObject<K, V>'s, SetObject<T>'s
    std::uint64_t nones;      // Hint::nones: a dict[str, C] and a dict[str, C | None] are of one C++ type
    std::int64_t (*size)(Object* of);
    std::int64_t (*places)(Object* of);
    bool (*entry)(Object* of, std::int64_t at, Any* key, Any* value);   // what is at the place; false: nothing
    int (*find)(Object* of, const Any& key, Any* value);                // 1 it is there, 0 it is not, -1: a key of no type that tells
    int (*slot)(Object* of, std::int64_t at, std::int64_t* hash);       // of a set: 0 a slot not used, 1 one with an element, 2 a dummy
    bool (*fits)(const Any& key, const Any& value);                     // whether both are of its types (a set's value: None)
    void (*put)(Object* of, const Any& key, const Any& value);          // ... which are given then
    bool (*take)(Object* of, const Any& key, Any* value);               // a key of its type out, with its value; false: it is not there
    void (*clear)(Object* of);
    bool (*change)(Object* of, char op, const Any& other);              // of a set: s |= other (&, -, ^), or = for the elements of `other` in its own's place, slot for slot; false: `other` is no set of its type
    bool (*pop)(Object* of, Any* key);                                  // of a set: false where it is empty
    std::uint32_t* (*finger)(Object* of);                               // of a set: where its next pop() begins to look
};
enum class TableOf : std::uint8_t { Dict, Set, Frozenset };
struct TypedTable final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor, set_type, frozenset_type;   // (`descriptor` a dict's)
    Object* of = nullptr;
    const TableKind* kind = nullptr;
    const char* text = nullptr;   // "dict[str, int]"
    inline void trace_fields(Tracer& t) const { t.edge(of); }
};
Any typed_table(TableOf what, Object* of, const TableKind* kind, const char* text);
// that table where one of the type is expected, or null; a dict of dynamic code that became one too
Object* table_of_type(const Any& a, const Descriptor* type, std::uint64_t nones);

// An Any as a key that is equal to it: 1 with `out`, 0 where none of the type is, -1 where only == tells
template <class K>
int key_as(const Any& x, K& out);
template <class... Ts, std::size_t... I>
int keys_as(const list<Any>& xs, std::tuple<Ts...>& out, std::index_sequence<I...>)
{
    int all = 1;
    ((all = all == 1 ? key_as(xs[Int(static_cast<std::int64_t>(I))], std::get<I>(out)) : all), ...);
    return all;
}
template <class K>
struct KeyOf {
    static int of(const Any& x, K& out)
    {
        if constexpr (ItemOfAny<K>)
            return item_as<false>(x, out) ? 1 : -1;
        else
            return -1;
    }
};
template <>
struct KeyOf<Int> {
    static int of(const Any& x, Int& out);
};
template <>
struct KeyOf<double> {
    static int of(const Any& x, double& out);
};
template <class... Ts>
struct KeyOf<std::tuple<Ts...>> {
    static int of(const Any& x, std::tuple<Ts...>& out)
    {
        if (!is_any_tuple(x))
            return -1;
        const list<Any> xs = items_given(x);
        return xs.size() != Int(static_cast<std::int64_t>(sizeof...(Ts))) ? 0 : keys_as(xs, out, std::index_sequence_for<Ts...>{});
    }
};
template <class A, class B>
struct KeyOf<std::pair<A, B>> {
    static int of(const Any& x, std::pair<A, B>& out)
    {
        std::tuple<A, B> both{};
        const int r = KeyOf<std::tuple<A, B>>::of(x, both);
        out = {std::get<0>(both), std::get<1>(both)};
        return r;
    }
};
template <class K>
int key_as(const Any& x, K& out) { return KeyOf<K>::of(x, out); }

// An Any as a value that a typed table holds, of exactly its type; false: it is of another. (It may raise: a dict in it that
// other typed code holds as another type.) None is an object of a class only where the hint says so
template <class H>
bool held_as(const Any& x, Stored<H>& out);
template <class T>
struct HeldAs {
    static bool of(const Any& x, T& out)
    {
        if constexpr (std::is_same_v<T, Any>)
            return out = x, true;
        else if constexpr (ItemOfAny<T>)
            return item_as<false>(x, out);
        else
            return false;
    }
};
template <class T>
struct HeldAs<Maybe<T>> {
    static bool of(const Any& x, T& out)
    {
        if constexpr (std::is_pointer_v<T>)
            return item_as<true>(x, out);
        else
            return x.is_none() ? (out = T::of_object(nullptr), true) : HeldAs<T>::of(x, out);
    }
};
template <class... Ts>
struct HeldAs<std::tuple<Ts...>> {
    static bool of(const Any& x, std::tuple<Stored<Ts>...>& out)
    {
        if (!is_any_tuple(x))
            return false;
        const list<Any> xs = items_given(x);
        std::int64_t i = 0;
        return xs.size() == Int(static_cast<std::int64_t>(sizeof...(Ts))) && std::apply([&](auto&... ys) { return (held_as<Ts>(xs[Int(i++)], ys) && ...); }, out);
    }
};
template <class A, class B>
struct HeldAs<std::pair<A, B>> {
    static bool of(const Any& x, std::pair<Stored<A>, Stored<B>>& out)
    {
        std::tuple<Stored<A>, Stored<B>> both{};
        if (!HeldAs<std::tuple<A, B>>::of(x, both))
            return false;
        out = {std::get<0>(both), std::get<1>(both)};
        return true;
    }
};
template <class K, class V>
    requires (!(std::is_same_v<K, str> && std::is_same_v<V, Any>))
struct HeldAs<dict<K, V>> {
    static bool of(const Any& x, Stored<dict<K, V>>& out);
};
template <class T>
struct HeldAs<set<T>> {
    static bool of(const Any& x, set<Stored<T>>& out);
};
template <class H>
bool held_as(const Any& x, Stored<H>& out) { return HeldAs<H>::of(x, out); }
// (given to the table: a list in it is lent as one that is stored)
template <class H>
bool held_item(const Any& x, Stored<H>& out);

template <class C>
struct TableAs;
template <class HK, class HV>
struct TableAs<dict<HK, HV>> {
    using K = Stored<HK>;
    using V = Stored<HV>;
    using Object_ = DictObject<K, V>;
    static constexpr TableOf what = TableOf::Dict;
    static Object_* at(Object* of) { return static_cast<Object_*>(of); }
    static std::int64_t size(Object* of) { return dict<K, V>::of_object(at(of)).size().value(); }
    static std::int64_t places(Object* of) { return dict<K, V>::of_object(at(of)).last_place() + 1; }
    static bool entry(Object* of, std::int64_t i, Any* key, Any* value)
    {
        std::optional<std::pair<K, V>> e;
        {
            const LockedRead hold(at(of));
            const auto& entries = at(of)->table.entries;
            if (i < 0 || i >= static_cast<std::int64_t>(entries.size()) || !entries[static_cast<std::size_t>(i)].live)
                return false;
            const auto& x = entries[static_cast<std::size_t>(i)];
            e.emplace(x.key, x.value);
        }
        if (key != nullptr)
            *key = boxed_as<HK>(e->first);
        if (value != nullptr)
            *value = boxed_as<HV>(e->second);
        return true;
    }
    static int find(Object* of, const Any& key, Any* value)
    {
        K k{};
        if (const int r = key_as(key, k); r != 1)
            return r;
        const std::optional<V> v = dict<K, V>::of_object(at(of)).found(k);
        if (v && value != nullptr)
            *value = boxed_as<HV>(*v);
        return v ? 1 : 0;
    }
    static constexpr int (*slot)(Object*, std::int64_t, std::int64_t*) = nullptr;
    static bool fits(const Any& key, const Any& value)
    {
        K k{};
        V v{};
        return held_as<HK>(key, k) && held_as<HV>(value, v);
    }
    static void put(Object* of, const Any& key, const Any& value)
    {
        K k{};
        V v{};
        if (held_item<HK>(key, k) && held_item<HV>(value, v) && !raised())
            dict<K, V>::of_object(at(of)).set(k, v);
    }
    static bool take(Object* of, const Any& key, Any* value)
    {
        K k{};
        if (key_as(key, k) != 1)
            return false;
        const auto taken = dict<K, V>::of_object(at(of)).taken(k);
        if (taken)
            *value = boxed_as<HV>(*taken);
        return taken.has_value();
    }
    static void clear(Object* of) { dict<K, V>::of_object(at(of)).clear(); }
    static constexpr bool (*change)(Object*, char, const Any&) = nullptr;
    static constexpr bool (*pop)(Object*, Any*) = nullptr;
    static constexpr std::uint32_t* (*finger)(Object*) = nullptr;
};
template <class S, class H>
struct SetAs {
    using T = Stored<H>;
    using Object_ = SetObject<T>;
    static Object_* at(Object* of) { return static_cast<Object_*>(of); }
    static std::int64_t size(Object* of) { return S::of_object(at(of)).size().value(); }
    static std::int64_t places(Object* of) { return static_cast<std::int64_t>(at(of)->table.mask()) + 1; }
    static bool entry(Object* of, std::int64_t i, Any* key, Any*)
    {
        std::optional<T> x;
        {
            const LockedRead hold(at(of));
            const auto& t = at(of)->table;
            if (i < 0 || i >= static_cast<std::int64_t>(t.slots.size()) || !t.slots[static_cast<std::size_t>(i)].live())
                return false;
            x.emplace(t.entries[t.slots[static_cast<std::size_t>(i)].position()].key);
        }
        if (key != nullptr)
            *key = boxed_as<H>(*x);
        return true;
    }
    static int find(Object* of, const Any& key, Any*)
    {
        T k{};
        const int r = key_as(key, k);
        return r != 1 ? r : S::of_object(at(of)).contains(k) ? 1 : 0;
    }
    static int slot(Object* of, std::int64_t i, std::int64_t* hash)
    {
        const LockedRead hold(at(of));
        const auto& t = at(of)->table;
        if (i >= static_cast<std::int64_t>(t.slots.size()))
            return 0;
        const auto& s = t.slots[static_cast<std::size_t>(i)];
        *hash = s.hash;
        return s.live() ? 1 : s.at == t.dummy ? 2 : 0;
    }
    static bool fits(const Any& key, const Any&)
    {
        T k{};
        return held_as<H>(key, k);
    }
    static void put(Object* of, const Any& key, const Any&)
    {
        T k{};
        if (held_item<H>(key, k) && !raised())
            set<T>::of_object(at(of)).add(k);
    }
    static bool take(Object* of, const Any& key, Any*)
    {
        T k{};
        if (key_as(key, k) != 1)
            return false;
        const set<T> s = set<T>::of_object(at(of));
        if (!s.contains(k) || raised())
            return false;
        s.discard(k);
        return true;
    }
    static void clear(Object* of) { set<T>::of_object(at(of)).clear(); }
    static bool change(Object* of, char op, const Any& other);
    static bool pop(Object* of, Any* key)
    {
        const std::optional<T> x = set<T>::of_object(at(of)).pop_found();
        if (x)
            *key = boxed_as<H>(*x);
        return x.has_value();
    }
    static std::uint32_t* finger(Object* of) { return &at(of)->table.finger; }
};
template <class T>
struct TableAs<set<T>> : SetAs<set<Stored<T>>, T> {
    static constexpr TableOf what = TableOf::Set;
};
template <class T>
struct TableAs<frozenset<T>> : SetAs<frozenset<Stored<T>>, T> {
    static constexpr TableOf what = TableOf::Frozenset;
};
template <class C>
inline constexpr TableKind table_kind = {&TableAs<C>::Object_::descriptor, Hint<C>::nones, &TableAs<C>::size, &TableAs<C>::places, &TableAs<C>::entry, &TableAs<C>::find, TableAs<C>::slot,
                                         &TableAs<C>::fits, &TableAs<C>::put, &TableAs<C>::take, &TableAs<C>::clear, TableAs<C>::change,
                                         TableAs<C>::pop, TableAs<C>::finger};
template <class C>
Any box_table(Object* of)
{
    static const std::string text = HeldText<C>::of();
    return typed_table(TableAs<C>::what, of, &table_kind<C>, text.c_str());
}
// ... and that list again where a list[T] is expected, or null
template <class T>
Object* typed_list(const Any& a)
{
    const FieldList* const f = typed_now(a);
    return f != nullptr && f->kind->type == &ListObject<T>::descriptor ? f->of : nullptr;
}
// ... where the hint's items may be None, or may not: a list[C] and a list[C | None] are of one C++ type
template <class T, bool OrNone = false>
Object* typed_list_as(const Any& a)
{
    Object* const of = typed_list<T>(a);
    if constexpr (std::is_pointer_v<T>)
        return of != nullptr && typed_now(a)->kind == &list_kind<OrNone, T> ? of : nullptr;
    else
        return of;
}
// (a tuple[T, ...] is a list in C++: not one of these here)
template <class T>
bool item_from(const Any& x, tuple_of<T>& out)
{
    if (!is_any_tuple(x))
        return false;
    if constexpr (std::is_same_v<T, Any>) {
        out = to_tuple(x);
        return true;
    } else if constexpr (ItemOfAny<T>) {
        tuple_of<T> made;
        for (const Any& v : items_given(x)) {
            T item{};
            if (!item_as<false>(v, item))
                return false;
            made.append(item);
        }
        out = made;
        return true;
    } else {
        return false;
    }
}
template <class T>
bool item_from(const Any& x, list<T>& out)
{
    if constexpr (std::is_same_v<T, Any>) {
        if (x.type() != &ListObject<Any>::descriptor)
            return false;
        out = unbox_list(x);
        return true;
    } else {
        if (!any_is_list(x))
            return false;
        if (Object* const same = typed_list_as<T>(x); same != nullptr) {
            out = list<T>::of_object(static_cast<ListObject<T>*>(same));
            return true;
        }
        if constexpr (ItemOfAny<T>) {
            list<T> made;
            for (const Any& v : items_given(x)) {
                T item{};
                if (!item_as<false>(v, item))
                    return false;
                made.append(item);
            }
            out = made;
            return true;
        } else {
            return false;
        }
    }
}
// `same`: whether each item is what it was in the old list (an int given for a float is not)
void lend(const Any& a, const Object* typed, Given how, const char* type, bool same, std::size_t item);
// (of the list's object, for both engines: `plain` its header's type while it is not lent; whether it was `typed`'s; item: the
// bytes of one of typed's)
void lend_list(Object* list, const Object* typed, Given how, const char* type, bool same, std::size_t item);
bool take_back(Object* list, const Object* typed, const GcType* plain, bool* changed);
// The type that a list has while it is not lent: a program that holds a VM has lists of both, each with its own elements
const GcType* plain_of_lent(const GcType* t);
inline bool is_lent(const Object* list) { return list->type->id == snakehead::detail::lent_type; }
inline bool is_lent(const Object* list, const GcType* plain) { return is_lent(list) && plain_of_lent(list->type) == plain; }
// A typed list that was made of one of dynamic code (lend, Keep) has a header type of its own, by which dynamic code
// knows it: a change of it would not reach the other. Typed code's own operations do not look.
struct CopyType : GcType {
    std::string text;
    const GcType* plain;   // the type it would have
};
// `snakehead test` alone (watch_lists, which its runner calls): each list that typed code keeps a copy of is remembered with
// that copy, so that a read of one whose copy has changed since is a noted refusal, and `is` finds the list behind the copy
extern bool watching_lists;
void watch_lists();
void check_kept(const Object* list);                    // (before a read of a lent list)
void check_copies();                                    // (after a test)
const Object* list_behind(const Object* typed);         // the list that typed is the copy of, or typed itself
void check_same_value(const Any& a, const Any& b);      // (`is` of two that are not one object)
void check_kept_in(const Any* args, std::size_t n);     // (of every list that the operands hold)
inline bool is_copy(const Object* list) { return list->type->id == snakehead::detail::copy_type; }
SNAKEHEAD_RAISES SNAKEHEAD_COLD void refuse_copy(const Object* list);
// `is` between a list of dynamic code and a typed one that may be the copy of it: CPython has one list there
void check_same_list(const Object* list, const Object* typed);
// (false: it is one, and the TypeError is pending)
[[nodiscard]] inline bool changing_typed(const Object* list)
{
    if (!is_copy(list)) [[likely]]
        return true;
    refuse_copy(list);
    return false;
}
// (compiled dynamic code, before it changes a typed list that it did not make itself)
template <class T>
SNAKEHEAD_INLINE void own_list(const list<T>& xs)
{
    if (const Object* const o = xs.object(); o != nullptr && o->type != &ListObject<T>::gc_type) [[unlikely]]
        (void)changing_typed(o);
}
// The end of the call that `typed` (a list by reference) was made for of the list a: as `lend` said
void give_back(const Any& a, const Any& typed);
// A list that dynamic code writes in an operation (h.xs = [1], rows.append([2]), f([3]) of a value f) is nobody else's:
// where a typed list is made of it, there is no second list, and no mark. Compiled code says so (Opt.Lend, handing):
// hand(x, levels) as the operation's argument, handed_over(r) after it. It holds for the conversions at the level of calls
// the operation is at, not for those of the code it calls, which may hold the list. levels: 1, the list alone; 2, the
// lists in it too, and so on; -1, each list that the operation converts (rows += [[1], [2]]), -2, and those in it.
Any hand(Any x, Int levels);
// The lists of dynamic code whose items a hint says, where a loaded module may set the name to a list of its own (Typed_loops): whether x holds a typed one
// by reference, of ints, floats, bools or strs (1 to 4); and x, a list that nothing else has, as such a one where each of its items is just that
bool holds_list(Any x, Int items);
Any typed_list_of(Any x, Int items);
// A typed list of typed_list_of's that no typed code holds (FieldList::loose; any other stays as it is) as a list of Anys from now on, for all
// that have it: where a value of another type goes in, and where typed code takes it as a list of another type
// (false: typed code holds it)
bool loosen(const Any& a);
Any handed_over(Any r);
// (of both engines, whose levels of calls are numbers of their own)
void hand_list(const Object* list, int levels, std::int64_t at);
int is_handed(const Object* list, std::int64_t at);   // 0: it is not
int is_handed(const Any& a);
// while the items of a list are converted that was handed with so many levels
struct HandedItems {
    int before;
    explicit HandedItems(int levels);
    ~HandedItems();
};
// Typed code holds the typed list that a has, from now on (Keep) or until release(a) (Hold, Back). False: it is a list of Anys by now
bool held(const Any& a, Given how);
void held_with(const Any& a, const list<Any>& lists);   // (lists that are in a, held each once more, until nobody has a any more)
void touch(const Any& a);   // (an operation of dynamic code on a list that may be a typed one now)
void release(const Any& a, const Object* typed);
list<Any> own_items(const Any& a);   // (a as a list of Anys: itself, whatever it is now, or one that stands for a typed list)
// What an Any has for the list `of` of dynamic code once it is a typed list
FieldList* field_for(Object* of, const ListKind* kind, const char* text);
bool may_become(const Any& a);   // (false, with the TypeError: typed code reads a copy of it at the moment, whose items are of another type)
// -- what a list held (kinds.hpp) --
// The kinds that went out of the list a of dynamic code; of one that typed code made, none
const Kinds* left_of(const Any& a);
SNAKEHEAD_COLD void held_others(const char* type);   // (the TypeError: it is no list of that type, by what was in it)
bool subclass_of(const Descriptor* d, const Descriptor* t);
template <class T, bool OrNone = false>
struct KindsIn {
    static constexpr std::uint32_t none = OrNone ? Kinds::None : 0;
    static constexpr bool is_class = std::is_pointer_v<T> && !std::is_same_v<T, const Descriptor*>;
    static constexpr std::uint32_t basics = [] {
        if constexpr (std::is_same_v<T, Int>)
            return Kinds::Int | none;
        else if constexpr (std::is_same_v<T, double>)
            return Kinds::Float | none | (int_goes_as_float ? Kinds::Int : 0);
        else if constexpr (std::is_same_v<T, bool>)
            return Kinds::Bool | none;
        else if constexpr (std::is_same_v<T, str>)
            return Kinds::Str | none;
        else if constexpr (std::is_same_v<T, NoneType> || std::is_same_v<T, std::monostate>)
            return std::uint32_t{Kinds::None};
        else if constexpr (is_class || is_typed_tuple<T> || requires { std::tuple_size<T>::value; })
            return none;
        else
            return ~std::uint32_t{0};
    }();
    static bool type(const Descriptor* d)
    {
        if constexpr (is_class) {
            if constexpr (requires { std::remove_cv_t<std::remove_pointer_t<T>>::descriptor; })
                return subclass_of(d, &std::remove_cv_t<std::remove_pointer_t<T>>::descriptor);
            else
                return true;
        } else if constexpr (is_typed_tuple<T> || requires { std::tuple_size<T>::value; })
            return d->tuple_items != nullptr;
        else if constexpr (std::is_same_v<T, Int>)   // (an IntEnum's member, a StrEnum's)
            return subclass_of(d, &int_type);
        else if constexpr (std::is_same_v<T, str>)
            return subclass_of(d, &StrObject::descriptor);
        else
            return !(std::is_same_v<T, double> || std::is_same_v<T, bool> || std::is_same_v<T, NoneType> || std::is_same_v<T, std::monostate>);
    }
    static bool tuple(std::uint32_t n, const Kinds* const* places);   // (null: one of whose items nothing is known)
    static const Kinds* add(const Kinds* k);
};
template <class... Ts, bool OrNone>
struct KindsIn<std::variant<Ts...>, OrNone> {
    static constexpr std::uint32_t basics = (KindsIn<Ts, OrNone>::basics | ...);
    static bool type(const Descriptor* d) { return (KindsIn<Ts, OrNone>::type(d) || ...); }
    static bool tuple(std::uint32_t n, const Kinds* const* places) { return (KindsIn<Ts, OrNone>::tuple(n, places) || ...); }
    static const Kinds* add(const Kinds* k) { return ((k = KindsIn<Ts, OrNone>::add(k)), ...), k; }
};
// Whether all of them are values of T
template <class T, bool OrNone = false>
bool kinds_fit(const Kinds* k)
{
    using In = KindsIn<T, OrNone>;
    if (k == nullptr) [[likely]]
        return true;
    if ((k->basics & ~In::basics) != 0)
        return false;
    for (std::uint32_t i = 0; i < k->n; i++)
        if (!In::type(k->types[i]))
            return false;
    for (std::uint32_t n = 0; n <= Kinds::most_items; n++)
        if ((k->lengths >> n & 1) != 0 && !In::tuple(n, k->places_of(n)))
            return false;
    return (k->lengths & Kinds::whole_tuples) == 0 || In::tuple(0, nullptr);
}
template <class T, bool OrNone>
bool KindsIn<T, OrNone>::tuple([[maybe_unused]] std::uint32_t n, [[maybe_unused]] const Kinds* const* places)
{
    if constexpr (is_typed_tuple<T>) {
        using U = std::remove_cvref_t<decltype(std::declval<const T&>()[Int(0)])>;
        for (std::uint32_t i = 0; places != nullptr && i < n; i++)
            if (!kinds_fit<U, std::is_pointer_v<U>>(places[i]))
                return false;
        return true;
    } else if constexpr (requires { std::tuple_size<T>::value; }) {
        return places == nullptr || (n == std::tuple_size_v<T> && [&]<std::size_t... I>(std::index_sequence<I...>) {
            return (kinds_fit<std::tuple_element_t<I, T>, std::is_pointer_v<std::tuple_element_t<I, T>>>(places[I]) && ...);
        }(std::make_index_sequence<std::tuple_size_v<T>>{}));
    } else {
        return !is_class && !std::is_same_v<T, Int> && !std::is_same_v<T, str> && type(&tuple_type);
    }
}
// ... with every kind that a T may be: what typed code may have put into a list[T] that it changes
template <class T, bool OrNone>
const Kinds* KindsIn<T, OrNone>::add(const Kinds* k)
{
    if constexpr (is_class) {
        if constexpr (requires { std::remove_cv_t<std::remove_pointer_t<T>>::descriptor; })
            return kinds_with(k, none, &std::remove_cv_t<std::remove_pointer_t<T>>::descriptor);
        else
            return k;
    } else if constexpr (is_typed_tuple<T>) {
        return kinds_with_whole_tuples(k);
    } else if constexpr (requires { std::tuple_size<T>::value; }) {
        constexpr std::size_t n = std::tuple_size_v<T>;
        if constexpr (n <= Kinds::most_items) {
            return [&]<std::size_t... I>(std::index_sequence<I...>) {
                const Kinds* const places[n + 1] = {KindsIn<std::tuple_element_t<I, T>>::add(kinds_at(k, n, I))..., nullptr};
                return kinds_with_tuple(k, n, places);
            }(std::make_index_sequence<n>{});
        } else {
            return kinds_with_whole_tuples(k);
        }
    } else if constexpr (std::is_same_v<T, double>) {
        return kinds_with(k, Kinds::Float | none);
    } else if constexpr (basics != ~std::uint32_t{0}) {
        return kinds_with(k, basics);
    } else if constexpr (is_typed_list<T>) {
        return kinds_with(k, Kinds::List);
    } else if constexpr (requires(const T& d) { typename T::key_type; typename T::mapped_type; }) {
        return kinds_with(k, Kinds::Dict);
    } else {
        return k;
    }
}
template <bool OrNone, class T>
const Kinds* ListOf<OrNone, T>::held() { return KindsIn<T, OrNone>::add(nullptr); }
// Typed code that changes the list a as a list[T] has it: it may put any T in
template <class T, bool OrNone>
void changed_as(const Any& a)
{
    if (FieldList* const f = typed_now(a); f != nullptr && f->dynamic) {
        const Kinds* was = f->left.load(std::memory_order_relaxed);
        while (!f->left.compare_exchange_weak(was, KindsIn<T, OrNone>::add(was), std::memory_order_relaxed, std::memory_order_relaxed)) {}
    }
}
// The items of the list a of dynamic code, which are `was`, are in a list of the VM's from now on, which `typed` is an Any of (border.inc)
bool become(const Any& a, const list<Any>& was, const Any& typed, Given how);
// again_: another thread changed a list while it was converted. turned_: a list is a typed one by now, in place of the one that was made of it. In
// either case the conversion is made again, and finds that
extern constinit thread_local bool again_, turned_;
// The list a of dynamic code, each of whose items is just that of `made`, is a typed list from now on, for all that have it: the same object, which
// takes the items of `made`
template <class T>
void become_typed(const Any& a, const list<T>& made, const ListKind* kind, const char* text)
{
    if (!may_become(a))
        return;
    const list<Any> l = own_items(a), was = l.copy();
    if (kind->just(made.object(), was) && l.go(was, field_for(l.object(), kind, text), made))
        turned_ = true;
    else
        again_ = true;
}
// ... the TypeError where an item is of another type, which is given no other value in a list that both have; false: none is
SNAKEHEAD_COLD bool other_items(const list<Any>& items, const ListKind* kind, const char* type);
SNAKEHEAD_COLD void other_found(const std::string& found, const std::string& type);
// What the arguments of a call hold until it ends: of a function that dynamic code calls by a value (Dyn_conv.held_args)
class Lends {
public:
    Lends() = default;
    Lends(const Lends&) = delete;
    Lends& operator=(const Lends&) = delete;
    ~Lends();
    void add(const Any& a, const Object* typed);

private:
    struct One {
        Any a;
        const Object* typed;
    };
    One first_[2];   // (the arguments of the call, which its caller's frame has)
    std::vector<One> more_;
    std::size_t n_ = 0;
};
// (Nones: whether a list of objects in it is one of the hint's `C | None`)
template <class T, bool Nones = false>
struct Lending {
    static void of(const Any&, const T&, Given) {}
};
template <class T, bool Nones>
void lend_as(const Any& a, const T& typed, Given how)
{
    if (!raised() && !again_)   // (the conversion's TypeError, or another list's)
        Lending<T, Nones>::of(a, typed, how);
}
template <class T>
void lend_all(const Any& a, const T& typed, Given how)
{
    lend_as<T, false>(a, typed, how);
}
list<Any> items_given(const Any& a);   // (a list's or a tuple's)
template <class T>
bool same_item(const Any& a, [[maybe_unused]] const T& typed)
{
    if constexpr (std::is_same_v<T, double>)
        return a.type() == &float_type;
    else if constexpr (std::is_same_v<T, Int>)
        return a.type() == &int_type;
    else if constexpr (requires(const T& v) { v.index(); std::variant_size<T>::value; })
        return std::visit([&](const auto& x) { return same_item(a, x); }, typed);
    else
        return true;
}
template <class T>
bool just_same_list(const Any& x, const list<T>& v)
{
    if (v.object() == nullptr)
        return false;
    if (Object* const same = typed_list<T>(x); same != nullptr)
        return same == v.object();
    if (typed_now(x) != nullptr)
        return false;
    return ListOf<false, T>::just(v.object(), items_given(x).stable());
}
// Typed code has the lists that are in x, a value that is a T there, as `how` says (Hold, Back); each goes to `out`
template <class T>
void hold_within(const Any& x, Given how, const list<Any>& out);
template <class T>
void hold_items(const Any& a, Given how)
{
    if constexpr (has_lists<T>) {
        const list<Any> lists;
        for (const Any& x : items_given(a).stable())
            hold_within<T>(x, how, lists);
        if (lists.size().value() != 0)
            held_with(a, lists);
    }
}
template <class T>
struct Within {
    static void hold(const Any&, Given, const list<Any>&) {}
};
template <class T>
    requires has_lists<list<T>>
struct Within<list<T>> {
    static void hold(const Any& x, Given how, const list<Any>& out)
    {
        const FieldList* const f = typed_now(x);
        if (f == nullptr || !f->dynamic || typed_list<T>(x) == nullptr)
            return;
        if (how == Given::Back)
            changed_as<T, std::is_pointer_v<T>>(x);
        if (held(x, how)) {
            hold_items<T>(x, how);
            out.append(x);
        }
    }
};
template <class T>
struct Within<tuple_of<T>> {
    static void hold(const Any& x, Given how, const list<Any>& out)
    {
        if (is_any_tuple(x))
            for (const Any& v : items_given(x))
                hold_within<T>(v, how, out);
    }
};
template <class... Ts>
struct Within<std::tuple<Ts...>> {
    static void hold(const Any& x, Given how, const list<Any>& out)
    {
        if (!is_any_tuple(x))
            return;
        const list<Any> items = items_given(x);
        std::int64_t i = 0;
        ((hold_within<Ts>(items[Int(i++)], how, out)), ...);
    }
};
template <class A, class B>
struct Within<std::pair<A, B>> : Within<std::tuple<A, B>> {};
template <class T>
void hold_within(const Any& x, Given how, const list<Any>& out)
{
    if constexpr (has_lists<T>)
        Within<T>::hold(x, how, out);
}
template <class T, bool Nones>
    requires (!std::is_same_v<T, Any>)
struct Lending<list<T>, Nones> {
    static constexpr const ListKind* kind = &list_kind<Nones && std::is_pointer_v<T>, T>;
    static const char* text()
    {
        static const std::string t = HeldText<list<T>>::of(), or_none = t.substr(0, t.size() - 1) + " | None]";
        return (Nones && std::is_pointer_v<T> ? or_none : t).c_str();
    }
    static void of(const Any& a, const list<T>& typed, Given how)
    {
        if (typed.object() == nullptr || !any_is_list(a))   // (None)
            return;
        if (typed_list<T>(a) == typed.object()) {   // the list itself
            if (how == Given::Back)
                changed_as<T, Nones && std::is_pointer_v<T>>(a);
            if (!held(a, how))
                again_ = true;
            else if (how != Given::Read && how != Given::Hold && how != Given::Inside)
                (void)changing_typed(typed.object());
            if (!again_ && (how == Given::Hold || how == Given::Back))
                if (const FieldList* const f = typed_now(a); f != nullptr && f->dynamic)
                    hold_items<T>(a, how);
            return;
        }
        const int hand = how == Given::Keep && snakehead::handed_now != 0 ? is_handed(a) : 0;
        const list<Any> items = items_given(a).stable();   // (as it is at one moment: other threads may change it)
        const std::int64_t n = std::min(items.size().value(), typed.size().value());
        if (hand != 0) {   // (nobody else has it: no second list)
            const HandedItems inside{hand - 1};
            for (std::int64_t i = 0; i < n; i++)
                lend_as<T, Nones>(items[Int(i)], T(typed[Int(i)]), how);
            return;
        }
        if (typed_list<T>(a) != nullptr) {   // (it became that one since it was converted)
            turned_ = true;
            return;
        }
        if (typed_now(a) != nullptr || (how == Given::Hold && !kind->just(typed.object(), items))) {
            // (one that is a list of another type; or whose items typed code reads as other values, as a copy)
            lend(a, typed.object(), how, text(), true, sizeof(typename snakehead::detail::ListSlot<T>::type));
            for (std::int64_t i = 0; i < n; i++)
                lend_as<T, Nones>(items[Int(i)], T(typed[Int(i)]), how);
            return;
        }
        if (how == Given::Read)
            return;
        if (!kind->just(typed.object(), items)) {
            // (an item of another type; or another thread changed the list since it was converted)
            again_ = !other_items(items, kind, text());
            return;
        }
        // (the lists in it first, which typed code has with it)
        for (std::int64_t i = 0; i < n; i++)
            lend_as<T, Nones>(items[Int(i)], T(typed[Int(i)]), how == Given::Hold || how == Given::Back ? Given::Inside : how);
        if (!raised() && !again_ && !turned_)
            become_typed(a, typed, kind, text());
    }
};
template <class T, bool Nones>
    requires (!std::is_same_v<T, Any>)
struct Lending<tuple_of<T>, Nones> {
    static void of(const Any& a, const tuple_of<T>& typed, Given how)
    {
        if (typed.object() == nullptr || !is_any_tuple(a))
            return;
        const list<Any> items = items_given(a);
        for (std::int64_t i = 0; i < items.size().value(); i++)
            lend_as<T, Nones>(items[Int(i)], T(typed[Int(i)]), how);
    }
};
template <class... Ts, bool Nones>
struct Lending<std::tuple<Ts...>, Nones> {
    static void of(const Any& a, const std::tuple<Ts...>& typed, Given how)
    {
        const list<Any> items = items_given(a);
        std::int64_t i = 0;
        std::apply([&](const auto&... xs) { (lend_as<std::remove_cvref_t<decltype(xs)>, Nones>(items[Int(i++)], xs, how), ...); }, typed);
    }
};
template <class A, class B, bool Nones>
struct Lending<std::pair<A, B>, Nones> {
    static void of(const Any& a, const std::pair<A, B>& typed, Given how)
    {
        const list<Any> items = items_given(a);
        lend_as<A, Nones>(items[Int(0)], typed.first, how);
        lend_as<B, Nones>(items[Int(1)], typed.second, how);
    }
};
template <class... Ts, bool Nones>
struct Lending<std::variant<Ts...>, Nones> {
    static void of(const Any& a, const std::variant<Ts...>& typed, Given how)
    {
        std::visit([&](const auto& x) { lend_as<std::remove_cvref_t<decltype(x)>, Nones>(a, x, how); }, typed);
    }
};
// a converted by f, and lent
template <class T>
void loosen_for(const Any& a, std::type_identity<list<T>>)
{
    if (typed_now(a) != nullptr && typed_list<T>(a) == nullptr) [[unlikely]]
        (void)loosen(a);
}
inline void loosen_for(const Any&, ...) {}
template <class T>
const Object* lent_object(const T& typed)
{
    if constexpr (is_typed_list<T>)
        return typed.object();
    else if constexpr (requires { typed.index(); std::variant_size<T>::value; })
        return std::visit([](const auto& x) { return lent_object(x); }, typed);
    else
        return nullptr;
}
template <Given How, bool Nones = false, class F>
auto given(const Any& a, F&& f, Lends* lends = nullptr)
{
    for (;;) {
        if constexpr (How != Given::Read && How != Given::Hold)
            loosen_for(a, std::type_identity<std::remove_cvref_t<decltype(f(a))>>{});
        const auto typed = f(a);
        lend_as<std::remove_cvref_t<decltype(typed)>, Nones>(a, typed, How);
        if (again_ || turned_) [[unlikely]] {
            again_ = turned_ = false;
            if (!raised())
                continue;
        }
        if (lends != nullptr && !raised())
            if (const Object* const o = lent_object(typed); o != nullptr)
                lends->add(a, o);
        return typed;
    }
}
// ... and a list of dynamic code where a list[T] is expected, for a T no function below converts
template <class T, bool OrNone, class F>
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
template <class T, bool OrNone = false, class F>
list<T> to_list_by(const Any& a, const char* type, F convert)
{
    if (!any_is_list(a))
        return expected(a, type), unfilled<list<T>>();
    if (Object* const same = typed_list_as<T, OrNone>(a); same != nullptr)
        return list<T>::of_object(static_cast<ListObject<T>*>(same));
    if (!kinds_fit<T, OrNone>(left_of(a))) [[unlikely]]
        return held_others(type), unfilled<list<T>>();
    list<T> out;
    for (const Any& x : items_given(a)) {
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

// A dict or a set of dynamic code where a typed one is expected. Typed code that only reads it (`read`) has a copy. Else the
// one becomes the other: its entries are the typed one's from then on, and whoever holds the old one reads that.
// Its entries now, the keys and the values in turn (a set's: the elements); false: a is no such container
bool dict_given(const Any& a, list<Any>& out);
// (a set's slots go over as they are, so that the order of its elements stays)
struct SlotGiven {
    std::int64_t hash;
    int state;   // TableKind::slot's
};
bool set_given(const Any& a, bool frozen, list<Any>& out, std::vector<SlotGiven>& slots);
// ... and what is done where it is not only read: false where it changed meanwhile (another thread), or with an exception pending
bool become(const Any& a, const Any& typed, const list<Any>& was, bool same);
template <class T>
void lend_all(const Any& a, const T& typed, Given how);
template <class T>
bool same_item(const Any& a, const T&);
template <class K, class V, class H = dict<K, V>, class FK, class FV>
dict<K, V> to_dict_by(const Any& a, const char* type, Given how, FK key, FV value)
{
    for (;;) {
        if (Object* const same = table_of_type(a, &DictObject<K, V>::descriptor, Hint<H>::nones); same != nullptr)
            return dict<K, V>::of_object(static_cast<DictObject<K, V>*>(same));
        list<Any> items;
        if (!dict_given(a, items))
            return expected(a, type), unfilled<dict<K, V>>();
        dict<K, V> out;
        bool same = true;
        for (std::int64_t i = 0; i < items.size().value(); i += 2) {
            const Any x = items[Int(i)], y = items[Int(i + 1)];
            const K k = key(x);
            if (raised())
                return unfilled<dict<K, V>>();
            const V v = value(y);
            if (raised())
                return unfilled<dict<K, V>>();
            same = same && same_item(x, k) && same_item(y, v);
            out.set(k, v);
            if (how != Given::Read)
                lend_all(y, v, how == Given::Refuse ? how : Given::Keep);
            if (raised())
                return unfilled<dict<K, V>>();
        }
        if (how == Given::Read || become(a, boxed_as<H>(out), items, same))
            return out;
        if (raised())
            return unfilled<dict<K, V>>();
    }
}
template <class S, class T, class H = S, class F>
S to_set_by(const Any& a, const char* type, Given how, F convert)
{
    constexpr bool frozen = std::is_same_v<S, frozenset<T>>;
    for (;;) {
        if (Object* const same = table_of_type(a, &SetObject<T>::descriptor, Hint<H>::nones); same != nullptr && (a.type() == &TypedTable::frozenset_type) == frozen)
            return S::of_object(static_cast<SetObject<T>*>(same));
        list<Any> items;
        std::vector<SlotGiven> slots;
        if (!set_given(a, frozen, items, slots))
            return expected(a, type), unfilled<S>();
        list<T> made;
        bool same = true;
        for (const Any& x : items) {
            made.append(convert(x));
            if (raised())
                return unfilled<S>();
            same = same && same_item(x, made[Int(-1)]);
        }
        const set<T> out;
        auto* const o = out.object();
        auto& t = o->table;
        t.slots.assign_zero(slots.size());
        for (std::size_t i = 0; i < slots.size(); i++) {
            if (slots[i].state == 1) {
                t.entries.push_back({stored(o, T(made[Int(t.used)])), true});
                t.slots.in_place(i) = {static_cast<std::int64_t>(t.entries.size()), slots[i].hash};
                t.used++;
            } else if (slots[i].state == 2) {
                t.slots.in_place(i) = {t.dummy, slots[i].hash};
            }
            t.fill += slots[i].state != 0 ? 1 : 0;
        }
        if constexpr (frozen)
            return frozenset<T>(o);
        else if (how == Given::Read || become(a, boxed_as<H>(out), items, same))
            return out;
        if (raised())
            return unfilled<S>();
    }
}

template <class H>
bool held_item(const Any& x, Stored<H>& out)
{
    if (!held_as<H>(x, out))
        return false;
    lend_all(x, out, Given::Keep);
    return true;
}
template <class H>
Stored<H> held_value(const Any& x)
{
    Stored<H> out{};
    (void)held_as<H>(x, out);
    return out;
}
template <class HK, class HV>
    requires (!(std::is_same_v<HK, str> && std::is_same_v<HV, Any>))
bool HeldAs<dict<HK, HV>>::of(const Any& x, Stored<dict<HK, HV>>& out)
{
    using K = Stored<HK>;
    using V = Stored<HV>;
    using H = dict<HK, HV>;
    if (Object* const same = table_of_type(x, &DictObject<K, V>::descriptor, Hint<H>::nones); same != nullptr)
        return out = dict<K, V>::of_object(static_cast<DictObject<K, V>*>(same)), true;
    list<Any> items;
    if (!dict_given(x, items))
        return false;
    for (std::int64_t i = 0; i < items.size().value(); i += 2) {
        K k{};
        V v{};
        if (!held_as<HK>(items[Int(i)], k) || !held_as<HV>(items[Int(i + 1)], v))
            return false;
    }
    static const std::string text = HeldText<H>::of();
    out = to_dict_by<K, V, H>(x, text.c_str(), Given::Keep, held_value<HK>, held_value<HV>);
    return true;
}
template <class H>
bool HeldAs<set<H>>::of(const Any& x, set<Stored<H>>& out)
{
    using T = Stored<H>;
    if (Object* const same = x.type() == &TypedTable::frozenset_type ? nullptr : table_of_type(x, &SetObject<T>::descriptor, Hint<set<H>>::nones); same != nullptr)
        return out = set<T>::of_object(static_cast<SetObject<T>*>(same)), true;
    list<Any> items;
    std::vector<SlotGiven> slots;
    if (!set_given(x, false, items, slots))
        return false;
    for (const Any& i : items)
        if (T k{}; !held_as<H>(i, k))
            return false;
    static const std::string text = HeldText<set<H>>::of();
    out = to_set_by<set<T>, T, set<H>>(x, text.c_str(), Given::Keep, held_value<H>);
    return true;
}
template <class S, class H>
bool SetAs<S, H>::change(Object* of, char op, const Any& other)
{
    list<Any> items;
    std::vector<SlotGiven> slots;
    const bool frozen = !set_given(other, false, items, slots);
    if (frozen && !set_given(other, true, items, slots))
        return false;
    for (const Any& i : items)
        if (T k{}; !held_as<H>(i, k))
            return false;
    set<T> from;
    if (Object* const same = table_of_type(other, &SetObject<T>::descriptor, Hint<set<H>>::nones); same != nullptr)
        from = set<T>::of_object(at(same));
    else if (frozen)
        from = set<T>::of_object(to_set_by<frozenset<T>, T, frozenset<H>>(other, "", Given::Read, held_value<H>).object());
    else
        from = to_set_by<set<T>, T, set<H>>(other, "", Given::Read, held_value<H>);
    const set<T> s = set<T>::of_object(at(of));
    switch (op) {
    case '|': s |= from; break;
    case '&': s &= from; break;
    case '-': s -= from; break;
    case '=': s.become(from); break;
    default: s ^= from; break;
    }
    return true;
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
    Any* (*slot)(Object* self) = nullptr;   // a field that is an Any: where it is (get and set are then null)
    const Any* global = nullptr;   // a class attribute that is an Any: where it is
};
constexpr Field any_field(const char* name, Any* (*slot)(Object* self)) { return {name, nullptr, nullptr, false, nullptr, nullptr, nullptr, slot}; }
template <class T>
Object* field_list(Object* self, snakehead::list<T>& f, Object* set, bool fill)
{
    if (set != nullptr) {
        if (set->type != &ListObject<T>::gc_type && !dyn::is_copy(set))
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

// Whether every parameter is one an argument is passed to by position.
constexpr bool plain_params(const Param* params, std::uint16_t n)
{
    for (std::uint16_t i = 0; i < n; i++)
        if (params[i].kind > 1)
            return false;
    return true;
}

// A method: its parameters, and the function that converts the arguments bound to them (one an
// omitted default left as missing()) and calls it. A null call: a method whose parameters or
// result dynamic code does not pass yet.
struct Method {
    const char* name;
    const Param* params;
    std::uint16_t nparams;
    Any (*call)(Object* self, const Any* args);
    bool class_level = false;   // a static or class method: on an object, whose class it is for
};

// A dataclass's field, and the generated methods it takes part in; which of them the class has.
struct DataField {
    const char* name;
    std::uint8_t in;   // DataMethod's: repr, eq (the order methods' too), hash; 8: a parameter of __init__, 16: by keyword alone, 32: with a default
};
enum DataMethod : std::uint8_t { data_repr = 1, data_eq = 2, data_hash = 4, data_order = 8,
                                 data_tuple_bit = 16, data_frozen = 32, no_dict = 64, data_class = 128 };   // (order: over the fields of eq; the last four: a NamedTuple, a frozen dataclass, any class whose objects have slots alone, a dataclass)

// The hash of a tuple's items, kept from the first time it is asked for, as CPython 3.14 does (0: not asked for yet, or 0).
// Two threads that ask at once write the same. A copy asks anew: a deep one gets other items after it is made.
struct KeptHash {
    KeptHash() = default;
    SNAKEHEAD_INLINE KeptHash(const KeptHash&) {}
    SNAKEHEAD_INLINE KeptHash& operator=(const KeptHash&)
    {
        set(0);
        return *this;
    }
#if defined(SNAKEHEAD_THREADS)
    SNAKEHEAD_INLINE std::int64_t get() const { return value_.load(std::memory_order_relaxed); }
    SNAKEHEAD_INLINE void set(std::int64_t h) { value_.store(h, std::memory_order_relaxed); }

private:
    std::atomic<std::int64_t> value_{0};
#else
    SNAKEHEAD_INLINE std::int64_t get() const { return value_; }
    SNAKEHEAD_INLINE void set(std::int64_t h) { value_ = h; }

private:
    std::int64_t value_ = 0;
#endif
};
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
    // whether its objects may have attributes that border::hooks alone know (a class of a VM's program)
    bool asks = false;
    // the class as the object that its static and class methods run on when they are called on it (class_object); null: none is
    Any (*itself)() = nullptr;
    // of a NamedTuple: where an object keeps its hash (KeptHash); null: it is worked out each time
    KeptHash* (*hash)(Object* self) = nullptr;
};
template <class T>
KeptHash* hash_kept(Object* self)
{
    return &static_cast<T*>(self)->hash_kept_;
}
template <class T>
Any class_itself()
{
    if constexpr (BoxedValue<T>)
        return box(T{});
    else
        return box(static_cast<const Object*>(class_object<T>()));
}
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
// The classes of a program that imports pickle (stdlib/pickle.py): each with what makes an object of it whose
// fields are not set yet
struct PickledClass {
    const ClassTable* table;
    Any (*blank)();
    const char* held;   // which of its own fields typed code holds in a form of its own: "name:what;name:what" (Dyn_tables.held_text)
    const PickledClass* next = nullptr;
};
bool register_pickled(PickledClass* c);
template <class T>
Any blank_object()
{
    if constexpr (BoxedValue<T>)
        return box(T{});
    else if constexpr (std::is_abstract_v<T>)
        return Any();
    else if constexpr (snakehead::detail::has_init<T>)
        return box(static_cast<const Object*>(make<T>().object));
    else if constexpr (std::is_default_constructible_v<T>)
        return box(static_cast<const Object*>(make<T>()));
    else
        return Any();
}
// What makes one, of a class that a loaded module's may derive from (Driver.Adapters)
bool register_blank(const Descriptor* type, Any (*blank)());
Any blank_registered(const Descriptor* type);   // (None: of another class)
// Whether an argument was omitted: its parameter's default is taken.
bool missing(const Any& a);
Any eval_many(Op op, std::string_view name, const Any* x, std::size_t n);
// The arguments a of a call of a function that is compiled once for each type that an Iterable[T] or a Sequence[T] of its parameters
// may have: which of them takes the arguments, as they are in `given`. read: 'I' or 'S' for such a parameter, '.' for another;
// forms: n letters for each def, the type that it takes there: 'l' a list, 't' a tuple, 'i' an iterator.
int read_variant(const Any* a, Any* given, int n, std::string_view read, std::string_view forms);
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
    bool plain;   // plain_params: a call by position with every argument given needs no binding
    SNAKEHEAD_INLINE constexpr FuncInfo(const char* name_, const Param* params_, std::uint16_t nparams_)
        : name(name_), params(params_), nparams(nparams_), plain(plain_params(params_, nparams_)) {}
};

struct FuncObj : Object {
    const FuncInfo* info = nullptr;
    Any (*invoke)(FuncObj* self, const Any* args) = nullptr;
    const Object* (*closure)(const FuncObj* self) = nullptr;   // what it boxes: a variable's is boxed again at each read
    Any wrapped;   // the function that functools.wraps() says it wraps, whose names it has; None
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
    void trace_fields(Tracer& t) const
    {
        f.trace_fields(t);
        trace(t, wrapped);
    }
};
template <class Sig>
const GcType FnBox<Sig>::gc_type = heap_type<FnBox<Sig>>();
template <class Sig>
const Descriptor FnBox<Sig>::descriptor{"function", nullptr, &FnBox<Sig>::gc_type, "builtins", 0, Kind::Function,
                                        DescFlags::dyn_function, object_offset_of<FnBox<Sig>>};

// A function of dynamic code's that typed code takes (Thread(target=server.serve_forever))
bool is_callable(const Any& a);
template <class R, class... A>
struct AnyCallable {
    using How = R (*)(const Any& f, A... a);
    Any f;
    How how;
    R operator()(A... a) const { return how(f, a...); }
    void trace_fields(Tracer& t) const { trace(t, f); }
};
// The function of dynamic code's that a Callable calls so (to_callable), or null
template <class R, class... A>
const Any* called_by(const fn<R(A...)>& f)
{
    using Impl = FnImpl<AnyCallable<R, A...>, R, A...>;
    return f.object() != nullptr && f.object()->type == &Impl::gc_type ? &static_cast<const Impl*>(f.object())->f.f : nullptr;
}

// f as an Any: thunk converts the arguments and calls it (null: its parameters or result are of a
// type dynamic code does not pass yet)
template <class Sig>
Any function(fn<Sig> f, const FuncInfo* info, typename FnBox<Sig>::Thunk thunk)
{
#if defined(SNAKEHEAD_VM_BORDER)
    if (const Any* const own = called_by(f); own != nullptr)   // (it comes back as itself)
        return *own;
#endif
    FnBox<Sig>* b = make<FnBox<Sig>>(f, info, thunk);
    return Any::of_object(&FnBox<Sig>::descriptor, b);
}

// An Any where typed code takes a Callable: the function itself, where it is typed code's own of that type, else one that
// calls it as dynamic code does (how: the arguments boxed, the result converted)
template <class R, class... A>
fn<R(A...)> to_callable(const Any& a, const char* want, typename AnyCallable<R, A...>::How how)
{
    if (a.type() == &FnBox<R(A...)>::descriptor)
        return static_cast<const FnBox<R(A...)>*>(a.object())->f;
    if (!is_callable(a))
        return expected(a, want), fn<R(A...)>();
    return fn<R(A...)>(AnyCallable<R, A...>{a, how});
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
struct DynIterator : Iterator<Any> {
    // g.send(v) of a generator that takes Anys; false for another iterator
    SNAKEHEAD_INLINE virtual bool send(const Any&, Any&) { return false; }
    // g.throw(e) and g.close() of a generator
    SNAKEHEAD_INLINE virtual Any throw_in(BaseException*) { return Any(); }
    SNAKEHEAD_INLINE virtual Any close() { return Any(); }
};

template <class T>
struct GenAdapter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    using Send = Any (*)(Iterator<T>*, const Any&);
    Iterator<T>* it;
    Send sends;
    bool full;   // a Generator<Any, Any, Any>
    bool ended = false, told = false;   // (its StopIteration has what it returned once)
    explicit GenAdapter(Iterator<T>* i, Send s = nullptr, bool f = false) : it(stored_new(this, i)), sends(s), full(f) {}
    bool next(Any& out) override
    {
        T v{};
        if (load(it->state) == -1) [[unlikely]]   // (ended by a yield from, or before it was an Any)
            store(ended, true);
        if (!it->next(v)) {
            store(told, load(ended));
            store(ended, true);
            return false;
        }
        if constexpr (std::is_same_v<T, Any>)
            out = v;
        else
            out = boxed(v);
        return true;
    }
    bool send(const Any& v, Any& out) override
    {
        if (sends == nullptr) {   // (one whose yields' values nothing reads: what is sent goes nowhere)
            if (it->takes_sent() && !v.is_none())
                return false;
            if (load(it->state) == 0 && !v.is_none()) {
                raise_text<TypeError>("can't send non-None value to a just-started generator");
                return false;
            }
            const T x = next_or_stop(it);
            if (load(it->state) == -1)
                store(ended, true);
            if constexpr (std::is_same_v<T, Any>)
                out = x;
            else if (!raised())
                out = boxed(x);
            return true;
        }
        out = sends(it, v);
        if (load(it->state) == -1)
            store(ended, true);
        return true;
    }
    Any throw_in(BaseException* e) override
    {
        const T v = throw_into(it, e);
        if (load(it->state) == -1)
            store(ended, true);
        if (raised())
            return Any();
        if constexpr (std::is_same_v<T, Any>)
            return v;
        else
            return boxed(v);
    }
    Any close() override
    {
        const bool returned = close_by_hand(it);
        if (load(it->state) == -1)
            store(ended, true);
        Object* const args = returned ? it->stop_args() : nullptr;
        return args == nullptr ? Any() : tuple_of<Any>::of_object(static_cast<ListObject<Any>*>(args))[0];
    }
    Object* stop_args() override { return load(told) ? nullptr : it->stop_args(); }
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

// ... and one that takes what it is sent, an Any
template <class T, class R>
Any from_generator(Generator<T, Any, R>* g)
{
    if (g == nullptr)
        return Any();
    GenAdapter<T>* a = make<GenAdapter<T>>(static_cast<Iterator<T>*>(g), [](Iterator<T>* it, const Any& v) {
        const T x = snakehead::send(static_cast<Generator<T, Any, R>*>(it), v);
        if constexpr (std::is_same_v<T, Any>)
            return x;
        else
            return raised() ? Any() : boxed(x);
    }, std::is_same_v<T, Any> && std::is_same_v<R, Any>);
    return Any::of_object(&GenAdapter<T>::descriptor, static_cast<Object*>(static_cast<DynIterator*>(a)));
}

// ... and one that takes values of the type S, which `To` makes of an Any (or leaves its TypeError pending); None is a next()
template <class T, class S, class R, class To>
Any from_generator(Generator<T, S, R>* g, To)
{
    if (g == nullptr)
        return Any();
    GenAdapter<T>* a = make<GenAdapter<T>>(static_cast<Iterator<T>*>(g), [](Iterator<T>* it, const Any& v) {
        T x{};
        if (v.is_none())
            x = next_or_stop(it);
        else {
            const S sent = To()(v);
            if (!raised())
                x = snakehead::send(static_cast<Generator<T, S, R>*>(it), sent);
        }
        if constexpr (std::is_same_v<T, Any>)
            return x;
        else
            return raised() ? Any() : boxed(x);
    });
    return Any::of_object(&GenAdapter<T>::descriptor, static_cast<Object*>(static_cast<DynIterator*>(a)));
}

SNAKEHEAD_RAISES SNAKEHEAD_COLD void no_generator(const Any& a);
// ... and one of those back, for `yield from` (builtin:delegates says of what); null and a TypeError for another value
inline bool delegates(const Any& it) { return it.type() == &GenAdapter<Any>::descriptor && static_cast<GenAdapter<Any>*>(static_cast<DynIterator*>(it.object()))->full; }
SNAKEHEAD_INLINE Generator<Any, Any, Any>* to_generator(const Any& a)
{
    if (!delegates(a)) [[unlikely]]
        return no_generator(a), nullptr;
    return static_cast<Generator<Any, Any, Any>*>(static_cast<GenAdapter<Any>*>(static_cast<DynIterator*>(a.object()))->it);
}
Any iterator_of(const Any& v);   // iter(v)

Any steps_over(const Any& v);                  // iter(v), of any iterable, for step_iterator
bool step_iterator(const Any& it, Any& out);   // its next value; false: it has none, or raised
// What dynamic code gives where typed code takes an Iterator[T]: its values, each converted when it is asked for
template <class T>
struct AnySteps final : Iterator<T> {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any it;
    T (*as)(const Any& x);
    AnySteps(const Any& i, T (*f)(const Any& x)) : it(stored_new(this, i)), as(f) {}
    bool closes() const override { return false; }
    bool next(T& out) override
    {
        Any x;
        if (this->state == -1 || !step_iterator(it, x)) {
            this->state = -1;
            return false;
        }
        out = stored(this, as(x));
        return !raised();
    }
    void trace_fields(Tracer& t) const { trace(t, it); }
};
template <class T>
const GcType AnySteps<T>::gc_type = heap_type<AnySteps<T>>();
template <class T>
const Descriptor AnySteps<T>::descriptor{"iterator", nullptr, &AnySteps<T>::gc_type, "builtins", 0, Kind::Class, 0, object_offset_of<AnySteps<T>>};
template <class T>
Iterator<T>* to_steps(const Any& a, T (*as)(const Any& x))
{
    // (a typed generator of such values that went to the module and comes back: itself)
    if (a.type() == &GenAdapter<T>::descriptor)
        return static_cast<GenAdapter<T>*>(static_cast<DynIterator*>(a.object()))->it;
    const Any it = steps_over(a);
    return raised() ? nullptr : make<AnySteps<T>>(it, as);
}

// -- the operations as compiled code calls them ------------------------------------------------
//
// One function for each common operation: its operands and its result pass in registers, and what
// most operands are (two ints of the small range, two floats, a list and an int, an object of the
// class the place saw last) is tested first, inline where the test is about as short as the call.
// eval() does the rest. A function here that may run the program's code or allocate any amount
// ends with a safe point of its own, its result in a root, so that the compiled code writes none
// after it (compiler/ocaml/src/lower/shadow.ml, reach_of).

#if SNAKEHEAD_BIGINT
SNAKEHEAD_INLINE bool two_small(const Any& a, const Any& b)
{
    return a.type() == &int_type && b.type() == &int_type && ((a.int_value().word() | b.int_value().word()) & 1) == 0;
}
#else
SNAKEHEAD_INLINE bool two_small(const Any& a, const Any& b) { return a.type() == &int_type && b.type() == &int_type; }
#endif

SNAKEHEAD_INLINE bool two_floats(const Any& a, const Any& b) { return a.type() == &float_type && b.type() == &float_type; }

// a op b for the operation's number (Op::Add to Op::Xor, Op::IAdd to Op::IXor), a op b of a comparison
Any arith(Op op, Any a, Any b);
bool compares(Op op, Any a, Any b);
bool truth_of(Any a);

template <Op Slow = Op::Add>
SNAKEHEAD_INLINE Any add(Any a, Any b)
{
    if (two_small(a, b)) [[likely]] {
#if SNAKEHEAD_BIGINT
        std::int64_t r;
        if (snakehead::detail::small_add(a.int_value().word(), b.int_value().word(), r)) [[likely]]
            return Any::of_int(Int::of_word(r));
#else
        return Any::of_int(a.int_value() + b.int_value());
#endif
    }
    if (two_floats(a, b))
        return Any::of_float(a.float_value() + b.float_value());
    return arith(Slow, a, b);
}
template <Op Slow = Op::Sub>
SNAKEHEAD_INLINE Any sub(Any a, Any b)
{
    if (two_small(a, b)) [[likely]] {
#if SNAKEHEAD_BIGINT
        std::int64_t r;
        if (snakehead::detail::small_sub(a.int_value().word(), b.int_value().word(), r)) [[likely]]
            return Any::of_int(Int::of_word(r));
#else
        return Any::of_int(a.int_value() - b.int_value());
#endif
    }
    if (two_floats(a, b))
        return Any::of_float(a.float_value() - b.float_value());
    return arith(Slow, a, b);
}
SNAKEHEAD_INLINE Any iadd(Any a, Any b) { return add<Op::IAdd>(a, b); }
SNAKEHEAD_INLINE Any isub(Any a, Any b) { return sub<Op::ISub>(a, b); }
Any mul_other(Any a, Any b);
SNAKEHEAD_INLINE Any mul(Any a, Any b)
{
    if (two_small(a, b)) [[likely]]
        return Any::of_int(a.int_value() * b.int_value());
    if (two_floats(a, b))
        return Any::of_float(a.float_value() * b.float_value());
    return mul_other(a, b);
}
Any truediv_other(Any a, Any b);
SNAKEHEAD_INLINE Any truediv(Any a, Any b)
{
    if (two_floats(a, b) && b.float_value() != 0.0) [[likely]]
        return Any::of_float(a.float_value() / b.float_value());
    return truediv_other(a, b);
}
// a ** b: of a float above 0 a float (another one may be a complex number, or an error)
SNAKEHEAD_INLINE Any power(Any a, Any b)
{
    if (two_floats(a, b) && a.float_value() > 0.0) [[likely]]
        if (const double r = library_pow(a.float_value(), b.float_value()); std::isfinite(r)) [[likely]]
            return Any::of_float(r);
    return arith(Op::Pow, a, b);
}
Any floordiv(Any a, Any b);
Any mod(Any a, Any b);
SNAKEHEAD_INLINE Any bit_and(Any a, Any b)
{
    return two_small(a, b) ? Any::of_int(a.int_value() & b.int_value()) : arith(Op::And, a, b);
}
SNAKEHEAD_INLINE Any bit_or(Any a, Any b)
{
    return two_small(a, b) ? Any::of_int(a.int_value() | b.int_value()) : arith(Op::Or, a, b);
}
SNAKEHEAD_INLINE Any bit_xor(Any a, Any b)
{
    return two_small(a, b) ? Any::of_int(a.int_value() ^ b.int_value()) : arith(Op::Xor, a, b);
}
Any lshift(Any a, Any b);
SNAKEHEAD_INLINE Any rshift(Any a, Any b)
{
    if (two_small(a, b))
        if (const std::int64_t n = b.int_value().value(); n >= 0 && n < 63) [[likely]]
            return Any::of_int(Int(a.int_value().value() >> n));
    return arith(Op::RShift, a, b);
}

#if SNAKEHEAD_BIGINT
#define SNK_DYN_COMPARE(NAME, OP, SYMBOL)                                                                              \
    SNAKEHEAD_INLINE bool NAME(Any a, Any b)                                                                           \
    {                                                                                                                  \
        if (two_small(a, b)) [[likely]]   /* (a small int's word keeps their order) */                                 \
            return a.int_value().word() SYMBOL b.int_value().word();                                                   \
        if (two_floats(a, b))                                                                                          \
            return a.float_value() SYMBOL b.float_value();                                                             \
        return compares(Op::OP, a, b);                                                                                 \
    }
#else
#define SNK_DYN_COMPARE(NAME, OP, SYMBOL)                                                                              \
    SNAKEHEAD_INLINE bool NAME(Any a, Any b)                                                                           \
    {                                                                                                                  \
        if (two_small(a, b)) [[likely]]                                                                                \
            return a.int_value().value() SYMBOL b.int_value().value();                                                 \
        if (two_floats(a, b))                                                                                          \
            return a.float_value() SYMBOL b.float_value();                                                             \
        return compares(Op::OP, a, b);                                                                                 \
    }
#endif
SNK_DYN_COMPARE(eq, Eq, ==)
SNK_DYN_COMPARE(ne, Ne, !=)
SNK_DYN_COMPARE(lt, Lt, <)
SNK_DYN_COMPARE(le, Le, <=)
SNK_DYN_COMPARE(gt, Gt, >)
SNK_DYN_COMPARE(ge, Ge, >=)
#undef SNK_DYN_COMPARE

SNAKEHEAD_INLINE bool truth(Any a)
{
    if (a.type() == &bool_type) [[likely]]
        return a.bool_value();
    return truth_of(a);
}

// -- the quick way through a small function (compiler/ocaml/src/lower/twin.ml, docs/design/quick-functions.md) ------------
//
// Each says whether it could: false, and the function's own body runs. None runs any of the program's code, raises, or allocates.

SNAKEHEAD_INLINE bool quick_float(const Any& a, double& out)
{
    if (a.type() != &float_type) [[unlikely]]
        return false;
    out = a.float_value();
    return true;
}
SNAKEHEAD_INLINE bool quick_small(const Any& a, std::int64_t& out)
{
#if SNAKEHEAD_BIGINT
    return a.type() == &int_type && snakehead::quick_int(a.int_value(), out);
#else   // (every int is a machine integer)
    if (a.type() != &int_type) [[unlikely]]
        return false;
    out = a.int_value().value();
    return true;
#endif
}
SNAKEHEAD_INLINE bool quick_bool(const Any& a, bool& out)
{
    if (a.type() != &bool_type) [[unlikely]]
        return false;
    out = a.bool_value();
    return true;
}
// an int that a double holds exactly
SNAKEHEAD_INLINE bool quick_exact(std::int64_t v, double& out)
{
    out = static_cast<double>(v);
    return v >= -(std::int64_t{1} << 53) && v <= std::int64_t{1} << 53;
}
SNAKEHEAD_INLINE bool quick_real(const Any& a, double& out)
{
    if (a.type() == &float_type) [[likely]] {
        out = a.float_value();
        return true;
    }
    std::int64_t v;
    return quick_small(a, v) && quick_exact(v, out);
}
// two operands of which one is a float at least: what + - * give is one
SNAKEHEAD_INLINE bool quick_floats(const Any& a, const Any& b, double& x, double& y)
{
    if (a.type() == &float_type && b.type() == &float_type) [[likely]] {
        x = a.float_value();
        y = b.float_value();
        return true;
    }
    return (a.type() == &float_type || b.type() == &float_type) && quick_real(a, x) && quick_real(b, y);
}
// a sum or a product of doubles that ints perhaps are the values of: the int would be of this value
SNAKEHEAD_INLINE bool quick_sum(double r) { return r >= -9007199254740992.0 && r <= 9007199254740992.0; }
SNAKEHEAD_INLINE bool quick_product(double r) { return quick_sum(r) && !(r == 0.0 && std::signbit(r)); }
#define SNK_DYN_QUICK(NAME, SYMBOL)                                                                                    \
    SNAKEHEAD_INLINE bool NAME(const Any& a, const Any& b, Any& out)                                                   \
    {                                                                                                                  \
        if (two_small(a, b)) {                                                                                         \
            std::int64_t r = 0;                                                                                        \
            if (!snakehead::NAME(a.int_value().value(), b.int_value().value(), r)) [[unlikely]]                        \
                return false;                                                                                          \
            out = Any::of_int(Int(r));                                                                                 \
            return true;                                                                                               \
        }                                                                                                              \
        double x, y;                                                                                                   \
        if (!quick_floats(a, b, x, y)) [[unlikely]]                                                                    \
            return false;                                                                                              \
        out = Any::of_float(x SYMBOL y);                                                                               \
        return true;                                                                                                   \
    }
#if SNAKEHEAD_BIGINT
SNK_DYN_QUICK(quick_add, +)
SNK_DYN_QUICK(quick_sub, -)
SNK_DYN_QUICK(quick_mul, *)
#endif
#undef SNK_DYN_QUICK
// an operation of two small ints
template <bool (*Of)(std::int64_t, std::int64_t, std::int64_t&)>
SNAKEHEAD_INLINE bool quick_ints(const Any& a, const Any& b, Any& out)
{
    std::int64_t x, y, r = 0;
    if (!quick_small(a, x) || !quick_small(b, y) || !Of(x, y, r)) [[unlikely]]
        return false;
    out = Any::of_int(Int(r));
    return true;
}
// a ** 2
SNAKEHEAD_INLINE bool quick_finite(double r) { return r <= 1.7976931348623157e308 && r >= -1.7976931348623157e308; }
SNAKEHEAD_INLINE bool quick_square(const Any& a, Any& out)
{
#if SNAKEHEAD_BIGINT
    if (a.type() == &int_type)
        return quick_ints<snakehead::quick_mul>(a, a, out);
#endif
    if (a.type() != &float_type) [[unlikely]]
        return false;
    const double r = snakehead::squared(a.float_value());
    out = Any::of_float(r);
    return quick_finite(r);
}
// the items of a list or a tuple of dynamic code, or of a typed list by reference
SNAKEHEAD_INLINE bool quick_length(const Any& a, std::int64_t& n)
{
    if (a.type() != &tuple_type && (a.type() != &ListObject<Any>::descriptor || a.object_unchecked()->type != &ListObject<Any>::gc_type || watching_lists)) [[unlikely]]
        return a.type() == &FieldList::descriptor && !watching_lists && plain_length(static_cast<const FieldList*>(a.object_unchecked()), n);
    n = static_cast<std::int64_t>(static_cast<const ListObject<Any>*>(a.object_unchecked())->items.size());
    return true;
}
SNAKEHEAD_INLINE Any quick_part(const Any& a, std::int64_t i)
{
    if (a.type() == &FieldList::descriptor) [[unlikely]]
        return plain_part(static_cast<const FieldList*>(a.object_unchecked()), i);
    return static_cast<const ListObject<Any>*>(a.object_unchecked())->items.begin()[i];
}
// The changes of such a list (not of a tuple), each after the test that it can be made: v goes in as it is, and there is room for one more
SNAKEHEAD_INLINE bool quick_own(const Any& a) { return a.type() == &ListObject<Any>::descriptor && a.object_unchecked()->type == &ListObject<Any>::gc_type && !snakehead::detail::shared_now(a.object_unchecked()); }
SNAKEHEAD_INLINE const FieldList* quick_field(const Any& a) { return static_cast<const FieldList*>(a.object_unchecked()); }
template <class T>
SNAKEHEAD_INLINE list<T> quick_of(const Any& a) { return list<T>::of_object(static_cast<ListObject<T>*>(quick_field(a)->of)); }
// (an index from the front alone)
SNAKEHEAD_INLINE bool quick_can_put(const Any& a, std::int64_t at, const Any& v)
{
    const auto i = static_cast<std::uint64_t>(at);
    if (a.type() != &FieldList::descriptor)
        return quick_own(a) && i < static_cast<const ListObject<Any>*>(a.object_unchecked())->items.size();
    const FieldList* const f = quick_field(a);
    return v.type() == &int_type ? two_small(v, v) && plain_is<Int>(f) && i < plain_items<Int>(f).items.size()
        : v.type() == &float_type ? plain_is<double>(f) && i < plain_items<double>(f).items.size()
        : v.type() == &StrObject::descriptor && plain_is<str>(f) && i < plain_items<str>(f).items.size();
}
SNAKEHEAD_INLINE void quick_put(const Any& a, std::int64_t at, const Any& v)
{
    const auto i = static_cast<std::size_t>(at);
    if (a.type() != &FieldList::descriptor)
        (void)list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())).store_element(at, v);
    else if (v.type() == &int_type)
        plain_items<Int>(quick_field(a)).items.in_place(i) = v.int_value();
    else if (v.type() == &float_type)
        plain_items<double>(quick_field(a)).items.in_place(i) = v.float_value();
    else
        quick_of<str>(a).set(Int(at), str::of_object(static_cast<StrObject*>(v.object_unchecked())));
}
SNAKEHEAD_INLINE bool quick_has_room(const Any& a, const Any& v)
{
    if (a.type() != &FieldList::descriptor)
        return quick_own(a) && !static_cast<ListObject<Any>*>(a.object_unchecked())->items.shown_full();
    const FieldList* const f = quick_field(a);
    return v.type() == &int_type ? two_small(v, v) && plain_is<Int>(f) && !plain_items<Int>(f).items.shown_full()
        : v.type() == &float_type ? plain_is<double>(f) && !plain_items<double>(f).items.shown_full()
        : v.type() == &StrObject::descriptor && plain_is<str>(f) && !plain_items<str>(f).items.shown_full();
}
SNAKEHEAD_INLINE void quick_push(const Any& a, const Any& v)
{
    if (a.type() != &FieldList::descriptor)
        list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())).append(v);
    else if (v.type() == &int_type)
        quick_of<Int>(a).append(v.int_value());
    else if (v.type() == &float_type)
        quick_of<double>(a).append(v.float_value());
    else
        quick_of<str>(a).append(str::of_object(static_cast<StrObject*>(v.object_unchecked())));
}
// the last item, where there is one; quick_drop takes it from the list
SNAKEHEAD_INLINE bool quick_last(const Any& a, Any& out)
{
    std::int64_t n = 0;
    if (a.type() == &FieldList::descriptor) {
        const FieldList* const f = quick_field(a);
        if (!plain_length(f, n) || n == 0)
            return false;
        out = plain_part(f, n - 1);
        return true;
    }
    if (!quick_own(a) || (n = static_cast<std::int64_t>(static_cast<ListObject<Any>*>(a.object_unchecked())->items.size())) == 0)
        return false;
    out = static_cast<ListObject<Any>*>(a.object_unchecked())->items.begin()[n - 1];
    return true;
}
void last_out(const Any& a);   // (the one item of a typed list goes: Kinds)
SNAKEHEAD_INLINE void quick_drop(const Any& a)
{
    if (std::int64_t n = 0; a.type() == &FieldList::descriptor && plain_length(quick_field(a), n) && n == 1) [[unlikely]]
        last_out(a);
    if (a.type() != &FieldList::descriptor)
        (void)list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())).pop();
    else if (quick_field(a)->plain == FieldList::Ints)
        (void)quick_of<Int>(a).pop();
    else if (quick_field(a)->plain == FieldList::Floats)
        (void)quick_of<double>(a).pop();
    else
        (void)quick_of<str>(a).pop();
}
// a small int in a list or a tuple of ints, strs and Nones
bool quick_contains(const Any& x, const Any& c, bool& out);
// == of two values that are no objects of the program's: 0, 1, or -1 where it can not say. (By value, and with no place for the
// answer: what a function is given by its address is kept in memory, on the way that does not call it too.)
int quick_same(Any a, Any b);
SNAKEHEAD_INLINE bool quick_told(int same, bool& out)
{
    out = same > 0;
    return same >= 0;
}
#define SNK_DYN_QUICK(NAME, SYMBOL, REST)                                                                              \
    SNAKEHEAD_INLINE bool NAME(const Any& a, const Any& b, bool& out)                                                  \
    {                                                                                                                  \
        if (two_small(a, b)) [[likely]] {                                                                              \
            out = a.int_value().value() SYMBOL b.int_value().value();                                                  \
            return true;                                                                                               \
        }                                                                                                              \
        double x, y;                                                                                                   \
        if (!quick_real(a, x) || !quick_real(b, y)) [[unlikely]]                                                       \
            return REST;                                                                                               \
        out = x SYMBOL y;                                                                                              \
        return true;                                                                                                   \
    }
SNK_DYN_QUICK(quick_eq, ==, quick_told(quick_same(a, b), out))
SNK_DYN_QUICK(quick_lt, <, false)
SNK_DYN_QUICK(quick_le, <=, false)
SNK_DYN_QUICK(quick_gt, >, false)
SNK_DYN_QUICK(quick_ge, >=, false)
#undef SNK_DYN_QUICK
SNAKEHEAD_INLINE bool quick_truth(const Any& a, bool& out)
{
    if (a.type() == &bool_type)
        out = a.bool_value();
    else if (a.is_none())
        out = false;
    else if (double x; quick_real(a, x))
        out = x != 0.0;
    else
        return false;
    return true;
}
// whether an object has no attributes of its own, which would go before its class's methods
template <class C>
SNAKEHEAD_INLINE bool quick_plain(const C* o)
{
    if constexpr (requires { o->dyn_attrs_; })
        return o->dyn_attrs_.is_none();
    else
        return true;
}
// a list's items, nobody changing it
template <class T>
SNAKEHEAD_INLINE std::int64_t quick_size(const list<T>& l) { return static_cast<std::int64_t>(l.object()->items.size()); }
template <class T>
SNAKEHEAD_INLINE const T& quick_item(const list<T>& l, std::int64_t i) { return snakehead::detail::ListSlot<T>::get(l.object()->items.begin()[i]); }
// A list that is changed as it is: no copy of a list of dynamic code's (own_list)
template <class T>
SNAKEHEAD_INLINE bool quick_owned(const list<T>& l)
{
    const Object* const o = l.object();
    return o != nullptr && o->type == &ListObject<T>::gc_type;
}
template <class T>
SNAKEHEAD_INLINE void quick_put(const list<T>& l, std::int64_t i, std::type_identity_t<T> v)
{
    l.overwritten(static_cast<std::size_t>(i), v);
    l.object()->items.in_place(static_cast<std::size_t>(i)) = typename snakehead::detail::ListSlot<T>::type(l.in_place(v));
}

// A local of dynamic code before its first assignment: a value no script makes. bound: its read
// where that may come first (an UnboundLocalError pending); free: the same in a closure.
extern const Descriptor unbound_desc;
SNAKEHEAD_INLINE Any unbound() { return Any::of_object(&unbound_desc, nullptr); }
SNAKEHEAD_COLD void unbound_error(const char* name, bool free);
SNAKEHEAD_INLINE Any bound(Any a, const char* name)
{
    if (a.type() == &unbound_desc) [[unlikely]]
        return unbound_error(name, false), Any();
    return a;
}
SNAKEHEAD_INLINE Any free(Any a, const char* name)
{
    if (a.type() == &unbound_desc) [[unlikely]]
        return unbound_error(name, true), Any();
    return a;
}
SNAKEHEAD_COLD void undefined_error(const char* name);
SNAKEHEAD_INLINE Any defined(Any a, const char* name)   // a variable of the module's, read in its top
{
    if (a.type() == &unbound_desc) [[unlikely]]
        return undefined_error(name), Any();
    return a;
}

// a bound of range(), a start of enumerate(): the int a is, or its __index__'s
Int index_value(Any a);
// a standard module's float parameter: the number a is, or what its __float__ or __index__ gives
SNAKEHEAD_RAISES double real_value_of(const Any& a);
inline double real_value(const Any& a) { return a.kind() == Kind::Float ? a.float_value() : real_value_of(a); }
// a, whose type is the int or the str that is read and no Enum's member (the builtin "exact")
Any no_exact(const Any& a, const char* type);
SNAKEHEAD_INLINE Any exact_int(const Any& a) { return a.type() == &int_type ? a : no_exact(a, "int"); }
SNAKEHEAD_INLINE Any exact_str(const Any& a) { return a.type() == &StrObject::descriptor ? a : no_exact(a, "str"); }
str str_to_find(const Any& a);   // x of `x in s`, s a str

// a name of the program's, its hash with it (made when the program is compiled)
constexpr std::uint32_t name_hash(std::string_view s)
{
    std::uint32_t h = 2166136261u;
    for (const char c : s)
        h = (h ^ static_cast<unsigned char>(c)) * 16777619u;
    return h;
}

// The names that builtin() knows, each by its place here
constexpr std::string_view names_of_builtins[] = {
    "give_back", "omitted", "notimplemented", "declined", "to_raise", "to_cause", "digits_of", "float_result",
    "unbound", "bound", "free", "getattr", "hasattr", "setattr", "__put__", "callable", "typename",
    "dataclass_fields", "fspath", "exact", "typeis", "isinstance_builtin", "dict_of", "dict", "set_of", "set_ofc",
    "set", "frozenset", "enum_twin", "module_attribute", "bytes_like", "__clone__", "__alias__", "__fill__",
    "__fields__", "vars", "id", "hash", "method_held", "method_there", "tuple_of", "list", "tuple", "sorted", "sum",
    "min", "max", "any", "all", "range", "iter", "enumerate", "zip", "map", "filter", "object", "array", "bytes",
    "bytearray", "str", "int", "float", "bool", "wraps", "typeobj", "type", "union", "isinstance", "abstract",
    "protocol", "issubclass", "reversed", "pow", "divmod", "round", "format", "floor", "ceil", "trunc", "ord", "chr",
    "getslice", "setslice", "delslice", "seq_index", "slice_bound", "index_of", "hex", "oct", "bin",
    "copied", "complex_zero", "method", "delattr", "real", "reals", "indexes",
};
constexpr std::size_t n_builtins = std::size(names_of_builtins);
// Where each name is found: by its hash, then the places after
constexpr auto builtin_places = [] {
    std::array<std::uint8_t, 512> at{};
    for (std::size_t i = 0; i < n_builtins; i++) {
        std::size_t k = name_hash(names_of_builtins[i]) % at.size();
        while (at[k] != 0)
            k = (k + 1) % at.size();
        at[k] = static_cast<std::uint8_t>(i + 1);
    }
    return at;
}();
static_assert(n_builtins < 200);
constexpr int builtin_number(std::string_view name)   // 0: another name
{
    for (std::size_t k = name_hash(name) % builtin_places.size(); builtin_places[k] != 0; k = (k + 1) % builtin_places.size())
        if (names_of_builtins[builtin_places[k] - 1] == name)
            return builtin_places[k];
    return 0;
}
// What run() is told: a literal's number is made when the program is compiled. 0: no built-in's name, or it has keywords or
// spread arguments; a name that is no literal has 0 too, and is looked up
struct RunName {
    const char* data;
    std::uint32_t size;
    std::uint8_t number;
    template <std::size_t N>
    consteval RunName(const char (&t)[N])
        : data(t), size(static_cast<std::uint32_t>(N - 1)), number(static_cast<std::uint8_t>(builtin_number(std::string_view(t, N - 1)))) {}
    constexpr inline RunName(std::string_view t) : data(t.data()), size(static_cast<std::uint32_t>(t.size())), number(0) {}
    inline RunName(const std::string& t) : RunName(std::string_view(t)) {}
    constexpr inline std::string_view text() const { return {data, size}; }
};

// How the objects of a class answer to an attribute's name, looked up once (dynamic.cpp, answer_of): made when
// it is first asked for, never changed nor freed, so that any thread may read one.
struct Answer {
    const Descriptor* type;
    const Descriptor* reads;    // the type again where the name is an Any at `offset`, else no value's: one test for both
    const Descriptor* writes;   // ... and one that may be set (`what` is Slot)
    const Descriptor* calls;    // ... a `plain` method that no attribute of the object can hide
    std::uint32_t hash;
    // Slot: a field that is an Any, at `offset`; Fixed: a field of a frozen class or a NamedTuple (at `offset` where it is an Any)
    // Asked: one that is looked up each time (a field that an object may not have yet)
    enum What : std::uint8_t { Nothing, Slot, ByCall, OfClass, IsMethod, Fixed, Asked } what;
    bool plain;                 // a method that takes its arguments as they come
    bool generated;             // a method that @dataclass generated
    bool asks;                  // an object may have attributes that border::hooks know
    std::uint16_t nparams;
    std::int32_t offset;
    std::int32_t extras;        // where the object keeps the attributes set after __init__, or -1
    const Field* field;         // ByCall, OfClass, Fixed
    const Any* global;          // OfClass, of one that is an Any: where it is
    const Method* method;
    Any (*call)(Object* self, const Any* args);
    const char* name;
    Answer* next;
    bool of_tuple = false;      // the class is a NamedTuple
    bool puts = false;          // a property with a setter, which a store runs (field->put)
};
extern const Answer no_answer;   // of a type that no value has
extern const Descriptor no_type;   // such a type (None's is null)

// Where the compiler knows which few classes have a name (lower/known_classes.ml): whether o is an object of C itself, or of C or a
// class below it; `plainly`: one without attributes of its own, which would go before a method; and that object
template <class C>
SNAKEHEAD_INLINE bool is_exactly(const Any& o)
{
    return o.type() == &C::descriptor;
}
template <class C>
SNAKEHEAD_INLINE bool is_a(const Any& o)
{
    for (const Descriptor* d = o.type(); d != nullptr; d = d->base)
        if (d == &C::descriptor)
            return true;
    return false;
}
template <class C>
SNAKEHEAD_INLINE C* as_a(const Any& o)
{
    Object* const it = o.object_unchecked();
#if defined(__clang__) || defined(__GNUC__)
    if (it == nullptr)   // (the cast of a base that is not at the object's start would ask)
        __builtin_unreachable();
#endif
    return static_cast<C*>(it);
}
template <class C>
SNAKEHEAD_INLINE bool plainly(const Any& o)
{
    if constexpr (requires(const C& c) { c.dyn_attrs_; })
        return as_a<C>(o)->dyn_attrs_.is_none();
    else
        return true;
}
template <class C>
SNAKEHEAD_INLINE bool is_exactly_plainly(const Any& o)
{
    return is_exactly<C>(o) && plainly<C>(o);
}
template <class C>
SNAKEHEAD_INLINE bool is_a_plainly(const Any& o)
{
    return is_a<C>(o) && plainly<C>(o);
}

// A place of the program that names an attribute, with the answer of the class it saw last.
struct Site {
    const char* name;
    std::uint32_t size;
    std::uint32_t hash;
    mutable std::atomic<const Answer*> last{&no_answer};
    mutable std::atomic<const Descriptor*> found{&no_type};   // the type that method_there last found to have the method
    template <std::size_t N>
    constexpr Site(const char (&n)[N]) : name(n), size(N - 1), hash(name_hash(std::string_view(n, N - 1))) {}
    inline explicit Site(std::string_view n) : name(n.data()), size(static_cast<std::uint32_t>(n.size())), hash(name_hash(n)) {}   // (one that stays)
};
Any getattr_of(const Site& s, Any o);
SNAKEHEAD_INLINE Any getattr(const Site& s, Any o)
{
    const Answer* const a = s.last.load(std::memory_order_acquire);
    if (o.type() == a->reads) [[likely]]
        return load(*reinterpret_cast<const Any*>(reinterpret_cast<const char*>(o.object_unchecked()) + a->offset));
    return getattr_of(s, o);
}
// o.m where the program gives the name one type alone: the value checked to be of it
template <class T>
SNAKEHEAD_INLINE T attr_as(const Site& s, Any o)
{
    const Any v = getattr(s, o);
    if (raised()) [[unlikely]]
        return unfilled<T>();
    if constexpr (std::is_same_v<T, Int>)
        return to_int(v);
    else if constexpr (std::is_same_v<T, double>)
        return to_float(v);
    else if constexpr (std::is_same_v<T, bool>)
        return to_bool(v);
    else if constexpr (std::is_same_v<T, bytes>)
        return to_bytes(v);
    else
        return to_str(v);
}
template <class C>
SNAKEHEAD_INLINE C* object_attr(const Site& s, Any o, bool optional)
{
    const Any v = getattr(s, o);
    return raised() ? nullptr : to_object<C>(v, optional);
}
// o.m of a call o.m(...), before its arguments run: any other value than a class's has its method looked up at the call
Any method_held_of(const Site& s, Any o);
SNAKEHEAD_INLINE Any method_held(const Site& s, Any o)
{
    const Answer* const a = s.last.load(std::memory_order_acquire);
    if (o.type() == a->reads) [[likely]]
        return load(*reinterpret_cast<const Any*>(reinterpret_cast<const char*>(o.object_unchecked()) + a->offset));
    return method_held_of(s, o);
}
// The same where nothing but the call reads it: o itself where that is a method of o's class (call_kept), so that no object is made for it
Any method_kept_of(const Site& s, Any o);
SNAKEHEAD_INLINE Any method_kept(const Site& s, Any o)
{
    if (o.type() == s.last.load(std::memory_order_acquire)->calls) [[likely]]
        return o;
    return method_kept_of(s, o);
}
// ... and the call: of the method of the object's class, whatever attribute the object was given since
Any call_kept_of(const Site& s, Any held, std::initializer_list<Any> args);
SNAKEHEAD_INLINE Any call_kept(const Site& s, Any held, std::initializer_list<Any> args)
{
    const Answer* const a = s.last.load(std::memory_order_acquire);
    if (held.type() == a->calls && args.size() == a->nparams) [[likely]]
        return a->call(held.object_unchecked(), args.begin());
    return call_kept_of(s, held, args);
}
// o itself, for a call o.m(...) whose arguments do something: CPython's AttributeError where o has no m, raised before they run
Any method_there_of(const Site& s, Any o);
SNAKEHEAD_INLINE Any method_there(const Site& s, Any o)
{
    if (o.type() == s.found.load(std::memory_order_relaxed)) [[likely]]
        return o;
    return method_there_of(s, o);
}
void setattr_of(const Site& s, Any o, Any v);
SNAKEHEAD_INLINE void setattr(const Site& s, Any o, Any v)
{
#if !defined(SNAKEHEAD_THREADS)
    const Answer* const a = s.last.load(std::memory_order_acquire);
    if (o.type() == a->writes) [[likely]] {
        Object* const p = o.object_unchecked();
        *reinterpret_cast<Any*>(reinterpret_cast<char*>(p) + a->offset) = stored<Any>(p, v);
        return;
    }
#endif
    setattr_of(s, o, v);
}
// The set that a set comprehension, or set() of a generator expression, makes: a new one, and an element put into it
Any empty_set();
SNAKEHEAD_RAISES void include(const Any& set, const Any& element);
SNAKEHEAD_RAISES void include_item(const Any& d, const Any& key, const Any& v);   // the same of a dict comprehension
// o.name(args...), all of them by position
Any callmethod_of(const Site& s, Any o, std::initializer_list<Any> args);
SNAKEHEAD_INLINE Any callmethod(const Site& s, Any o, std::initializer_list<Any> args)
{
    const Answer* const a = s.last.load(std::memory_order_acquire);
    if (o.type() == a->calls && args.size() == a->nparams) [[likely]]
        return a->call(o.object_unchecked(), args.begin());
    return callmethod_of(s, o, args);
}
// o.name(args..., *last), the last of args the values that are spread
Any callmethod_spread(const Site& s, Any o, std::initializer_list<Any> args);
// f(*args, **named), the arguments gathered already; **d and no positional ones, as it takes them
Any call_spread(Any f, Any args, Any named);
Any keywords_of(Any d);
Any positional_of(Any xs);
Any no_arguments();
// f(args...), all of them by position
Any call(Any f, std::initializer_list<Any> args);

Any neg_other(Any a);
inline Any neg(Any a)
{
    if (a.type() == &float_type)
        return Any::of_float(-a.float_value());
    if (two_small(a, a))
        return Any::of_int(Int(-a.int_value().value()));   // (its magnitude fits 63 bits)
    return neg_other(a);
}

// int(a) and float(a)
Int int_other(Any a);
double float_other(Any a);
inline Int whole_of(Any a)
{
    if (a.type() == &float_type) {
        const double x = a.float_value();
        if (x > -4e18 && x < 4e18) [[likely]]
            return Int(static_cast<std::int64_t>(x));
    }
    else if (a.type() == &int_type)
        return a.int_value();
    return int_other(a);
}
inline double number_of(Any a) { return a.type() == &float_type ? a.float_value() : float_other(a); }

// The place in a list of an index at or after its start: null where it is not a list, or not such an
// index, or where another thread may change the list (its reads and stores are the list's own, SPEC.md 5.3 T7)
// (null too for a store into a list that is lent to typed code)
template <bool Store = false>
inline Any* item_of(const Any& a, const Any& key)
{
    if (a.type() == &ListObject<Any>::descriptor && two_small(key, key)) [[likely]] {
        if (snakehead::detail::shared_now(a.object_unchecked())) [[unlikely]]
            return nullptr;
        if constexpr (Store)
            if (a.object_unchecked()->type != &ListObject<Any>::gc_type) [[unlikely]]
                return nullptr;
        auto& items = static_cast<ListObject<Any>*>(a.object_unchecked())->items;
        const std::int64_t i = key.int_value().value();
        if (static_cast<std::uint64_t>(i) < items.size()) [[likely]]
            return &items.in_place(static_cast<std::size_t>(i));
    }
    return nullptr;
}
// abs(a)
Any abs_other(Any a);
inline Any absolute(Any a)
{
    if (a.type() == &float_type)
        return Any::of_float(std::fabs(a.float_value()));
    return abs_other(a);
}
}  // namespace snakehead::dyn

SNAKEHEAD_EXPORT namespace snakehead {
// -- an int or a float ------------------------------------------------------------------------
//
// The value of a name that dynamic code gives ints and floats and nothing else: the union int | float
// (SPEC.md 3.2), whose member is its type, so that an int stays an int. An operand here is one, a double or
// an Int. Two floats first, inline; what is left goes to dynamic code's own operation, which ends with a safe
// point of its own as those above do.
using Num = std::variant<double, Int>;

namespace num {
SNAKEHEAD_INLINE bool is_float(double) { return true; }
SNAKEHEAD_INLINE bool is_float(Int) { return false; }
SNAKEHEAD_INLINE bool is_float(const Num& a) { return a.index() == 0; }
// (one that may be None too)
using MaybeNum = std::variant<double, Int, std::monostate>;
SNAKEHEAD_INLINE bool is_float(const MaybeNum& a) { return a.index() == 0; }
SNAKEHEAD_INLINE double float_in(const MaybeNum& a) { return *std::get_if<0>(&a); }
SNAKEHEAD_INLINE Any any(const MaybeNum& a) { return box(a); }
SNAKEHEAD_INLINE double float_in(double a) { return a; }
SNAKEHEAD_INLINE double float_in(Int) { return 0.0; }
SNAKEHEAD_INLINE double float_in(const Num& a) { return *std::get_if<0>(&a); }
SNAKEHEAD_INLINE Int int_in(double) { return Int(); }
SNAKEHEAD_INLINE Int int_in(Int a) { return a; }
SNAKEHEAD_INLINE Int int_in(const Num& a) { return *std::get_if<1>(&a); }
SNAKEHEAD_INLINE Any any(double a) { return Any::of_float(a); }
SNAKEHEAD_INLINE Any any(Int a) { return Any::of_int(a); }
SNAKEHEAD_INLINE Any any(const Num& a) { return is_float(a) ? Any::of_float(float_in(a)) : Any::of_int(int_in(a)); }
SNAKEHEAD_INLINE Num of_any(const Any& a) { return a.type() == &float_type ? Num(a.float_value()) : Num(a.int_value()); }

// The number an Any holds, where it holds one of the two; else dynamic code's TypeError
Num read_other(const Any& a);
SNAKEHEAD_INLINE Num read(const Any& a) { return a.type() == &float_type || a.type() == &int_type ? of_any(a) : read_other(a); }

// Whether the operands are a float and an int of the small range that is an Int where the compiler knows it (`1 - x`,
// `x * 2`): then the int's double, as CPython converts it, is made inline
template <class A, class B>
inline constexpr bool one_int = std::is_same_v<A, Int> != std::is_same_v<B, Int>;
SNAKEHEAD_INLINE bool float_or_small(double) { return true; }
SNAKEHEAD_INLINE bool float_or_small(Int a) { return a.is_small(); }
SNAKEHEAD_INLINE bool float_or_small(const Num& a) { return is_float(a); }
SNAKEHEAD_INLINE double as_double(double a) { return a; }
SNAKEHEAD_INLINE double as_double(Int a) { return static_cast<double>(a.value()); }
SNAKEHEAD_INLINE double as_double(const Num& a) { return float_in(a); }
// (the ints that a double holds as they are: a comparison is exact)
SNAKEHEAD_INLINE bool exact(Int a) { return a.is_small() && static_cast<std::uint64_t>(a.value()) + (std::uint64_t{1} << 53) <= (std::uint64_t{1} << 54); }
SNAKEHEAD_INLINE bool exact(double) { return true; }
SNAKEHEAD_INLINE bool exact(const Num& a) { return is_float(a); }
SNAKEHEAD_INLINE bool float_or_small(const MaybeNum& a) { return is_float(a); }
SNAKEHEAD_INLINE double as_double(const MaybeNum& a) { return float_in(a); }
SNAKEHEAD_INLINE bool exact(const MaybeNum& a) { return is_float(a); }
template <class A, class B>
inline constexpr bool maybe_none = std::is_same_v<A, MaybeNum> || std::is_same_v<B, MaybeNum>;

// (out of line: an int among the operands. An int of the small range and a float are the float operation of
// CPython; anything else is dynamic code's)
Num add_ints(Num a, Num b);
Num sub_ints(Num a, Num b);
Num mul_ints(Num a, Num b);
double truediv_ints(Num a, Num b);
double float_of_int(Int a);
bool compare_ints(dyn::Op op, Num a, Num b);
Num pow_int(Int a, Int b);

// (a constant or a counter as C++ has it is an int)
template <class T>
concept Word = std::is_integral_v<T> && !std::is_same_v<T, bool>;
template <class T>
SNAKEHEAD_INLINE decltype(auto) operand(const T& a)
{
    if constexpr (Word<T>)
        return Int(a);
    else
        return (a);
}
#define SNK_NUM_WORDS(NAME)                                                                                            \
    if constexpr (Word<A> || Word<B>)                                                                                  \
        return NAME(operand(a), operand(b));                                                                           \
    else

template <class A, class B>
SNAKEHEAD_INLINE Num add(const A& a, const B& b)
{
    SNK_NUM_WORDS(add) {
        if (is_float(a) && is_float(b)) [[likely]]
            return Num(float_in(a) + float_in(b));
        if constexpr (one_int<A, B>)
            if (float_or_small(a) && float_or_small(b)) [[likely]]
                return Num(as_double(a) + as_double(b));
        if constexpr (maybe_none<A, B>)
            return of_any(dyn::add(any(a), any(b)));
        else
            return add_ints(a, b);
    }
}
template <class A, class B>
SNAKEHEAD_INLINE Num sub(const A& a, const B& b)
{
    SNK_NUM_WORDS(sub) {
        if (is_float(a) && is_float(b)) [[likely]]
            return Num(float_in(a) - float_in(b));
        if constexpr (one_int<A, B>)
            if (float_or_small(a) && float_or_small(b)) [[likely]]
                return Num(as_double(a) - as_double(b));
        if constexpr (maybe_none<A, B>)
            return of_any(dyn::sub(any(a), any(b)));
        else
            return sub_ints(a, b);
    }
}
template <class A, class B>
SNAKEHEAD_INLINE Num mul(const A& a, const B& b)
{
    SNK_NUM_WORDS(mul) {
        if (is_float(a) && is_float(b)) [[likely]]
            return Num(float_in(a) * float_in(b));
        if constexpr (one_int<A, B>)
            if (float_or_small(a) && float_or_small(b)) [[likely]]
                return Num(as_double(a) * as_double(b));
        if constexpr (maybe_none<A, B>)
            return of_any(dyn::mul(any(a), any(b)));
        else
            return mul_ints(a, b);
    }
}
template <class A, class B>
SNAKEHEAD_INLINE double truediv(const A& a, const B& b)
{
    SNK_NUM_WORDS(truediv) {
        if (is_float(a) && is_float(b) && float_in(b) != 0.0) [[likely]]
            return float_in(a) / float_in(b);
        if constexpr (one_int<A, B>)
            if (exact(a) && exact(b) && as_double(b) != 0.0) [[likely]]
                return as_double(a) / as_double(b);
        if constexpr (maybe_none<A, B>) {
            const Any r = dyn::truediv(any(a), any(b));
            return r.type() == &float_type ? r.float_value() : 0.0;   // (an exception is pending)
        }
        else
            return truediv_ints(a, b);
    }
}
// a ** b of a b that is a constant and not negative: an int's is an int
SNAKEHEAD_INLINE Num pow(const Num& a, Int b)
{
    return is_float(a) ? Num(fpow(float_in(a), static_cast<double>(b.value()))) : pow_int(int_in(a), b);
}
SNAKEHEAD_INLINE Num neg(const Num& a) { return is_float(a) ? Num(-float_in(a)) : of_any(dyn::neg(any(a))); }
SNAKEHEAD_INLINE Num absolute(const Num& a) { return is_float(a) ? Num(std::fabs(float_in(a))) : of_any(dyn::absolute(any(a))); }
SNAKEHEAD_INLINE double to_float(const Num& a) { return is_float(a) ? float_in(a) : float_of_int(int_in(a)); }
SNAKEHEAD_INLINE bool truth(const MaybeNum& a) { return is_float(a) ? float_in(a) != 0.0 : a.index() == 1 && std::get_if<1>(&a)->sign() != 0; }
SNAKEHEAD_INLINE Num neg(const MaybeNum& a) { return is_float(a) ? Num(-float_in(a)) : of_any(dyn::neg(any(a))); }
SNAKEHEAD_INLINE Num absolute(const MaybeNum& a) { return is_float(a) ? Num(std::fabs(float_in(a))) : of_any(dyn::absolute(any(a))); }
SNAKEHEAD_INLINE bool truth(const Num& a) { return is_float(a) ? float_in(a) != 0.0 : int_in(a).sign() != 0; }

#define SNK_NUM_COMPARE(NAME, OP, SYMBOL)                                                                              \
    template <class A, class B>                                                                                        \
    SNAKEHEAD_INLINE bool NAME(const A& a, const B& b)                                                                 \
    {                                                                                                                  \
        SNK_NUM_WORDS(NAME) {                                                                                          \
        if (is_float(a) && is_float(b)) [[likely]]                                                                     \
            return float_in(a) SYMBOL float_in(b);                                                                     \
        if constexpr (one_int<A, B>)                                                                                   \
            if (exact(a) && exact(b)) [[likely]]                                                                       \
                return as_double(a) SYMBOL as_double(b);                                                               \
        if constexpr (maybe_none<A, B>)                                                                                \
            return dyn::compares(dyn::Op::OP, any(a), any(b));                                                         \
        else                                                                                                           \
            return compare_ints(dyn::Op::OP, a, b);                                                                    \
        }                                                                                                              \
    }
SNK_NUM_COMPARE(eq, Eq, ==)
SNK_NUM_COMPARE(ne, Ne, !=)
SNK_NUM_COMPARE(lt, Lt, <)
SNK_NUM_COMPARE(le, Le, <=)
SNK_NUM_COMPARE(gt, Gt, >)
SNK_NUM_COMPARE(ge, Ge, >=)
#undef SNK_NUM_COMPARE
#undef SNK_NUM_WORDS
}  // namespace num

// What the quick way through a function (compiler/ocaml/src/lower/twin.ml) has for an int | float: the Any of it, and back
namespace dyn {
SNAKEHEAD_INLINE Any quick_boxed(const Num& a) { return num::any(a); }
SNAKEHEAD_INLINE Any quick_boxed(const num::MaybeNum& a) { return a.index() == 0 ? Any::of_float(*std::get_if<0>(&a)) : a.index() == 1 ? Any::of_int(*std::get_if<1>(&a)) : Any(); }
SNAKEHEAD_INLINE Any quick_boxed(const Optional<double>& a) { return a.index() == 0 ? Any::of_float(*std::get_if<0>(&a)) : Any(); }
SNAKEHEAD_INLINE Any quick_boxed(const Optional<Int>& a) { return a.index() == 0 ? Any::of_int(*std::get_if<0>(&a)) : Any(); }
SNAKEHEAD_INLINE bool quick_number(const Any& a) { return a.type() == &float_type || a.type() == &int_type; }
SNAKEHEAD_INLINE Num quick_num(double a) { return Num(a); }
SNAKEHEAD_INLINE Num quick_num(Int a) { return Num(a); }
SNAKEHEAD_INLINE Num quick_num(const Any& a) { return num::of_any(a); }
SNAKEHEAD_INLINE num::MaybeNum quick_maybe_num(double a) { return num::MaybeNum(a); }
SNAKEHEAD_INLINE num::MaybeNum quick_maybe_num(Int a) { return num::MaybeNum(a); }
SNAKEHEAD_INLINE num::MaybeNum quick_maybe_num(const Any& a)
{
    return a.is_none() ? num::MaybeNum(std::in_place_index<2>) : a.type() == &float_type ? num::MaybeNum(a.float_value()) : num::MaybeNum(a.int_value());
}
}  // namespace dyn
}  // namespace snakehead

SNAKEHEAD_EXPORT namespace snakehead::dyn {
// isinstance(a, tuple): a tuple, or an object of a class that is one (a NamedTuple)
bool is_tuple_other(const Any& a);
inline bool is_tuple_value(Any a)
{
    if (a.type() == &tuple_type)
        return true;
    if (a.type() == &int_type || a.type() == &float_type) [[likely]]
        return false;
    return is_tuple_other(a);
}
Any getitem_other(Any a, Any key);
inline Any getitem(Any a, Any key)
{
    if (const Any* const p = item_of(a, key)) [[likely]]
        return *p;
    return getitem_other(a, key);
}
// a is b. An object of a class is itself alone, so two of them are compared by their addresses here. A function, a
// list read from a typed field, a dict of strs, a number and the empty tuple are the same as another by more than
// that (is_same_other, which eval(Op::Is) asks too).
bool is_same_other(const Any& a, const Any& b);
inline bool is_same(const Any& a, const Any& b)
{
    const auto of_a_class = [](const Any& v) { return v.kind() == Kind::Class && (v.type()->flags & (DescFlags::dyn_function | DescFlags::read_again)) == 0; };
    if (of_a_class(a) || of_a_class(b)) [[likely]]
        return a.type() == b.type() && a.object() == b.object();
    if (a.kind() == Kind::Type && b.kind() == Kind::Type)
        return a.type_value() == b.type_value();
    if (a.type() == b.type() && a.object() != nullptr && a.object() == b.object())
        return true;
    return is_same_other(a, b);
}
// {}
Any empty_dict();
// del a[key]
void delitem(Any a, Any key);
// type(a), and id(a)
Any type_of_other(Any a);
inline Any type_of(Any a)
{
    // (what most values are; one of another form of list, dict or tuple too goes on)
    const Descriptor* const t = a.type();
    if (t == &int_type || t == &float_type || t == &bool_type || t == &StrObject::descriptor || t == &tuple_type)
        return Any::of_type(t);
    if (t == &ListObject<Any>::descriptor)
        return Any::of_type(&list_type);
    return type_of_other(a);
}
Any id_of(Any a);
// (a, b) == c, and zip(a, b)
bool eq_pair(Any a, Any b, Any c);
Any zip_of(Any a, Any b);
// x in c, x not in c, str(a), repr(a) and format(a)
bool is_in(Any x, Any c);
bool is_not_in(Any x, Any c);

// x in {"a", 3}, {"a": 1}[x] and get(x) of dynamic code, whose constants the compiler gives in turn (opt/literals.ml). A str, a small
// int or None is compared with each and no container is made; for any other x (its __hash__ and __eq__, an unhashable one's
// TypeError) the container is, and is looked into, as CPython does.
namespace displays {
SNAKEHEAD_INLINE Any literal(std::nullptr_t) { return Any(); }
SNAKEHEAD_INLINE Any literal(none_t) { return Any(); }
template <std::size_t N>
SNAKEHEAD_INLINE Any literal(const char (&text)[N]) { return box(str(text)); }
template <class C>
    requires(!std::is_array_v<C>)
SNAKEHEAD_INLINE Any literal(const C& c)
{
    if constexpr (std::is_same_v<C, bool> || std::is_same_v<C, double>)
        return box(c);
    else
        return box(Int(c));
}
// What x is: a str (text), a small int (number), None, or something else
enum class Sought : unsigned char { text, number, none, other };
SNAKEHEAD_INLINE Sought sought(const Any& x, std::string_view& text, std::int64_t& number)
{
    if (x.is_none())
        return Sought::none;
    if (x.type() == &StrObject::descriptor) {
        text = str::of_object(static_cast<StrObject*>(x.object_unchecked())).view();
        return Sought::text;
    }
    return quick_small(x, number) ? Sought::number : Sought::other;
}
template <std::size_t N>
SNAKEHEAD_INLINE bool same(Sought s, std::string_view text, std::int64_t, const char (&key)[N])
{
    return s == Sought::text && text.size() == N - 1 && std::memcmp(text.data(), key, N - 1) == 0;
}
template <class C>
    requires(!std::is_array_v<C>)
SNAKEHEAD_INLINE bool same(Sought s, std::string_view, std::int64_t number, const C& key)
{
    if constexpr (std::is_same_v<C, Int>)
        return s == Sought::number && Int(number) == key;
    else
        return s == Sought::number && number == static_cast<std::int64_t>(key);
}
template <class C, class V, class... More>
SNAKEHEAD_INLINE bool found(Sought s, std::string_view text, std::int64_t number, Any& out, const C& key, const V& value, const More&... more)
{
    if (same(s, text, number, key)) {
        out = literal(value);
        return true;
    }
    if constexpr (sizeof...(More) != 0)
        return found(s, text, number, out, more...);
    else
        return false;
}
enum class Display : unsigned char { list, set, dict };
// (dynamic.cpp: the container made)
SNAKEHEAD_RAISES SNAKEHEAD_COLD bool in_display(Display what, Any x, const Any* keys, std::size_t n);
SNAKEHEAD_RAISES SNAKEHEAD_COLD Any display_item(Any x, const Any* entries, std::size_t n);
SNAKEHEAD_RAISES SNAKEHEAD_COLD Any display_get(Any x, Any otherwise, const Any* entries, std::size_t n);
template <Display What, class... C>
bool in_literals(const Any& x, const C&... keys)
{
    std::string_view text;
    std::int64_t number = 0;
    const Sought s = sought(x, text, number);
    if (s == Sought::other) [[unlikely]] {
        const Any made[] = {literal(keys)...};
        return in_display(What, x, made, sizeof...(C));
    }
    return (... || same(s, text, number, keys));
}
}  // namespace displays
template <class... C>
SNAKEHEAD_INLINE bool in_literal_list(const Any& x, const C&... keys) { return displays::in_literals<displays::Display::list>(x, keys...); }
template <class... C>
SNAKEHEAD_INLINE bool in_literal_set(const Any& x, const C&... keys) { return displays::in_literals<displays::Display::set>(x, keys...); }
template <class... C>
SNAKEHEAD_INLINE bool in_literal_dict(const Any& x, const C&... keys) { return displays::in_literals<displays::Display::dict>(x, keys...); }
template <class... C>
Any literal_item(const Any& x, const C&... entries)
{
    std::string_view text;
    std::int64_t number = 0;
    const displays::Sought s = displays::sought(x, text, number);
    if (Any out; s != displays::Sought::other && displays::found(s, text, number, out, entries...)) [[likely]]
        return out;
    const Any made[] = {displays::literal(entries)...};   // (the KeyError too)
    return displays::display_item(x, made, sizeof...(C));
}
template <class T, class... C>
Any literal_get(const Any& x, const T& otherwise, const C&... entries)
{
    std::string_view text;
    std::int64_t number = 0;
    const displays::Sought s = displays::sought(x, text, number);
    if (s != displays::Sought::other) [[likely]] {
        Any out;
        return displays::found(s, text, number, out, entries...) ? out : Any(otherwise);
    }
    const Any made[] = {displays::literal(entries)...};
    return displays::display_get(x, Any(otherwise), made, sizeof...(C));
}
template <class... C>
Any literal_get_or_none(const Any& x, const C&... entries) { return literal_get(x, Any(), entries...); }
Any str_text(Any a);
Any repr_text(Any a);
Any plain_text(Any a);
// getattr(o, name, d) and hasattr(o, name) of a name that only a class or the object's own attributes give
// (__deepcopy__): what a class lacks is known at the place
Any getattr_or(const Site& s, Any o, Any d);
bool hasattr_of(const Site& s, Any o);
inline Any setattr_value(const Site& s, Any o, Any v)   // setattr(o, name, v), None
{
    setattr(s, o, v);
    return Any();
}
inline bool is_not_same(const Any& a, const Any& b) { return !is_same(a, b); }
void setitem_other(Any a, Any key, Any v);
bool setitem_plain(Any a, Any key, Any v);   // of a typed list by reference (plain_list); false: setitem_other
inline void setitem(Any a, Any key, Any v)
{
    if (a.type() == &FieldList::descriptor && setitem_plain(a, key, v)) [[unlikely]]
        return;
    if (v.type() == &int_type || v.type() == &float_type) {   // (no object of the heap goes in but a big int)
        if (Any* const p = item_of<true>(a, key); p != nullptr && p->type() == v.type() && (v.type() == &float_type || two_small(v, v))) [[likely]] {
            *p = v;
            return;
        }
    }
    // any other value into a list of Anys that typed code has not lent, by an int: the list's own store of an element,
    // which tells the collector and takes the lock of a list that another thread reaches (list.hpp, store_element)
    else if (a.type() == &ListObject<Any>::descriptor && two_small(key, key)
             && a.object_unchecked()->type == &ListObject<Any>::gc_type) [[likely]] {
        if (list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())).store_element(key.int_value().value(), v)) [[likely]]
            return;
    }
    setitem_other(a, key, v);
}
// len(a): of a list of Anys or a tuple that no other thread reaches, its size at the place
Int len_other(Any a);
inline Int len(Any a)
{
    if ((a.type() == &ListObject<Any>::descriptor && !snakehead::detail::shared_now(a.object_unchecked())) || a.type() == &tuple_type) [[likely]]
        if (const std::size_t n = static_cast<const ListObject<Any>*>(a.object_unchecked())->items.size(); n != 0) [[likely]]   // (0: perhaps a typed list's by now)
            return Int::of_size(n);
    return len_other(a);
}
// What a comprehension over a has room for from its start: 0 where that is not known at once
SNAKEHEAD_INLINE std::size_t room_of(const Any& a)
{
    if ((a.type() == &ListObject<Any>::descriptor && !snakehead::detail::shared_now(a.object_unchecked())) || a.type() == &tuple_type) [[likely]]
        return static_cast<const ListObject<Any>*>(a.object_unchecked())->items.size();
    return 0;
}
// a, b = v: the n values of v, in a tuple or the list they are in (as_pair and item read them at once)
Any unpacked_other(Any v, std::int64_t n);
// ... where v is a tuple, or a list that no other thread reaches, of n items (as len() looks at them)
inline bool unpacks(const Any& v, std::int64_t n)
{
    return n != 0 && ((v.type() == &ListObject<Any>::descriptor && !snakehead::detail::shared_now(v.object_unchecked())) || v.type() == &tuple_type)
           && static_cast<std::int64_t>(static_cast<const ListObject<Any>*>(v.object_unchecked())->items.size()) == n;
}
inline Any unpacked(Any v, std::int64_t n)
{
    if (unpacks(v, n)) [[likely]]
        return v;
    return unpacked_other(v, n);
}
// min(a, b) and max(a, b)
Any lesser(Any a, Any b);
Any greater(Any a, Any b);

// The other operations: eval(), and a safe point
Any run(Op op, RunName name, std::initializer_list<Any> args);
Any getslice(Any o, Any from, Any to, Any step);
// o[key] op= v (op an augmented one); and d[key] += v of the dict d, 0 where it has none: a Counter's
void aug_item(Op op, Any o, Any key, Any v);
void bump(Any d, Any key, Any v);
// What stdlib/_dyn_vars.py asks: whether objects of x's class have a __dict__, as it found before (note_vars); whether a key of vars() is
// one of the names that the library keeps for itself
bool has_vars(Any x);
void note_vars(Any x);
bool own_names(Any d);
Any known_vars(Any x);
void note_ordered(Any x);
bool module_is(Any cls, str name);
bool set_vars(Any of, Any d);
// heapq's two walks, of a heap whose least item is first or (`most`) whose greatest is
bool heap_down(Any heap, Int start, Int at, bool most);
bool heap_up(Any heap, Int at, bool most);
// itertools' starmap(), chain.from_iterable() and zip_longest(), over any values
Any starmap_of(Any f, Any xs);
Any chain_of(Any xs);
Any zip_longest_of(Any xs, Any fill);
void setslice(Any o, Any from, Any to, Any step, Any v);

// The iterator eval(Op::Iter) gave, for a for loop
Iterator<Any>* iterate(const Any& it);

// list(range(from, to, step)): more than a list can hold is the error CPython gives, before the first is made
SNAKEHEAD_RAISES list<Int> range_list(Int from, Int to, std::int64_t step);

// `for x in v`: loop(v) is iter(v) and each next() a step of it, with no iterator object where v is a list, a tuple,
// a set or a range, which are read as they are at each step
class Loop {
public:
    Loop() = default;
    // the next value in `out`: false at the end, or with an exception pending
    SNAKEHEAD_INLINE bool next(Any& out)
    {
        if (of_ == Of::sequence) [[likely]] {
            auto* const o = static_cast<ListObject<Any>*>(over_.object_unchecked());
            if (!snakehead::detail::shared_now(o) && static_cast<std::uint64_t>(at_) < o->items.size()) [[likely]] {
                out = o->items.in_place(static_cast<std::size_t>(at_));
                at_++;
                return true;
            }
        }
        else if (of_ == Of::typed) {
            const auto* const f = static_cast<const FieldList*>(over_.object_unchecked());
            if (plain_is<Int>(f) && static_cast<std::uint64_t>(at_) < plain_items<Int>(f).items.size()) [[likely]] {
                out = Any::of_int(plain_items<Int>(f).items.begin()[at_++]);
                return true;
            }
            if (const Any v = typed_next(); !v.is_none()) {
                out = v;
                return true;
            }
        }
        Any one;   // (`out` in a register, not a place that step() is given)
        if (!step(one))
            return false;
        out = one;
        return true;
    }
    SNAKEHEAD_INLINE void trace_words(Tracer& t) const
    {
        trace(t, over_);
        trace(t, pair_);
    }

private:
    enum class Of : std::uint8_t { nothing, sequence, typed, set, range, iterator, pairs, items };
    friend Loop loop_apart(Any v);
    friend Loop loop(Any v);
    friend Loop loop_other(Any v);
    template <class A, class B>
    friend Loop loop_pairs(const A& a, Any a_from, Any a_to, const B& b, Any b_from, Any b_to);
    bool step(Any& out);
    Any typed_next();   // of a list of ints, floats or strs, by its value; None: step() asks
    Any pair_;                // (loop_apart) the pair of a dict's items, one for all steps
    Any over_;                // the list, tuple, set or range, or the iterator; never another later (a frame's slot holds a copy)
    std::int64_t at_ = 0;     // the next place in it (of a set: in its table; of a range: the index)
    std::int64_t size_ = 0;   // a range's length; a set's when the loop began, -1 once it was found changed
    Of of_ = Of::nothing;
};
Loop loop_other(Any v);
// loop(v) for a loop that takes each value apart at once and does nothing else with it: `for k, v in d.items()` makes no tuple at each step
Loop loop_apart(Any v);
// (made at the place where it is of a list: one that a function gives is written in halves and read whole)
inline Loop loop(Any v)
{
    if ((v.type() == &ListObject<Any>::descriptor && v.object_unchecked()->type == &ListObject<Any>::gc_type) || v.type() == &tuple_type) [[likely]] {
        Loop l;
        l.of_ = Loop::Of::sequence;
        l.over_ = v;
        return l;
    }
    return loop_other(v);
}
// for pair in zip(a[a_from:a_to], b[b_from:b_to]) (None: a bound left out; both: the sequence itself, no slice of it), of a loop that looks at each pair and gives it to aug_item()
// alone: the pair is one again and again, and lists are read where they are, until code of the program's is about to run (before_own_code)
extern const Descriptor* const pairs_type;
struct PairBounds {
    Any a_from, a_to, b_from, b_to;
};
// One of the two: an Any, or a list that has a type
struct PairSource {
    Any any;
    Object* of = nullptr;
    const ListKind* kind = nullptr;
};
SNAKEHEAD_INLINE PairSource pair_source(const Any& a) { return {a}; }
template <class T>
SNAKEHEAD_INLINE PairSource pair_source(const list<T>& xs) { return {Any(), xs.object(), &list_kind<false, T>}; }
Any pairs_over(const PairSource& a, const PairSource& b, const PairBounds& bounds);   // the lists by the pair, or zip()'s iterator; None: raised
template <class A, class B>
inline Loop loop_pairs(const A& a, Any a_from, Any a_to, const B& b, Any b_from, Any b_to)
{
    const Any over = pairs_over(pair_source(a), pair_source(b), PairBounds{a_from, a_to, b_from, b_to});
    Loop l;
    if (!over.is_none())
        l.of_ = over.type() == pairs_type ? Loop::Of::pairs : Loop::Of::iterator;
    l.over_ = over;
    return l;
}
SNAKEHEAD_INLINE void trace(Tracer& t, const Loop& l) { l.trace_words(t); }

// The type object of a built-in type by its name (int, frozenset, generator...), null for another
const Descriptor* builtin_type(std::string_view name);
// The name of the built-in container that a call of the value t makes, as CPython's does: "list" for list[int], which says
// nothing of what goes into it. Empty for list itself and for any other type.
std::string_view container_made(const Descriptor* t);
// type(a): a class's own type object, a built-in type's by its name
const Descriptor* type_of_value(const Any& a);
// int | None and list[int] as values: a type object of the text, a type form (str.hpp). type_union: a | b, null where one
// of them is no type (None is one beside a type). type_subscript: a[args] of a built-in container's type, null for another.
const Descriptor* type_union(const Any& a, const Any& b);
const Descriptor* type_subscript(const Any& a, const std::vector<Any>& args);
// The text and the __qualname__ of a built-in type's method `name`: [].append, whose value `self` is, and list.append, whose
// is the type
std::string native_method_text(const Any& self, std::string_view name);
std::string native_method_qualname(const Any& self, std::string_view name);
// What == and hash() of a type object go by: one for the unions of the same types, whatever their order
const Descriptor* type_identity(const Descriptor* t);
// NotImplemented: a type object of its own, which the operators' dispatch looks for in what a
// dunder method gives. A method whose result is typed bool (__eq__, __lt__) gives false and sets
// `declined` (errors.hpp), which the dispatch clears before a call and reads after it.
extern const Descriptor not_implemented;
// What stands in a function's defaults for one its def computed (Semantic.Dynamic.defaults): the function
// reads the variable that holds it. No program can name it.
extern const Descriptor omitted;
// The mark of an argument left out, which a parameter with a default is asked for by `is`: at the place, not by
// its name through eval()
SNAKEHEAD_INLINE Any left_out() { return Any::of_type(&omitted); }
inline Any omitted_value() { return Any::of_type(&omitted); }
inline bool is_omitted(const Any& a) { return a.type() == &type_type && a.type_value() == &omitted; }
// Setting an attribute of a named tuple: its field, a method of its class, or a new one
SNAKEHEAD_RAISES void namedtuple_set_error(std::string_view cls, std::string_view name, bool field, bool method);
using snakehead::declined;
// Whether a dunder method's result says that it does not take these operands
inline bool said_no(Asking& asking, const Any& result)
{
    return asking.no() || (result.kind() == Kind::Type && result.type_value() == &not_implemented);
}
// Whether the pending exception says no more than that an operator's or an order's method `name` of a class of a standard
// module (t) does not take this operand, where CPython's returns NotImplemented: then nothing is pending any more
bool operand_declined(const Descriptor* t, std::string_view name);
// ... whether t is such a class, or below one
bool of_declining_module(const Descriptor* t);
// pow(b, e, m) of ints, as CPython's: the inverse for a negative e
Any pow_mod(const Any& b, const Any& e, const Any& m);
// A number's attribute (numerator, real), or the call of its method that takes no arguments; a
// pair for as_integer_ratio(). False where it has none of that name
bool number_attr(const Any& x, std::string_view name, Any& out);
// An exception's args, and an OSError's errno, strerror and filename: its arguments, where it has two
// to five of them, as CPython's OSError reads them; None otherwise
bool exception_attr(Object* e, std::string_view name, Any& out);
// e.args = v (`items`: v's values, a list or a tuple of Anys, asked for that name alone), and __cause__, __context__ and
// __suppress_context__; false for another name
bool set_exception_attr(Object* e, std::string_view name, const Any& v, const Any& items);
bool own_of_exception(const Descriptor* type, std::string_view name);
struct NumberResult {
    Any value, second;
    bool pair = false;
};
bool number_method(const Any& x, std::string_view name, NumberResult& out);
// math.floor(x), ceil and trunc of a number
bool number_whole(const Any& x, std::string_view name, Any& out);
// isinstance(a, t)
bool instance_of(const Any& a, const Descriptor* t);
// Whether an object of the class d is one of the class t too, which compiled code takes for none: of a class of a loaded module that
// derives from t, another one's, or that has it beside another base (runtime/vm/derived.inc). Null until there is one
inline constinit std::atomic<bool (*)(const Descriptor* d, const Descriptor* t)> stands_for{nullptr};
// Whether divmod(a, b) of values with no __divmod__ of their own is of two numbers; else CPython's TypeError
bool divmod_takes(const Any& a, const Any& b);
// issubclass(d, t), d a class whose objects are no tuples (a NamedTuple is the caller's question)
bool subclass_of(const Descriptor* d, const Descriptor* t);
// Whether a sequence pattern matches a, which is no list and no tuple: a range, a deque of dynamic code
bool is_sequence(const Any& a);
bool collections_class(const Any& v, std::string_view base);
// The class of stdlib/ with the methods that t, which is dict or list, has for v, an object of a class below t; else null
const Descriptor* held_base(const Any& v, const Descriptor* t);
void over_cached(const Descriptor* c, std::string_view name);
void over_member(std::string_view name);   // C.RED = x, RED a member of the Enum C: CPython's AttributeError
// Whether a is a member of an IntEnum of stdlib/_enum.py (text: of a StrEnum), and the int or the str it is
bool enum_prim(const Any& a, bool text, Any& out);
// the value of an object of a class below that built-in type (stdlib/_dyn_values.py)
bool held_value(const Any& a, std::string_view type, Any& out);
void enum_members_given(int twin, Object* members);   // what <enum_twin> gives (any.hpp, enum_member)
bool own_member_value(const Any& a, Any& out);
extern bool (*enum_member_value)(const Any& a, Any& out);   // the engine's read of a member's _value_
// type(a) is int
inline bool is_just_int(const Any& a) { return a.type() == &int_type; }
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
std::string ascii_of(const std::string& text);   // ascii(): a repr with each code point beyond ASCII escaped
std::string too_many_text(std::string_view shown, std::size_t lo, std::size_t hi, std::size_t given, std::size_t kwonly);
// The operation a dunder method of a built-in type is (xs.__len__()), its operands the object and
// the arguments; false for another name
bool dunder_operation(std::string_view name, std::size_t nargs, Op& op);

// CPython's errors, for the engine's values too
SNAKEHEAD_RAISES SNAKEHEAD_COLD void binary_error(Op op, const Any& a, const Any& b, bool inplace = false);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void compare_error(Op op, const Any& a, const Any& b);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void unary_error(Op op, const Any& a);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void attribute_error(const Any& a, std::string_view name);
// Whether Dynamic.unordered's names have the class `name` ("C "), or with `gives` "+C "
bool vars_unordered(std::string_view names, std::string_view name, bool gives);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void attribute_store_error(const Any& a, std::string_view name);
bool of_built_in_type(std::string_view type);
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
// The ValueError of zip() or map() (`name`) with strict=True: the argument at place `at` (from 0) is shorter, or longer, than those before
SNAKEHEAD_COLD std::string uneven_text(const char* name, std::size_t at, bool shorter);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_iterable(const Any& a, const char* text = nullptr);   // (text: another one, the type's name after one that ends in a space)
inline constexpr const char* no_spread = "Value after * must be an iterable, not ";
inline constexpr const char* no_spread_args = "argument after * must be an iterable, not ";
inline constexpr const char* no_slice_items = "must assign iterable to extended slice";
SNAKEHEAD_RAISES SNAKEHEAD_COLD void not_container(const Any& a);

// Whether the Any x is of the type H, as typed code would be given it (snakehead.types.is_type), which changes nothing of it and raises nothing: a
// bool is no int, an int no float. H is a hint's type: list<H>, dict<K, V>, set<H>, frozenset<H>, std::pair, std::tuple, tuple_of<H>,
// std::variant, Maybe<H>, and else what C++ holds (Dyn_conv.asked).
list<Any> parts_of(const Any& a, int what);   // (a dict's keys, 0, or its values, 1; a set's elements)
bool is_frozen_set(const Any& a);
template <class H>
struct Asked {
    using type = H;   // what C++ holds
    static constexpr bool none = false;
    static bool of(const Any& x)
    {
        if constexpr (std::is_same_v<H, Any>)
            return true;
        else if constexpr (std::is_same_v<H, Int>)
            return x.type() == &int_type;
        else if constexpr (std::is_same_v<H, double>)
            return x.type() == &float_type;
        else if constexpr (std::is_same_v<H, bool>)
            return x.type() == &bool_type;
        else {
            H v{};
            return item_as<false>(x, v);
        }
    }
};
template <class H>
bool is_type(const Any& x) { return Asked<H>::of(x); }
template <class H>
bool all_of_type(const list<Any>& xs)
{
    for (const Any& x : xs)
        if (!is_type<H>(x))
            return false;
    return true;
}
// ... of a list: one that no typed code holds by every value that it ever held (kinds.hpp), one that typed code has by its type
template <class H>
bool would_take(const Any& x)
{
    using T = typename Asked<H>::type;
    if (const FieldList* const f = typed_now(x); f != nullptr && !f->loose())
        return f->kind->type == &ListObject<T>::descriptor && f->kind == &list_kind<Asked<H>::none && std::is_pointer_v<T>, T>;
    const Kinds* const left = left_of(x);
    return kinds_fit<T, Asked<H>::none>(left) && !(std::is_same_v<T, double> && left != nullptr && (left->basics & Kinds::Int) != 0) && all_of_type<H>(items_given(x));
}
template <class H>
struct Asked<Maybe<H>> {
    using type = typename Asked<H>::type;
    static constexpr bool none = true;
    static bool of(const Any& x) { return x.is_none() || is_type<H>(x); }
};
template <class H>
struct Asked<list<H>> {
    using type = list<typename Asked<H>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return any_is_list(x) && (std::is_same_v<H, Any> || would_take<H>(x)); }
};
template <class K, class V>
struct Asked<dict<K, V>> {
    using type = dict<typename Asked<K>::type, typename Asked<V>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return any_is_dict(x) && all_of_type<K>(parts_of(x, 0)) && all_of_type<V>(parts_of(x, 1)); }
};
template <class H>
struct Asked<set<H>> {
    using type = set<typename Asked<H>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return x.kind() == Kind::Set && !is_frozen_set(x) && all_of_type<H>(parts_of(x, 0)); }
};
template <class H>
struct Asked<frozenset<H>> {
    using type = frozenset<typename Asked<H>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return is_frozen_set(x) && all_of_type<H>(parts_of(x, 0)); }
};
template <class H>
struct Asked<tuple_of<H>> {
    using type = tuple_of<typename Asked<H>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return is_any_tuple(x) && all_of_type<H>(items_given(x)); }
};
template <class... Hs>
bool items_of_types(const Any& x)
{
    if (!is_any_tuple(x))
        return false;
    const list<Any> xs = items_given(x);
    std::int64_t i = 0;
    return xs.size().value() == static_cast<std::int64_t>(sizeof...(Hs)) && (is_type<Hs>(xs[Int(i++)]) && ...);
}
template <class... Hs>
struct Asked<std::tuple<Hs...>> {
    using type = std::tuple<typename Asked<Hs>::type...>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return items_of_types<Hs...>(x); }
};
template <class A, class B>
struct Asked<std::pair<A, B>> {
    using type = std::pair<typename Asked<A>::type, typename Asked<B>::type>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return items_of_types<A, B>(x); }
};
template <class... Hs>
struct Asked<std::variant<Hs...>> {
    using type = std::variant<typename Asked<Hs>::type...>;
    static constexpr bool none = false;
    static bool of(const Any& x) { return (is_type<Hs>(x) || ...); }
};
}  // namespace snakehead::dyn

SNAKEHEAD_EXPORT namespace snakehead {

using dyn::trace;   // (a generator's fields are traced by the qualified name, a frame's slots by the argument's namespace)

// print(), str() and repr() of an Any in generated code (dynamic code's print(x)): found by
// argument-dependent lookup from str.hpp's str_text and repr_text
inline std::string to_text(const Any& a) { return dyn::text(a, true); }
inline std::string repr_text(const Any& a) { return dyn::text(a, false); }
// repr() of an Any the shared runtime makes itself (errors.cpp)
std::string any_repr_text(const Any& a);

// x is o, of an Any and an object of a class (or None): whether the Any holds that very object.
template <class B>
    requires(!std::is_same_v<B, Any>)
SNAKEHEAD_INLINE bool same_object(const Any& a, const B& b)
{
    const auto p = detail::object_pointer(b);
    return p != nullptr ? a.object() == static_cast<const Object*>(p) : a.kind() == Kind::None;
}
template <class B>
    requires(!std::is_same_v<B, Any>)
SNAKEHEAD_INLINE bool same_object(const B& b, const Any& a)
{
    return same_object(a, b);
}

}  // namespace snakehead
