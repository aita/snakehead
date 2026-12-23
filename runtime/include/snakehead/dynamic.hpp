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
#include <type_traits>
#include <utility>
#endif

#include "any.hpp"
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
inline Int range_size(std::uint64_t n) { return Int(static_cast<std::int64_t>(n >> 1)) * Int(2) + Int(static_cast<std::int64_t>(n & 1)); }
// range(start, stop, step)[lo:hi:by] of n values (by is not 0): its start, stop and step in out, as
// CPython computes them (PySlice_AdjustIndices); false where one is past 64 bits
inline bool range_slice_of(std::int64_t start, std::int64_t step, std::uint64_t n, const Bound& lo, const Bound& hi, Int by, std::int64_t (&out)[3])
{
    const Int size = range_size(n), low = by < Int(0) ? Int(-1) : Int(0), high = by < Int(0) ? size - Int(1) : size;
    auto place = [&](const Bound& b, Int otherwise) {
        if (!b.given)
            return otherwise;
        const Int at = b.value < 0 ? Int(b.value) + size : Int(b.value);
        return at < low ? low : high < at ? high : at;
    };
    const Int from = place(lo, by < Int(0) ? high : low), to = place(hi, by < Int(0) ? low : high);
    const Int values[3] = {Int(start) + from * Int(step), Int(start) + to * Int(step), Int(step) * by};
    for (int i = 0; i < 3; i++) {
        out[i] = values[i].clamped();
        if (Int(out[i]) != values[i])
            return false;
    }
    return true;
}
// len() of it: CPython's OverflowError past a machine integer (the fault of Int::value())
inline std::int64_t range_len_of(std::uint64_t n) { return range_size(n).value(); }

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
// compared, not subtracted as machine integers, which may pass 64 bits
inline bool range_holds(Int x, std::int64_t start, std::int64_t step, std::uint64_t n)
{
    if (n == 0)
        return false;
    const Int d = x - Int(start);
    const Int at = floordiv(d, Int(step));
    return d % Int(step) == Int(0) && at >= Int(0) && at < range_size(n);
}
// range(start, stop, step)[key]: false where the key is outside
inline bool range_item(Int key, std::int64_t start, std::int64_t step, std::uint64_t n, Int& out)
{
    if (key < Int(0))
        key = key + range_size(n);
    if (key < Int(0) || key >= range_size(n))
        return false;
    out = Int(start) + key * Int(step);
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
[[noreturn]] SNAKEHEAD_COLD void no_str_method(const Any& self, std::string_view name);

// whether CPython's type of a (a built-in one) has the attribute: hasattr()'s answer, which
// attribute_error tells from an attribute that is not built here yet
bool builtin_attribute(const Any& a, std::string_view name);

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

// -- the classes of dynamic code on the C++ path ---------------------------------------------
//
// The compiler writes one ClassTable for each class of a dynamic module: its own fields, methods
// and class attributes (class C: x = 1, the module variable _dyncls_C__x) by name, each reached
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
};

// A method's parameter, after self: how a call passes it (0 by position or keyword, 1 only by
// position, 2 only by keyword) and whether it has a default.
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
    std::uint8_t in;   // DataMethod's: repr, eq, hash
};
enum DataMethod : std::uint8_t { data_repr = 1, data_eq = 2, data_hash = 4, data_order = 8 };   // (order: over the fields of eq)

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
    // the methods @dataclass generates for it (DataMethod's), which the runtime runs over these
    // fields, its bases' among them
    std::uint8_t generated = 0;
    const DataField* data = nullptr;
    std::uint16_t ndata = 0;
};

// Files a class's table (the value is for a static initialiser).
bool register_class(const ClassTable* t);
// Whether an argument was omitted: its parameter's default is taken.
bool missing(const Any& a);
// What a table's function cannot do yet: the TypeError "... does not run on the C++ path yet".
[[noreturn]] SNAKEHEAD_COLD void not_supported(const char* what);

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
};

template <class Sig>
struct FnBox final : FuncObj {
    static const GcType gc_type;
    static const Descriptor descriptor;
    using Thunk = Any (*)(const fn<Sig>& f, const Any* args);
    fn<Sig> f;
    Thunk thunk;
    FnBox(fn<Sig> f_, const FuncInfo* info_, Thunk thunk_) : f(shaded(f_)), thunk(thunk_)
    {
        info = info_;
        invoke = [](FuncObj* self, const Any* args) -> Any {
            FnBox* b = static_cast<FnBox*>(self);
            if (b->thunk == nullptr)
                not_supported("calling this function from dynamic code");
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
    explicit GenAdapter(Iterator<T>* i) : it(shaded(i)) {}
    bool next(Any& out) override
    {
        T v{};
        if (!it->next(v))
            return false;
        if constexpr (std::is_same_v<T, Any>)
            out = v;
        else
            out = box(v);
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

// CPython's errors, for the engine's values too
[[noreturn]] SNAKEHEAD_COLD void binary_error(Op op, const Any& a, const Any& b, bool inplace = false);
[[noreturn]] SNAKEHEAD_COLD void compare_error(Op op, const Any& a, const Any& b);
[[noreturn]] SNAKEHEAD_COLD void unary_error(Op op, const Any& a);
[[noreturn]] SNAKEHEAD_COLD void attribute_error(const Any& a, std::string_view name);
// CPython's AttributeError for setting a read-only property: "property 'n' of 'C' object has no setter"
[[noreturn]] SNAKEHEAD_COLD void no_setter(const Any& a, std::string_view name);
// A class table's set for a property (listed with the class attributes): it is never called; a
// setattr that finds it raises no_setter
void property_set(Object* self, const Any& v);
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
