// SPDX-License-Identifier: MIT
// Dynamic code's operations on Any (docs/design/microcontroller.md, 9.8): what `a + b`, `a < b`,
// `len(a)`, `str(a)`, `a[i]`... do when the compiler does not know the operands' types, with
// CPython's results and CPython's error texts. They know the values every engine shares: None,
// bool, int, float and str. A value they do not know (an engine's list, dict or object) makes
// them answer false; the engine (the register VM) then does what its own values do, and calls
// the *_error functions here when they do nothing either, so that the texts stay CPython's.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE
#include <cstdint>
#include <functional>
#include <initializer_list>
#include <string>
#include <utility>
#endif

#include "any.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::dyn {

// The operations, numbered as the compiler numbers them (compiler/lib/vm/vmgen.ml, dyn_ops):
// keep the two in the same order.
enum class Op : std::uint8_t {
    Add, Sub, Mul, MatMul, TrueDiv, FloorDiv, Mod, Pow, LShift, RShift, And, Or, Xor,   // binary
    Eq, Ne, Lt, Le, Gt, Ge, Contains, NotContains, Is, IsNot,                             // comparisons
    Neg, Pos, Invert, Abs, Truth, Len, Str, Repr, Int, Float,                             // unary
    Format, GetAttr, SetAttr, CallMethod, Call, GetItem, SetItem, AsList, BoxList, Next, Iter, GetSlice, SetSlice, DelItem, DelSlice, Unpack, Builtin, IAdd,   // the rest
    Count
};

// "+", "<", "unary -" ...: as CPython's messages spell them
const char* op_symbol(Op op);
// type(a).__name__
const char* type_name(const Any& a);
// None, bool, int, float or str: a value these operations know
bool known(const Any& a);

// a op b of two values they know (false otherwise: an operand is the engine's). Raises
// CPython's error where CPython raises one (1 + "a", 1 / 0).
bool binary(Op op, const Any& a, const Any& b, Any& out);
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

// fmt % args: CPython's printf-style formatting of n values. arg(i) is the i-th; text(i, repr)
// the str() (or repr()) of one these operations do not know (the engine's list, object...).
str percent(std::string_view fmt, std::size_t n, const std::function<Any(std::size_t)>& arg,
            const std::function<std::string(std::size_t, bool)>& text);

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
list<Any> to_list(const Any& a);
list<Int> to_list_int(const Any& a);
list<double> to_list_float(const Any& a);
list<bool> to_list_bool(const Any& a);
list<str> to_list_str(const Any& a);
dict<str, Any> to_dict(const Any& a);
// str(a) and repr(a)
std::string text(const Any& a, bool as_str);
// a typed list where dynamic code takes an Any (s.split()): a copy into a list[Any], as the VM's
template <class T>
Any box_copy(const list<T>& xs)
{
    list<Any> out;
    for (const T& x : xs)
        out.append(box(x));
    return box(out);
}
// repr(a) of a dict of any key, a set, a dict view or a range into out (errors.cpp's report of an
// exception's args); false for any other value
bool repr_dynamic(std::string& out, const Any& a);
// a, b = v: the tuple eval(Op::Unpack) gives, as the pair or the items the C++ holds
std::pair<Any, Any> as_pair(const Any& a);
Any item(const Any& a, std::int64_t i);

// CPython's errors, for the engine's values too
[[noreturn]] SNAKEHEAD_COLD void binary_error(Op op, const Any& a, const Any& b);
[[noreturn]] SNAKEHEAD_COLD void compare_error(Op op, const Any& a, const Any& b);
[[noreturn]] SNAKEHEAD_COLD void unary_error(Op op, const Any& a);
[[noreturn]] SNAKEHEAD_COLD void attribute_error(const Any& a, std::string_view name);
[[noreturn]] SNAKEHEAD_COLD void not_callable(const Any& a);
[[noreturn]] SNAKEHEAD_COLD void not_subscriptable(const Any& a);
[[noreturn]] SNAKEHEAD_COLD void no_item_assignment(const Any& a);
[[noreturn]] SNAKEHEAD_COLD void not_iterable(const Any& a);
[[noreturn]] SNAKEHEAD_COLD void not_container(const Any& a);

}  // namespace snakehead::dyn

SNAKEHEAD_EXPORT namespace snakehead {

// print(), str() and repr() of an Any in generated code (dynamic code's print(x)): found by
// argument-dependent lookup from str.hpp's str_text and repr_text
inline std::string to_text(const Any& a) { return dyn::text(a, true); }
inline std::string repr_text(const Any& a) { return dyn::text(a, false); }

}  // namespace snakehead
