// SPDX-License-Identifier: MIT
// Dynamic code's operations on the values every engine shares (snakehead/dynamic.hpp).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/os.hpp"
#include "snakehead/dynamic.hpp"
#include "snakehead/program.hpp"
#if defined(SNAKEHEAD_VM_BORDER)   // (a program that holds the VM)
#include "../vm/border_objects.hpp"
#endif

#include <deque>
#include <mutex>
#include <algorithm>
#include <atomic>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "snakehead/builtins.hpp"
#include "snakehead/modules.hpp"
#include "snakehead/os.hpp"
#include "snakehead/reflect.hpp"
#endif

#include "few.hpp"
#include "pickle_text.hpp"
#include "message.hpp"

namespace snakehead {
std::string any_repr_text(const Any& a);   // errors.cpp

const GcType FieldList::gc_type = heap_type<FieldList>();
const Descriptor FieldList::descriptor = detail::runtime_descriptor<FieldList>("list", Kind::List);

}

#if defined(__clang__) || defined(__GNUC__)
#define SNK_AT_ONCE [[gnu::always_inline]] inline   // (snakehead's own macros do not reach a module's unit)
#else
#define SNK_AT_ONCE inline
#endif
namespace snakehead::dyn {
namespace {
// (another thread is in a step of a few instructions)
void wait_a_little([[maybe_unused]] int tries)
{
#if defined(SNAKEHEAD_THREADS)
    detail::read_again_after(std::min(tries + 1, 12));
#endif
}
// While it is there, the typed list f stays one: another thread that would make it one of Anys waits. (One that no other thread reaches needs none)
class ChangingTyped {
public:
    explicit ChangingTyped(FieldList* f) : f_(detail::shared_now(f) ? f : nullptr)
    {
        for (std::uint32_t was = f->state.load(std::memory_order_relaxed); f_ != nullptr;) {
            if ((was & FieldList::leaving) != 0)
                f_ = nullptr, in_ = false;
            else if (f->state.compare_exchange_weak(was, was + FieldList::change_one, std::memory_order_acquire, std::memory_order_relaxed))
                break;
        }
    }
    ~ChangingTyped()
    {
        if (f_ != nullptr)
            f_->state.fetch_sub(FieldList::change_one, std::memory_order_release);
    }
    ChangingTyped(const ChangingTyped&) = delete;
    ChangingTyped& operator=(const ChangingTyped&) = delete;
    bool in() const { return in_; }   // (false: it is being made a list of Anys)

private:
    FieldList* f_;
    bool in_ = true;
};
// op(f) of the typed list that a is now, to read it; false: it is a list of Anys
template <class Op>
SNK_AT_ONCE bool typed_read(const Any& a, Op op)
{
    for (int tries = 0;; tries++) {
        FieldList* const f = typed_now(a);
        if (f == nullptr) [[likely]]
            return false;
        if (const ChangingTyped now(f); now.in())
            return op(f), true;
        wait_a_little(tries);
    }
}
// ... its item i, into out, if it has one
bool typed_item(const Any& a, std::int64_t i, Any& out, bool& there)
{
    return typed_read(a, [&](const FieldList* f) { there = i >= 0 && f->kind->read(f->of, static_cast<std::size_t>(i), out); });
}
bool typed_size(const Any& a, std::int64_t& n)
{
    return typed_read(a, [&](const FieldList* f) { n = static_cast<std::int64_t>(f->kind->size(f->of)); });
}
}  // namespace
}  // namespace snakehead::dyn
namespace snakehead {
list<Any> field_list_items(const Any& a)
{
    list<Any> out;
    if (!dyn::typed_read(a, [&](const FieldList* f) {
            Any x;
            for (std::size_t i = 0; f->kind->read(f->of, i, x); i++)
                out.append(x);
        }))   // (it is one of Anys again)
        return dyn::items_given(a).copy();
    return out;
}
}

namespace snakehead::dyn {

// a local before its first assignment (Dynamic.local_declaration): no value a script makes
const Descriptor unbound_desc{"<unbound>", nullptr, nullptr, nullptr, 0, Kind::Class, 0, 0};

namespace {

bool is_num(const Any& a) { const Kind k = a.kind(); return k == Kind::Int || k == Kind::Bool || k == Kind::Float; }
bool is_intlike(const Any& a) { const Kind k = a.kind(); return k == Kind::Int || k == Kind::Bool; }
// an int or a bool as an Int (a bool: 0 or 1), of any size
Int int_val(const Any& a) { return a.kind() == Kind::Bool ? Int(a.bool_value() ? 1 : 0) : a.int_value(); }
// the same as a machine integer, where one is needed (an index, a count, a width): of a big int
// the OverflowError is pending
std::int64_t int_of(const Any& a)
{
    std::int64_t v = 0;
    (void)detail::value_fits(int_val(a), v);
    return v;
}
// what a __len__ gave, not below 0
std::int64_t len_of(const Any& a)
{
    if (int_val(a) < Int(0))
        return raise_kind(FaultKind::ValueError, "__len__() should return >= 0"), 0;
    if (int_val(a) > INT64_MAX)
        return raise_kind(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer"), 0;
    return int_of(a);
}
double float_of(const Any& a) { return a.kind() == Kind::Float ? a.float_value() : snakehead::to_float(int_val(a)); }
str str_of(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }
Any of_str(const str& s) { return box(s); }

// (one pending already stays: what making the message, or the operand, raised)
void type_error(std::string_view message)
{
    if (!raised())
        raise_kind(FaultKind::TypeError, message.data(), message.size());
}
// ... for what CPython does and dynamic code does not here: noted in a program that loads modules (`snakehead test` asks)
void refusal([[maybe_unused]] std::string_view message)
{
#if defined(SNAKEHEAD_VM_LOADING)
    if (!raised())
        snakehead::loading::note_refused(message);
#endif
    type_error(message);
}

std::string quoted(const Any& a) { return "'" + tp_name(a) + "'"; }

// int ** int: an int for a non-negative exponent (wrapped as every product is), a float for a
// negative one, as in CPython
Any int_pow(Int a, Int n)
{
    if (n < 0) {
        const double x = snakehead::to_float(a), y = raised() ? 0.0 : snakehead::to_float(n);
        return raised() ? Any() : Any::of_float(fpow(x, y));
    }
    return Any::of_int(ipow(a, n));
}

// Ints of any size (Int's own arithmetic: a result past the small range is a big int)
bool int_binary(Op op, Int a, Int b, bool both_bool, Any& out)
{
    switch (op) {
    case Op::Add: out = Any::of_int(a + b); return true;
    case Op::Sub: out = Any::of_int(a - b); return true;
    case Op::Mul: out = Any::of_int(a * b); return true;
    case Op::TrueDiv: out = Any::of_float(snakehead::truediv(a, b)); return true;
    case Op::FloorDiv: out = Any::of_int(snakehead::floordiv(a, b)); return true;
    case Op::Mod: out = Any::of_int(a % b); return true;
    case Op::Pow: out = int_pow(a, b); return true;
    case Op::LShift: out = Any::of_int(lshift(a, b)); return true;
    case Op::RShift: out = Any::of_int(rshift(a, b)); return true;
    // & | ^ of two bools is a bool (True & False is False), as in CPython
    case Op::And: out = both_bool ? Any::of_bool((a & b) != 0) : Any::of_int(a & b); return true;
    case Op::Or: out = both_bool ? Any::of_bool((a | b) != 0) : Any::of_int(a | b); return true;
    case Op::Xor: out = both_bool ? Any::of_bool((a ^ b) != 0) : Any::of_int(a ^ b); return true;
    default: return false;
    }
}

// Whether a ** b, a below 0, is a complex number
bool complex_power(double a, double b) { return std::isfinite(a) && std::isfinite(b) && b != std::floor(b); }

bool float_binary(Op op, double a, double b, Any& out)
{
    switch (op) {
    case Op::Add: out = Any::of_float(a + b); return true;
    case Op::Sub: out = Any::of_float(a - b); return true;
    case Op::Mul: out = Any::of_float(a * b); return true;
    case Op::TrueDiv: out = Any::of_float(div(a, b)); return true;
    case Op::FloorDiv: out = Any::of_float(snakehead::floordiv(a, b)); return true;
    case Op::Mod: out = Any::of_float(snakehead::mod(a, b)); return true;
    case Op::Pow: out = Any::of_float(fpow(a, b)); return true;
    default: return false;
    }
}

// an int against a float, exactly: -1, 0, 1, or 2 when unordered. (Not cmp3_, which compares a
// u64 with a float: a negative int was read as a large one.)
int int_float_cmp(Int i, double d)
{
#if SNAKEHEAD_BIGINT
    return detail::compare_exact(i, d);
#else
    return detail::compare_exact(i.value(), d);
#endif
}

// -1, 0, 1 for two numbers, 2 when unordered (a nan)
int num_cmp(const Any& a, const Any& b)
{
    if (is_intlike(a) && is_intlike(b)) {
        const Int x = int_val(a), y = int_val(b);
        return x < y ? -1 : (x > y ? 1 : 0);
    }
    if (is_intlike(a))
        return int_float_cmp(int_val(a), b.float_value());
    if (is_intlike(b)) {
        const int r = int_float_cmp(int_val(b), a.float_value());
        return r == 2 ? 2 : -r;
    }
    const double x = a.float_value(), y = b.float_value();
    if (x != x || y != y)
        return 2;
    return x < y ? -1 : (x > y ? 1 : 0);
}

bool from_cmp(Op op, int r)
{
    switch (op) {
    case Op::Eq: return r == 0;
    case Op::Ne: return r != 0;
    case Op::Lt: return r == -1;
    case Op::Le: return r == -1 || r == 0;
    case Op::Gt: return r == 1;
    case Op::Ge: return r == 1 || r == 0;
    default: return false;
    }
}

}  // namespace

const char* op_symbol(Op op)
{
    switch (op) {
    case Op::Add: return "+";
    case Op::Sub: return "-";
    case Op::Mul: return "*";
    case Op::MatMul: return "@";
    case Op::TrueDiv: return "/";
    case Op::FloorDiv: return "//";
    case Op::Mod: return "%";
    case Op::Pow: return "** or pow()";
    case Op::LShift: return "<<";
    case Op::RShift: return ">>";
    case Op::And: return "&";
    case Op::Or: return "|";
    case Op::Xor: return "^";
    case Op::Eq: return "==";
    case Op::Ne: return "!=";
    case Op::Lt: return "<";
    case Op::Le: return "<=";
    case Op::Gt: return ">";
    case Op::Ge: return ">=";
    case Op::Neg: return "unary -";
    case Op::Pos: return "unary +";
    case Op::Invert: return "unary ~";
    case Op::Abs: return "abs()";
    default: return "?";
    }
}

const char* type_name(const Any& a)
{
    switch (a.kind()) {
    case Kind::None: return "NoneType";
    case Kind::Bool: return "bool";
    case Kind::Int: return "int";
    case Kind::Float: return "float";
    case Kind::Type:
        return type_short_name(type_of_value(a));
    default: return type_short_name(a.type());
    }
}

// a's class as CPython's errors name it: one that CPython writes in C with its module (datetime.date)
std::string tp_name(const Any& a)
{
    const std::string_view name = type_name(a);
    if (a.object() != nullptr && a.kind() != Kind::Type && a.type()->module != nullptr) {
        const std::string_view module = a.type()->module;
        if (module == "datetime" || (module == "decimal" && name == "Decimal")
            || module == "array" || (module == "collections" && (name == "deque" || name == "defaultdict" || name == "OrderedDict")))
            return std::string(module).append(".").append(name);
    }
    return std::string(name);
}

bool known(const Any& a)
{
    const Kind k = a.kind();
    return k == Kind::None || k == Kind::Bool || k == Kind::Int || k == Kind::Float || k == Kind::Str || is_buffer(a);
}

// A negative number to a fractional power, which binary() leaves: the engine makes it by the program's own complex
// (stdlib/_dyn_snakehead_complex.py), whose 0j it was given
bool complex_power(Op op, const Any& a, const Any& b)
{
    return op == Op::Pow && is_num(a) && is_num(b) && !(is_intlike(a) && is_intlike(b)) && float_of(a) < 0.0 && complex_power(float_of(a), float_of(b));
}
void no_complex_power() { refusal("a negative number to a fractional power, a complex number, is not supported here yet"); }

bool binary(Op op, const Any& a, const Any& b, Any& out, bool inplace)
{
    if (is_num(a) && is_num(b)) {
        if (op == Op::MatMul)
            return binary_error(op, a, b, inplace), true;
        if (is_intlike(a) && is_intlike(b)) {
            if (int_binary(op, int_val(a), int_val(b), a.kind() == Kind::Bool && b.kind() == Kind::Bool, out))
                return true;
        }
        else {
            const double x = float_of(a), y = float_of(b);   // (one of them a float: at most one raises)
            if (op == Op::Pow && x < 0.0 && complex_power(x, y)) [[unlikely]]
                return false;
            if (raised() || float_binary(op, x, y, out))
                return true;
        }
        return binary_error(op, a, b, inplace), true;
    }
    if ((is_bytes_like(a) || is_bytes_like(b)) && bytes_binary(op, a, b, out))
        return true;
    if ((is_array(a) || is_array(b)) && array_binary(op, a, b, out))
        return true;
    const bool sa = a.kind() == Kind::Str || (is_bytes_like(a) && op == Op::Mul), sb = b.kind() == Kind::Str || (is_bytes_like(b) && op == Op::Mul);
    if (sa && sb && op == Op::Add) {
        out = of_str(str_of(a) + str_of(b));
        return true;
    }
    if (op == Op::Mul && ((sa && is_intlike(b)) || (sb && is_intlike(a)))) {
        const Int times = Int(index_sized(sa ? b : a, false));
        if (raised())
            return true;
        out = of_str(str_of(sa ? a : b) * times);
        return true;
    }
    if (op == Op::Mul && (sa || sb) && known(sa ? b : a) && !is_array(a) && !is_array(b))
        return type_error(std::string("can't multiply sequence by non-int of type '") + tp_name(sa ? b : a) + "'"), true;
    if (sa && op == Op::Add && known(b))   // (of an object: its __radd__ first)
        return concat_error(a, b), true;
    if (sa && op == Op::Mod) {
        if (!known(b))
            return false;   // a tuple of the engine's: it calls percent() with its values
        out = of_str(percent(str_of(a).view(), 1, [&](std::size_t) { return b; },
                             [](const Any&, bool) { return std::string(); }));
        return true;
    }
    if (!known(a) || !known(b))
        return false;
    return binary_error(op, a, b, inplace), true;
}

bool compare(Op op, const Any& a, const Any& b, bool& out)
{
    // (an object beside a type may have an __eq__)
    if ((a.kind() == Kind::Type || b.kind() == Kind::Type) && a.object() == nullptr && b.object() == nullptr && (op == Op::Eq || op == Op::Ne)) {
        // type objects: the same class (a class has no metaclass here: == is `is`)
        const bool same = a.kind() == b.kind() && type_identity(a.type_value()) == type_identity(b.type_value());
        out = (op == Op::Eq) == same;
        return true;
    }
    if (is_num(a) && is_num(b)) {
        out = from_cmp(op, num_cmp(a, b));
        return true;
    }
    if (a.kind() == Kind::Str && b.kind() == Kind::Str) {
        const std::string_view x = str_of(a).view(), y = str_of(b).view();
        out = from_cmp(op, x < y ? -1 : (x > y ? 1 : 0));
        return true;
    }
    if (is_bytes_like(a) && is_bytes_like(b)) {
        const std::string_view x = byte_view(a), y = byte_view(b);
        out = from_cmp(op, x < y ? -1 : (x > y ? 1 : 0));
        return true;
    }
    if (is_array(a) && is_array(b)) {
        out = array_compare(op, a, b);
        return true;
    }
    if ((is_bytearray(a) && is_array(b)) || (is_array(a) && is_bytearray(b))) {   // (a bytearray compares itself with any buffer)
        const std::string_view x = byte_view(a), y = byte_view(b);
        out = from_cmp(op, x < y ? -1 : (x > y ? 1 : 0));
        return true;
    }
    if (!known(a) || !known(b))
        return false;
    if (op == Op::Eq || op == Op::Ne) {   // None == None; values of different types are unequal
        const bool same = a.is_none() && b.is_none();
        out = (op == Op::Eq) == same;
        return true;
    }
    return compare_error(op, a, b), true;
}

void compare_error(Op op, const Any& a, const Any& b)
{
    return type_error(std::string("'") + op_symbol(op) + "' not supported between instances of " + quoted(a) + " and " + quoted(b));
}

bool unary(Op op, const Any& a, Any& out)
{
    const Kind k = a.kind();
    if (!known(a))
        return false;
    if (is_bytes_like(a)) {
        switch (op) {
        case Op::Truth: out = Any::of_bool(!byte_view(a).empty()); return true;
        case Op::Len: out = Any::of_int(static_cast<std::int64_t>(byte_view(a).size())); return true;
        case Op::Str: case Op::Repr:
            out = of_str(is_bytes(a) ? repr(bytes::of_object(static_cast<BytesObject*>(a.object())))
                                     : repr(bytearray::of_object(static_cast<ByteArrayObject*>(a.object()))));
            return true;
        case Op::Int: case Op::Float: out = bytes_number(a, op == Op::Float); return true;
        case Op::Neg: case Op::Pos: case Op::Invert: case Op::Abs: return unary_error(op, a), true;
        default: return false;
        }
    }
    if (is_array(a)) {
        switch (op) {
        case Op::Truth: out = Any::of_bool(array_size(a) != 0); return true;
        case Op::Len: out = Any::of_int(array_size(a)); return true;
        case Op::Str: case Op::Repr: out = of_str(array_shown(a)); return true;
        case Op::Int: case Op::Float: out = bytes_number(a, op == Op::Float); return true;   // (its bytes read as text)
        case Op::Neg: case Op::Pos: case Op::Invert: case Op::Abs: return unary_error(op, a), true;
        default: return false;
        }
    }
    switch (op) {
    case Op::Truth:
        out = Any::of_bool(k == Kind::None ? false
                           : k == Kind::Float ? a.float_value() != 0.0
                           : k == Kind::Str ? str_of(a).size().value() != 0
                           : int_val(a) != Int(0));
        return true;
    case Op::Str:
    case Op::Repr:
        if (k == Kind::Str)
            out = op == Op::Str ? a : of_str(repr(str_of(a)));
        else if (k == Kind::None)
            out = of_str(str("None"));
        else if (k == Kind::Bool)
            out = of_str(str(a.bool_value() ? "True" : "False"));
        else if (k == Kind::Int)
            out = of_str(str(to_text(Int(a.int_value()))));
        else
            out = of_str(str(to_text(a.float_value())));
        return true;
    case Op::Len:
        if (k == Kind::Str) {
            out = Any::of_int(str_of(a).size().value());
            return true;
        }
        return type_error(std::string("object of type ") + quoted(a) + " has no len()"), true;
    case Op::Int:
        if (is_intlike(a))
            out = Any::of_int(int_val(a));
        else if (k == Kind::Float)
            out = Any::of_int(snakehead::to_int(a.float_value()));
        else if (k == Kind::Str)
            out = Any::of_int(parse_int(str_of(a)));
        else
            return type_error(std::string("int() argument must be a string, a bytes-like object or a real number, not ") + quoted(a)), true;
        return true;
    case Op::Float:
        if (is_num(a))
            out = Any::of_float(float_of(a));
        else if (k == Kind::Str)
            out = Any::of_float(parse_float(str_of(a)));
        else
            return type_error(std::string("float() argument must be a string or a real number, not ") + quoted(a)), true;
        return true;
    case Op::Neg:
    case Op::Pos:
    case Op::Abs:
        if (is_intlike(a)) {
            const Int v = int_val(a);
            out = Any::of_int(op == Op::Neg ? -v : op == Op::Abs ? abs_int(v) : v);
            return true;
        }
        if (k == Kind::Float) {
            const double v = a.float_value();
            out = Any::of_float(op == Op::Neg ? -v : op == Op::Abs ? std::fabs(v) : v);
            return true;
        }
        return unary_error(op, a), true;
    case Op::Invert:
        if (is_intlike(a)) {
            out = Any::of_int(~int_val(a));
            return true;
        }
        return unary_error(op, a), true;
    default:
        return false;
    }
}

bool format(const Any& a, std::string_view spec, Any& out)
{
    if (const Kind k = a.kind(); !spec.empty() && (k == Kind::Int || k == Kind::Bool || k == Kind::Float || k == Kind::Str))
        if (!spec_ok(k == Kind::Int ? 'i' : k == Kind::Bool ? 'b' : k == Kind::Float ? 'f' : 's', str(spec)))
            return true;   // (its ValueError pending)
    switch (a.kind()) {
    case Kind::Int: out = of_str(format_int(Int(a.int_value()), spec)); return true;
    case Kind::Float: out = of_str(format_float(a.float_value(), spec)); return true;
    case Kind::Bool:
        out = spec.empty() ? of_str(str(a.bool_value() ? "True" : "False")) : of_str(format_bool(a.bool_value(), spec));
        return true;
    case Kind::Str: out = of_str(format_str(str_of(a), spec)); return true;
    case Kind::None:
        if (spec.empty()) {
            out = of_str(str("None"));
            return true;
        }
        return raise_kind(FaultKind::TypeError, "unsupported format string passed to NoneType.__format__"), true;
    default: return false;
    }
}

// ascii(): a repr with each code point beyond ASCII escaped
std::string ascii_of(const std::string& text)
{
    std::string out;
    for (const str& c : str(std::string_view(text)).chars()) {
        const std::int64_t v = ord(c).value();
        if (v < 128) {
            out += static_cast<char>(v);
            continue;
        }
        char buf[snk_escape_max];
        out.append(buf, snk_escape_hex(buf, static_cast<std::uint32_t>(v)));
    }
    return out;
}

namespace {
// printf's d, x, X and o of an int of any size: the precision a least number of digits, the zeros
// of the 0 flag after the sign and the prefix
std::string percent_int(const Int& v, char type, const std::string& flags, bool left, std::int64_t width, std::int64_t prec)
{
    auto has = [&](char f) { return flags.find(f) != std::string::npos; };
    std::string digits(format_int(v, std::string_view(&type, 1)).view());
    std::string head;
    if (digits[0] == '-') {
        head = "-";
        digits.erase(0, 1);
    } else if (has('+'))
        head = "+";
    else if (has(' '))
        head = " ";
    if (has('#') && type != 'd')
        (head += '0') += type;
    if (prec > static_cast<std::int64_t>(digits.size()))
        digits.insert(0, static_cast<std::size_t>(prec) - digits.size(), '0');
    const std::int64_t gap = width - static_cast<std::int64_t>(head.size() + digits.size());
    if (gap <= 0)
        return head + digits;
    const auto n = static_cast<std::size_t>(gap);
    if (left)
        return head + digits + std::string(n, ' ');
    return has('0') ? head + std::string(n, '0') + digits : std::string(n, ' ') + head + digits;
}
}  // namespace

str percent(std::string_view fmt, std::size_t n, const std::function<Any(std::size_t)>& arg,
            const std::function<std::string(const Any&, bool)>& text, const std::function<Any(const str&)>* mapping)
{
    std::string out;
    std::size_t next = 0;
    bool keyed = false;   // a %(name)s was read: the mapping's other keys may go unused
    auto incomplete = [] { return raise_kind(FaultKind::ValueError, "incomplete format"), str(); };
    const std::size_t size = fmt.size();
    for (std::size_t i = 0; i < size;) {
        if (fmt[i] != '%') {
            out += fmt[i++];
            continue;
        }
        i++;
        if (i >= size)
            return incomplete();
        Any found;
        bool named = false;
        if (fmt[i] == '(') {
            if (mapping == nullptr)
                return type_error("format requires a mapping"), str();
            const std::size_t from = ++i;
            for (int depth = 1; i < size; i++) {
                depth += fmt[i] == '(' ? 1 : fmt[i] == ')' ? -1 : 0;
                if (depth == 0)
                    break;
            }
            if (i >= size)
                return raise_kind(FaultKind::ValueError, "incomplete format key"), str();
            found = (*mapping)(str(fmt.substr(from, i - from)));
            if (raised())
                return str();
            i++;
            named = keyed = true;
        }
        auto take = [&]() -> Any {
            if (named) {
                named = false;
                return found;
            }
            if (next >= n || keyed)
                return type_error("not enough arguments for format string"), Any();
            return arg(next++);
        };
        std::string flags;
        while (i < size && std::string_view("-+ #0").find(fmt[i]) != std::string_view::npos)
            flags += fmt[i++];
        bool left = flags.find('-') != std::string::npos;
        // digits, or a * for an argument; -1 for neither
        auto number = [&](std::int64_t most, const char* too_big, bool* star) -> std::int64_t {
            if (i < size && fmt[i] == '*') {
                i++;
                const Any w = take();
                if (raised())
                    return 0;
                if (!is_intlike(w))
                    return type_error("* wants int"), 0;
                *star = true;
                const std::int64_t given = int_of(w);
                if (raised())
                    return 0;
                if (most == INT32_MAX && (given > INT32_MAX || given < INT32_MIN))   // a precision
                    return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int"), 0;
                return given == INT64_MIN ? 0 : given;   // (its negation is no width: none)
            }
            std::int64_t v = 0;
            bool any = false;
            while (i < size && fmt[i] >= '0' && fmt[i] <= '9') {
                const int d = fmt[i++] - '0';
                if (v > (most - d) / 10)
                    return raise_kind(FaultKind::ValueError, too_big, std::strlen(too_big)), 0;
                v = v * 10 + d;
                any = true;
            }
            return any ? v : -1;
        };
        bool star = false;
        std::int64_t width = number(INT64_MAX, "width too big", &star);
        if (raised())
            return str();
        if (star && width < 0) {
            left = true;
            width = -width;
        }
        std::int64_t prec = -1;
        if (i < size && fmt[i] == '.') {
            i++;
            prec = std::max<std::int64_t>(number(INT32_MAX, "precision too big", &star), 0);
            if (raised())
                return str();
        }
        if (i < size && (fmt[i] == 'h' || fmt[i] == 'l' || fmt[i] == 'L'))
            i++;
        if (i >= size)
            return incomplete();
        const char conv = fmt[i++];
        if (conv == '%') {
            out += '%';
            continue;
        }
        if (width > 0 && !check_request(static_cast<std::uint64_t>(width), static_cast<std::uint64_t>(width)))
            return str();
        Any v = take();
        if (raised())
            return str();
        if (Any x; conv != 's' && conv != 'r' && conv != 'a' && (enum_prim(v, conv == 'c', x) || held_value(v, "float", x)))   // (an IntEnum's member)
            v = x;
        const auto pad = [&](std::string s) {
            const std::int64_t len = str(std::string_view(s)).size().value();
            if (width > len) {
                const std::string fill(static_cast<std::size_t>(width - len), ' ');
                s = left ? s + fill : fill + s;
            }
            return s;
        };
        switch (conv) {
        case 's':
        case 'r':
        case 'a': {
            std::string t;
            if (known(v)) {
                Any r;
                unary(conv == 's' ? Op::Str : Op::Repr, v, r);
                if (raised())
                    return str();
                t = std::string(str_of(r).view());
            } else {
                t = text(v, conv != 's');
                if (raised())
                    return str();
            }
            if (conv == 'a')
                t = ascii_of(t);
            if (prec >= 0)
                t = std::string(str(std::string_view(t)).slice(nullptr, Bound(prec), Int(1)).view());
            out += pad(t);
            break;
        }
        case 'd':
        case 'i':
        case 'u': {
            Int x;
            if (is_intlike(v))
                x = int_val(v);
            else if (v.kind() == Kind::Float)
                x = snakehead::to_int(v.float_value());   // (its errors for a nan and an infinity)
            else
                return type_error(std::string("%") + conv + " format: a real number is required, not " + tp_name(v)), str();
            if (raised())
                return str();
            out += percent_int(x, 'd', flags, left, width, prec);
            if (raised())
                return str();
            break;
        }
        case 'x':
        case 'X':
        case 'o':
            if (!is_intlike(v))
                return type_error(std::string("%") + conv + " format: an integer is required, not " + tp_name(v)), str();
            out += percent_int(int_val(v), conv, flags, left, width, prec);
            if (raised())
                return str();
            break;
        case 'e':
        case 'E':
        case 'f':
        case 'F':
        case 'g':
        case 'G': {
            if (!is_intlike(v) && v.kind() != Kind::Float)
                return type_error(std::string("must be real number, not ") + tp_name(v)), str();
            std::string spec;
            if (left)
                spec += '<';
            if (flags.find('+') != std::string::npos)
                spec += '+';
            else if (flags.find(' ') != std::string::npos)
                spec += ' ';
            if (flags.find('#') != std::string::npos)
                spec += '#';
            if (!left && flags.find('0') != std::string::npos)
                spec += '0';
            if (width >= 0)
                spec += std::to_string(width);
            if (prec >= 0)
                spec += "." + std::to_string(prec);
            spec += conv;
            const double x = float_of(v);
            if (raised())
                return str();
            const str shown = format_float(x, spec);
            if (raised())
                return str();
            out += shown.view();
            break;
        }
        case 'c':
            if (is_intlike(v)) {
                const Int c = int_val(v);
                if (c < 0 || c > 0x10FFFF)
                    return raise_kind(FaultKind::OverflowError, "%c arg not in range(0x110000)"), str();
                out += pad(std::string(chr(c).view()));
            } else if (v.kind() == Kind::Str) {
                const std::int64_t len = str_of(v).size().value();
                if (len != 1)
                    return type_error("%c requires an int or a unicode character, not a string of length " + std::to_string(len)), str();
                out += pad(std::string(str_of(v).view()));
            } else
                return type_error(std::string("%c requires an int or a unicode character, not ") + tp_name(v)), str();
            break;
        default: {
            char buf[96];
            const std::size_t size = detail::message(buf, "unsupported format character '", conv, "' (0x", detail::Hex{static_cast<unsigned char>(conv)}, ") at index ", i - 1);
            return raise_kind(FaultKind::ValueError, buf, size), str();
        }
        }
    }
    if (next < n && mapping == nullptr)
        return type_error("not all arguments converted during string formatting"), str();
    return str(std::string_view(out));
}

// -- the methods of built-in types: how many arguments each takes, and str's --

namespace {
// how CPython's C function takes its arguments, which its TypeError's text follows: none
// (METH_NOARGS), one (METH_O), from lo to hi by position, from lo to hi with keywords allowed
enum class Takes : std::uint8_t { None, One, Positional, Keywords };
struct MethodArgs {
    const char* type;
    std::string_view name;
    Takes takes;
    std::uint8_t lo, hi;
};
constexpr MethodArgs method_args[] = {
    {"list", "append", Takes::One, 1, 1}, {"list", "extend", Takes::One, 1, 1}, {"list", "remove", Takes::One, 1, 1},
    {"list", "count", Takes::One, 1, 1}, {"list", "clear", Takes::None, 0, 0}, {"list", "copy", Takes::None, 0, 0},
    {"list", "reverse", Takes::None, 0, 0}, {"list", "insert", Takes::Positional, 2, 2},
    {"list", "pop", Takes::Positional, 0, 1}, {"list", "index", Takes::Positional, 1, 3},
    {"tuple", "count", Takes::One, 1, 1}, {"tuple", "index", Takes::Positional, 1, 3},
    {"range", "count", Takes::One, 1, 1}, {"range", "index", Takes::One, 1, 1},
    {"dict", "get", Takes::Positional, 1, 2}, {"dict", "pop", Takes::Positional, 1, 2},
    {"dict", "setdefault", Takes::Positional, 1, 2}, {"dict", "keys", Takes::None, 0, 0},
    {"dict", "values", Takes::None, 0, 0}, {"dict", "items", Takes::None, 0, 0}, {"dict", "clear", Takes::None, 0, 0},
    {"dict", "copy", Takes::None, 0, 0}, {"dict", "popitem", Takes::None, 0, 0},
    {"dict_keys", "isdisjoint", Takes::One, 1, 1}, {"dict_items", "isdisjoint", Takes::One, 1, 1},
    {"set", "add", Takes::One, 1, 1}, {"set", "discard", Takes::One, 1, 1}, {"set", "remove", Takes::One, 1, 1},
    {"set", "pop", Takes::None, 0, 0}, {"set", "clear", Takes::None, 0, 0},
    {"set", "symmetric_difference_update", Takes::One, 1, 1},
    {"", "copy", Takes::None, 0, 0}, {"", "symmetric_difference", Takes::One, 1, 1},   // ("": set and frozenset)
    {"", "issubset", Takes::One, 1, 1}, {"", "issuperset", Takes::One, 1, 1}, {"", "isdisjoint", Takes::One, 1, 1},
    {"str", "upper", Takes::None, 0, 0}, {"str", "lower", Takes::None, 0, 0}, {"str", "title", Takes::None, 0, 0},
    {"str", "capitalize", Takes::None, 0, 0}, {"str", "swapcase", Takes::None, 0, 0}, {"str", "casefold", Takes::None, 0, 0},
    {"str", "isdigit", Takes::None, 0, 0}, {"str", "isdecimal", Takes::None, 0, 0}, {"str", "isnumeric", Takes::None, 0, 0},
    {"str", "isalpha", Takes::None, 0, 0}, {"str", "isalnum", Takes::None, 0, 0}, {"str", "isupper", Takes::None, 0, 0},
    {"str", "islower", Takes::None, 0, 0}, {"str", "istitle", Takes::None, 0, 0}, {"str", "isspace", Takes::None, 0, 0},
    {"str", "isprintable", Takes::None, 0, 0}, {"str", "isidentifier", Takes::None, 0, 0}, {"str", "isascii", Takes::None, 0, 0},
    {"str", "strip", Takes::Positional, 0, 1}, {"str", "lstrip", Takes::Positional, 0, 1}, {"str", "rstrip", Takes::Positional, 0, 1},
    {"str", "find", Takes::Positional, 1, 3}, {"str", "rfind", Takes::Positional, 1, 3}, {"str", "index", Takes::Positional, 1, 3},
    {"str", "rindex", Takes::Positional, 1, 3}, {"str", "count", Takes::Positional, 1, 3},
    {"str", "startswith", Takes::Positional, 1, 3}, {"str", "endswith", Takes::Positional, 1, 3},
    {"str", "center", Takes::Positional, 1, 2}, {"str", "ljust", Takes::Positional, 1, 2}, {"str", "rjust", Takes::Positional, 1, 2},
    {"str", "zfill", Takes::One, 1, 1}, {"str", "join", Takes::One, 1, 1}, {"str", "partition", Takes::One, 1, 1},
    {"str", "rpartition", Takes::One, 1, 1}, {"str", "removeprefix", Takes::One, 1, 1}, {"str", "removesuffix", Takes::One, 1, 1},
    {"str", "split", Takes::Keywords, 0, 2}, {"str", "rsplit", Takes::Keywords, 0, 2}, {"str", "splitlines", Takes::Keywords, 0, 1},
    {"str", "expandtabs", Takes::Keywords, 0, 1}, {"str", "replace", Takes::Keywords, 2, 3},
    // ("b": bytes and bytearray)
    {"b", "upper", Takes::None, 0, 0}, {"b", "lower", Takes::None, 0, 0}, {"b", "title", Takes::None, 0, 0},
    {"b", "capitalize", Takes::None, 0, 0}, {"b", "swapcase", Takes::None, 0, 0}, {"b", "isdigit", Takes::None, 0, 0},
    {"b", "isalpha", Takes::None, 0, 0}, {"b", "isalnum", Takes::None, 0, 0}, {"b", "isupper", Takes::None, 0, 0},
    {"b", "islower", Takes::None, 0, 0}, {"b", "istitle", Takes::None, 0, 0}, {"b", "isspace", Takes::None, 0, 0},
    {"b", "isascii", Takes::None, 0, 0}, {"b", "strip", Takes::Positional, 0, 1}, {"b", "lstrip", Takes::Positional, 0, 1},
    {"b", "rstrip", Takes::Positional, 0, 1}, {"b", "find", Takes::Positional, 1, 3}, {"b", "rfind", Takes::Positional, 1, 3},
    {"b", "index", Takes::Positional, 1, 3}, {"b", "rindex", Takes::Positional, 1, 3}, {"b", "count", Takes::Positional, 1, 3},
    {"b", "startswith", Takes::Positional, 1, 3}, {"b", "endswith", Takes::Positional, 1, 3}, {"b", "center", Takes::Positional, 1, 2},
    {"b", "ljust", Takes::Positional, 1, 2}, {"b", "rjust", Takes::Positional, 1, 2}, {"b", "zfill", Takes::One, 1, 1},
    {"b", "join", Takes::One, 1, 1}, {"b", "partition", Takes::One, 1, 1}, {"b", "rpartition", Takes::One, 1, 1},
    {"b", "removeprefix", Takes::One, 1, 1}, {"b", "removesuffix", Takes::One, 1, 1}, {"b", "replace", Takes::Positional, 2, 3},
    {"b", "split", Takes::Keywords, 0, 2}, {"b", "rsplit", Takes::Keywords, 0, 2}, {"b", "decode", Takes::Keywords, 0, 2},
    {"b", "hex", Takes::Keywords, 0, 2}, {"b", "splitlines", Takes::Keywords, 0, 1}, {"b", "expandtabs", Takes::Keywords, 0, 1},
    {"bytearray", "append", Takes::One, 1, 1}, {"bytearray", "extend", Takes::One, 1, 1}, {"bytearray", "remove", Takes::One, 1, 1},
    {"bytearray", "insert", Takes::Positional, 2, 2}, {"bytearray", "pop", Takes::Positional, 0, 1}, {"bytearray", "clear", Takes::None, 0, 0},
    {"bytearray", "reverse", Takes::None, 0, 0}, {"bytearray", "copy", Takes::None, 0, 0},
    {"array", "append", Takes::One, 1, 1}, {"array", "remove", Takes::One, 1, 1}, {"array", "count", Takes::One, 1, 1},
    {"array", "fromlist", Takes::One, 1, 1}, {"array", "frombytes", Takes::One, 1, 1}, {"array", "insert", Takes::Positional, 2, 2},
    {"array", "pop", Takes::Positional, 0, 1}, {"array", "index", Takes::Positional, 1, 3}, {"array", "clear", Takes::None, 0, 0},
    {"array", "reverse", Takes::None, 0, 0}, {"array", "byteswap", Takes::None, 0, 0}, {"array", "tolist", Takes::None, 0, 0},
    {"array", "tobytes", Takes::None, 0, 0}, {"array", "__copy__", Takes::None, 0, 0}, {"array", "__deepcopy__", Takes::One, 1, 1},
};
}  // namespace

namespace {
// The entries by a hash of the name: heads[h] is the first of its chain, next[i] the one after i
// (the count, for none).
constexpr std::size_t method_count = sizeof method_args / sizeof method_args[0];
constexpr std::size_t method_hash(std::string_view n)
{
    return n.empty() ? 0 : (n.size() * 7 + static_cast<unsigned char>(n[0]) * 3u + static_cast<unsigned char>(n[n.size() - 1]) * 5u) & 127u;
}
struct MethodIndex {
    std::uint8_t heads[128];
    std::uint8_t next[method_count];
};
constexpr MethodIndex index_methods()
{
    MethodIndex t{};
    for (std::uint8_t& h : t.heads)
        h = method_count;
    for (std::size_t i = method_count; i-- > 0;) {
        std::uint8_t& h = t.heads[method_hash(method_args[i].name)];
        t.next[i] = h;
        h = static_cast<std::uint8_t>(i);
    }
    return t;
}
static_assert(method_count < 255);
constexpr MethodIndex method_index = index_methods();

std::string method_args_text(const MethodArgs& m, std::string_view type, std::string_view name, std::size_t npos, std::size_t nkw)
{
    const std::string shown = std::string(type) + "." + std::string(name) + "()";
    if (nkw != 0 && m.takes != Takes::Keywords)
        return shown + " takes no keyword arguments";
    const std::string given = " (" + std::to_string(npos) + " given)";
    if (m.takes == Takes::None)
        return shown + " takes no arguments" + given;
    if (m.takes == Takes::One)
        return shown + " takes exactly one argument" + given;
    if (m.takes == Takes::Positional) {
        const std::size_t bound = npos < m.lo ? m.lo : m.hi;
        return std::string(name) + " expected " + (m.lo == m.hi ? "" : npos < m.lo ? "at least " : "at most ") + std::to_string(bound)
                   + " argument" + (bound == 1 ? "" : "s") + ", got " + std::to_string(npos);
    }
    if (npos < m.lo)
        return std::string(name) + "() takes at least " + std::to_string(m.lo) + " positional arguments" + given;
    return std::string(name) + "() takes at most " + std::to_string(m.hi) + " argument" + (m.hi == 1 ? "" : "s")
               + " (" + std::to_string(npos + nkw) + " given)";
}
}  // namespace

bool check_method_args(const Any& self, std::string_view name, std::size_t npos, std::size_t nkw)
{
    for (std::size_t i = method_index.heads[method_hash(name)]; i != method_count; i = method_index.next[i]) {
        const MethodArgs& m = method_args[i];
        if (name != m.name)
            continue;
        const char* const type = type_name(self);
        if (m.type[0] == '\0'                 ? std::strcmp(type, "set") != 0 && std::strcmp(type, "frozenset") != 0
            : std::strcmp(m.type, "b") == 0 ? !is_bytes_like(self)
                                            : std::strcmp(type, m.type) != 0)
            continue;
        const bool right = m.takes == Takes::Keywords ? npos >= m.lo && npos + nkw <= m.hi : nkw == 0 && npos >= m.lo && npos <= m.hi;
        if (!right) [[unlikely]]
            return type_error(method_args_text(m, type, name, npos, nkw)), false;
        return true;
    }
    return false;
}

void no_str_method(const Any& self, std::string_view name)
{
    return attribute_error(self, name);
}

Bound bound_of(const Any& a)
{
    if (a.is_none())
        return nullptr;
    if (!is_intlike(a))
        return type_error("slice indices must be integers or None or have an __index__ method"), nullptr;
    return Bound(int_val(a));   // (a big int: the end it is past)
}

std::int64_t index_sized(const Any& a, bool item)
{
    const Int v = int_val(a);
    if (v.is_small()) [[likely]]   // (the bounds below are big ints: made anew each time)
        return v.value();
    if (v > INT64_MAX || v < INT64_MIN)
        return raise_kind(item ? FaultKind::IndexError : FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer"), 0;
    return v.value();
}

bool str_call(const str& s, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, StrResult& r)
{
    static constexpr struct { const char* name; str (str::*f)() const; } texts[] = {
        {"upper", &str::upper}, {"lower", &str::lower}, {"title", &str::title}, {"capitalize", &str::capitalize},
        {"swapcase", &str::swapcase}, {"casefold", &str::casefold}};
    static constexpr struct { const char* name; bool (str::*f)() const; } tests[] = {
        {"isdigit", &str::isdigit_}, {"isdecimal", &str::isdecimal_}, {"isnumeric", &str::isnumeric_}, {"isalpha", &str::isalpha_},
        {"isalnum", &str::isalnum_}, {"isupper", &str::isupper_}, {"islower", &str::islower_}, {"istitle", &str::istitle_},
        {"isspace", &str::isspace_}, {"isprintable", &str::isprintable_}, {"isidentifier", &str::isidentifier_}, {"isascii", &str::isascii_}};
    for (const auto& t : texts)
        if (name == t.name) {
            r.value = of_str((s.*t.f)());
            return true;
        }
    for (const auto& t : tests)
        if (name == t.name) {
            r.value = Any::of_bool((s.*t.f)());
            return true;
        }
    if (name == "encode") {
        r.value = str_encode(s, args, npos, kw, nkw);
        return true;
    }
    const std::string shown(name);
    // argument i, or the one passed by the keyword k
    auto argument = [&](std::size_t i, std::string_view k) -> const Any* {
        if (i < npos)
            return &args[i];
        for (std::size_t j = 0; j < nkw; j++)
            if (kw[j] == k)
                return &args[npos + j];
        return nullptr;
    };
    auto keywords = [&](std::initializer_list<std::string_view> allowed) {   // (from position 0 on; false: pending)
        for (std::size_t j = 0; j < nkw; j++) {
            const auto at = std::find(allowed.begin(), allowed.end(), kw[j]);
            if (at == allowed.end())
                return type_error(shown + "() got an unexpected keyword argument '" + std::string(kw[j]) + "'"), false;
            const auto pos = static_cast<std::size_t>(at - allowed.begin());
            if (pos < npos)
                return type_error("argument for " + shown + "() given by name ('" + std::string(kw[j]) + "') and position (" + std::to_string(pos + 1) + ")"), false;
        }
        return true;
    };
    auto text_arg = [&](const Any& a, const char* what) {
        if (a.kind() != Kind::Str)
            return type_error(shown + "() argument" + what + " must be str, not " + (a.is_none() ? "None" : tp_name(a))), str();
        return str_of(a);
    };
    auto number = [&](const Any& a) {
        if (!is_intlike(a))
            return type_error(quoted(a) + " object cannot be interpreted as an integer"), Int(0);
        const Int v = int_val(a);
        if (v > INT64_MAX || v < INT64_MIN)
            return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C ssize_t"), Int(0);
        return v;
    };
    if (name == "strip" || name == "lstrip" || name == "rstrip") {
        const bool all = npos == 0 || args[0].is_none();
        if (!all && args[0].kind() != Kind::Str)
            return type_error(shown + " arg must be None or str"), true;
        const str c = all ? str() : str_of(args[0]);
        r.value = of_str(name == "strip" ? (all ? s.strip() : s.strip(c)) : name == "lstrip" ? (all ? s.lstrip() : s.lstrip(c))
                                                                                          : (all ? s.rstrip() : s.rstrip(c)));
        return true;
    }
    const bool starts = name == "startswith";
    if (name == "find" || name == "rfind" || name == "index" || name == "rindex" || name == "count" || starts || name == "endswith") {
        if ((starts || name == "endswith") && args[0].kind() != Kind::Str)
            return type_error(shown + " first arg must be str or a tuple of str, not " + tp_name(args[0])), true;
        const str part = text_arg(args[0], " 1");
        if (raised())
            return true;
        const Bound lo = npos > 1 ? bound_of(args[1]) : Bound(nullptr);
        if (raised())
            return true;
        const Bound hi = npos > 2 ? bound_of(args[2]) : Bound(nullptr);
        if (raised())
            return true;
        if (starts)
            r.value = Any::of_bool(s.startswith(part, lo, hi));
        else if (name == "endswith")
            r.value = Any::of_bool(s.endswith(part, lo, hi));
        else if (name == "count")
            r.value = Any::of_int(s.count(part, lo, hi));
        else {
            const Int at = name[0] == 'r' ? s.rfind(part, lo, hi) : s.find(part, lo, hi);
            if (raised())
                return true;
            if (at < 0 && name.ends_with("index"))
                return raise_kind(FaultKind::ValueError, "substring not found"), true;
            r.value = Any::of_int(at);
        }
        return true;
    }
    if (name == "center" || name == "ljust" || name == "rjust") {
        const Int width = number(args[0]);
        if (raised())
            return true;
        str fill(" ");
        if (npos > 1) {
            if (args[1].kind() != Kind::Str)
                return type_error(std::string("The fill character must be a unicode character, not ") + tp_name(args[1])), true;
            fill = str_of(args[1]);
            if (fill.size() != 1)
                return type_error("The fill character must be exactly one character long"), true;
        }
        r.value = of_str(name == "center" ? s.center(width, fill) : name == "ljust" ? s.ljust(width, fill) : s.rjust(width, fill));
        return true;
    }
    if (name == "zfill") {
        const Int width = number(args[0]);
        if (raised())
            return true;
        r.value = of_str(s.zfill(width));
        return true;
    }
    if (name == "removeprefix" || name == "removesuffix") {
        const str part = text_arg(args[0], "");
        if (raised())
            return true;
        r.value = of_str(name == "removeprefix" ? s.removeprefix(part) : s.removesuffix(part));
        return true;
    }
    if (name == "partition" || name == "rpartition") {
        if (args[0].kind() != Kind::Str)
            return type_error(std::string("must be str, not ") + tp_name(args[0])), true;
        const str part = str_of(args[0]);
        if (part.size() == 0)
            return raise_kind(FaultKind::ValueError, "empty separator"), true;
        const Int at = name == "partition" ? s.find(part) : s.rfind(part);
        r.shape = StrResult::Tuple;
        if (at < 0)
            r.parts = name == "partition" ? list<str>{s, str(""), str("")} : list<str>{str(""), str(""), s};
        else
            r.parts = list<str>{s.slice(nullptr, Bound(at), Int(1)), part, s.slice(Bound(at + part.size()), nullptr, Int(1))};
        return true;
    }
    if (name == "split" || name == "rsplit") {
        if (!keywords({"sep", "maxsplit"}))
            return true;
        const Any* sep = argument(0, "sep");
        const Any* most = argument(1, "maxsplit");
        if (sep != nullptr && !sep->is_none() && sep->kind() != Kind::Str)
            return type_error(std::string("must be str or None, not ") + tp_name(*sep)), true;
        const Int n = most == nullptr ? Int(-1) : number(*most);
        if (raised())
            return true;
        const bool right = name == "rsplit";
        r.shape = StrResult::List;
        if (sep == nullptr || sep->is_none())
            r.parts = s.split_whitespace(n, right);
        else if (right)
            r.parts = s.rsplit(str_of(*sep), n);
        else
            r.parts = s.split(str_of(*sep), n);
        return true;
    }
    if (name == "splitlines") {
        if (!keywords({"keepends"}))
            return true;
        const Any* keep = argument(0, "keepends");
        Any t = Any::of_bool(false);
        if (keep != nullptr && !unary(Op::Truth, *keep, t))
            return true;
        r.shape = StrResult::List;
        r.parts = s.splitlines(t.bool_value());
        return true;
    }
    if (name == "expandtabs") {
        if (!keywords({"tabsize"}))
            return true;
        const Any* tab = argument(0, "tabsize");
        // (a C int, as CPython reads it)
        if (tab != nullptr && is_intlike(*tab) && (int_val(*tab) > INT32_MAX || int_val(*tab) < INT32_MIN))
            return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int"), true;
        const Int size = tab == nullptr ? Int(8) : number(*tab);
        if (raised())
            return true;
        r.value = of_str(s.expandtabs(size));
        return true;
    }
    if (name == "replace") {
        for (std::size_t j = 0; j < nkw; j++)
            if (kw[j] != "count")
                return type_error(shown + "() got an unexpected keyword argument '" + std::string(kw[j]) + "'"), true;
        const str from = text_arg(args[0], " 1");
        if (raised())
            return true;
        const str to = text_arg(args[1], " 2");
        if (raised())
            return true;
        const Any* most = argument(2, "count");
        const Int times = most == nullptr ? Int(-1) : number(*most);
        if (raised())
            return true;
        r.value = of_str(most == nullptr ? s.replace(from, to) : s.replace(from, to, times));
        return true;
    }
    return false;
}

// -- numbers' built-ins: the same for every engine --

Any pow_mod_any(const Any& b, const Any& e, const Any& m)
{
    if (!known(b) || !known(e) || !known(m) || !is_num(b) || !is_num(e) || !is_num(m))
        return type_error("unsupported operand type(s) for ** or pow(): " + quoted(b) + ", " + quoted(e) + ", " + quoted(m)), Any();
    if (!is_intlike(b) || !is_intlike(e) || !is_intlike(m))
        return type_error("pow() 3rd argument not allowed unless all arguments are integers"), Any();
    return Any::of_int(snakehead::pow_mod(int_val(b), int_val(e), int_val(m)));
}

bool round_any(const Any& x, const Any& ndigits, Any& out)
{
    if (!is_num(x))
        return false;
    if (!ndigits.is_none() && !is_intlike(ndigits))
        return type_error(quoted(ndigits) + " object cannot be interpreted as an integer"), true;
    if (x.kind() == Kind::Float)
        out = ndigits.is_none() ? Any::of_int(round_float(x.float_value()))
                                : Any::of_float(round_float_digits(x.float_value(), int_val(ndigits)));
    else
        out = Any::of_int(ndigits.is_none() ? int_val(x) : round_int_digits(int_val(x), int_val(ndigits)));
    return true;
}

Any base_text(const Any& x, char base)
{
    if (!is_intlike(x))
        return type_error(quoted(x) + " object cannot be interpreted as an integer"), Any();
    const char spec[] = {'#', base, '\0'};
    return of_str(format_int(int_val(x), spec));
}

Any chr_any(const Any& x)
{
    if (!is_intlike(x))
        return type_error(quoted(x) + " object cannot be interpreted as an integer"), Any();
    const Int v = int_val(x);
    if (v < 0 || v > 0x10FFFF)
        return raise_kind(FaultKind::ValueError, "chr() arg not in range(0x110000)"), Any();
    return of_str(chr(v));
}

bool getitem(const Any& a, const Any& key, Any& out)
{
    if (a.kind() == Kind::Str) {
        if (!is_intlike(key))
            return type_error(std::string("string indices must be integers, not ") + quoted(key)), true;
        const Int at(index_sized(key, true));
        if (raised())
            return true;
        if (str c = unfilled<str>(); str_of(a).item(at, c))
            out = of_str(c);
        return true;
    }
    if (is_bytes_like(a)) {
        out = bytes_getitem(a, key);
        return true;
    }
    if (!known(a))
        return false;
    return not_subscriptable(a), true;
}

bool contains(const Any& a, const Any& x, bool& out)
{
    if (a.kind() == Kind::Str) {
        const str part = str_to_find(x);
        out = !raised() && str_of(a).contains(part);
        return true;
    }
    if (is_bytes_like(a)) {
        out = bytes_contains(a, x);
        return true;
    }
    if (!known(a))
        return false;
    return not_container(a), true;
}

void binary_error(Op op, const Any& a, const Any& b, bool inplace)
{
    const std::string symbol = inplace ? std::string(op == Op::Pow ? "**" : op_symbol(op)) + "=" : std::string(op_symbol(op));
    if (op == Op::Add && a.kind() == Kind::Str)
        return type_error(std::string("can only concatenate str (not \"") + tp_name(b) + "\") to str");
    if (op == Op::Add && is_bytes_like(a))
        return type_error(std::string("can't concat ") + tp_name(b) + " to " + tp_name(a));
    if (op == Op::Add && is_array(a))
        return type_error("can only append array (not \"" + tp_name(b) + "\") to array");
    if (op == Op::Mul && (is_array(a) || (is_array(b) && a.kind() != Kind::Str && !is_bytes_like(a))))
        return type_error("can't multiply sequence by non-int of type '" + tp_name(is_array(a) ? b : a) + "'");
    if (op == Op::Mul && is_array(b))
        return type_error("can't multiply sequence by non-int of type 'array.array'");
    if (op == Op::Mul && (is_bytes_like(a) || is_bytes_like(b)))
        return type_error(std::string("can't multiply sequence by non-int of type '") + tp_name(is_bytes_like(a) ? b : a) + "'");
    return type_error("unsupported operand type(s) for " + symbol + ": " + quoted(a) + " and " + quoted(b));
}

void unary_error(Op op, const Any& a)
{
    if (op == Op::Abs)
        return type_error(std::string("bad operand type for abs(): ") + quoted(a));
    return type_error(std::string("bad operand type for ") + op_symbol(op) + ": " + quoted(a));
}

namespace {
// dir() of CPython 3.14's built-in types: what every object has, then each type's own (" name name ... ")
constexpr std::string_view object_names =
     " __class__ __delattr__ __dir__ __doc__ __eq__ __format__ __ge__ __getattribute__ __getstate__ __gt__ "
     "__hash__ __init__ __init_subclass__ __le__ __lt__ __ne__ __new__ __reduce__ __reduce_ex__ __repr__ "
     "__setattr__ __sizeof__ __str__ __subclasshook__ ";
constexpr struct {
    const char* type;
    std::string_view names;
} type_names[] = {
    {"int",
     " __abs__ __add__ __and__ __bool__ __ceil__ __divmod__ __float__ __floor__ __floordiv__ __getnewargs__ "
     "__index__ __int__ __invert__ __lshift__ __mod__ __mul__ __neg__ __or__ __pos__ __pow__ __radd__ __rand__ "
     "__rdivmod__ __rfloordiv__ __rlshift__ __rmod__ __rmul__ __ror__ __round__ __rpow__ __rrshift__ __rshift__ "
     "__rsub__ __rtruediv__ __rxor__ __sub__ __truediv__ __trunc__ __xor__ as_integer_ratio bit_count bit_length "
     "conjugate denominator from_bytes imag is_integer numerator real to_bytes "},
    {"float",
     " __abs__ __add__ __bool__ __ceil__ __divmod__ __float__ __floor__ __floordiv__ __getformat__ __getnewargs__ "
     "__int__ __mod__ __mul__ __neg__ __pos__ __pow__ __radd__ __rdivmod__ __rfloordiv__ __rmod__ __rmul__ "
     "__round__ __rpow__ __rsub__ __rtruediv__ __sub__ __truediv__ __trunc__ as_integer_ratio conjugate "
     "from_number fromhex hex imag is_integer real "},
    {"str",
     " __add__ __contains__ __getitem__ __getnewargs__ __iter__ __len__ __mod__ __mul__ __rmod__ __rmul__ "
     "capitalize casefold center count encode endswith expandtabs find format format_map index isalnum isalpha "
     "isascii isdecimal isdigit isidentifier islower isnumeric isprintable isspace istitle isupper join ljust "
     "lower lstrip maketrans partition removeprefix removesuffix replace rfind rindex rjust rpartition rsplit "
     "rstrip split splitlines startswith strip swapcase title translate upper zfill "},
    {"list",
     " __add__ __class_getitem__ __contains__ __delitem__ __getitem__ __iadd__ __imul__ __iter__ __len__ __mul__ "
     "__reversed__ __rmul__ __setitem__ append clear copy count extend index insert pop remove reverse sort "},
    {"tuple",
     " __add__ __class_getitem__ __contains__ __getitem__ __getnewargs__ __iter__ __len__ __mul__ __rmul__ count "
     "index "},
    {"dict",
     " __class_getitem__ __contains__ __delitem__ __getitem__ __ior__ __iter__ __len__ __or__ __reversed__ __ror__"
     " __setitem__ clear copy fromkeys get items keys pop popitem setdefault update values "},
    {"set",
     " __and__ __class_getitem__ __contains__ __iand__ __ior__ __isub__ __iter__ __ixor__ __len__ __or__ __rand__ "
     "__ror__ __rsub__ __rxor__ __sub__ __xor__ add clear copy difference difference_update discard intersection "
     "intersection_update isdisjoint issubset issuperset pop remove symmetric_difference "
     "symmetric_difference_update union update "},
    {"frozenset",
     " __and__ __class_getitem__ __contains__ __iter__ __len__ __or__ __rand__ __ror__ __rsub__ __rxor__ __sub__ "
     "__xor__ copy difference intersection isdisjoint issubset issuperset symmetric_difference union "},
    {"bytes",
     " __add__ __bytes__ __buffer__ __contains__ __getitem__ __getnewargs__ __iter__ __len__ __mod__ __mul__ __rmod__ __rmul__ "
     "capitalize center count decode endswith expandtabs find fromhex hex index isalnum isalpha isascii isdigit islower "
     "isspace istitle isupper join ljust lower lstrip maketrans partition removeprefix removesuffix replace rfind rindex "
     "rjust rpartition rsplit rstrip split splitlines startswith strip swapcase title translate upper zfill "},
    {"bytearray",
     " __add__ __alloc__ __buffer__ __contains__ __delitem__ __getitem__ __iadd__ __imul__ __iter__ __len__ __mod__ __mul__ "
     "__release_buffer__ __rmod__ __rmul__ __setitem__ append capitalize center clear copy count decode endswith expandtabs "
     "extend find fromhex hex index insert isalnum isalpha isascii isdigit islower isspace istitle isupper join ljust lower "
     "lstrip maketrans partition pop remove removeprefix removesuffix replace resize reverse rfind rindex rjust rpartition "
     "rsplit rstrip split splitlines startswith strip swapcase title translate upper zfill "},
    {"array",
     " __add__ __buffer__ __class_getitem__ __contains__ __copy__ __deepcopy__ __delitem__ __getitem__ __iadd__ __imul__ __iter__ "
     "__len__ __mul__ __release_buffer__ __rmul__ __setitem__ append buffer_info byteswap clear count extend frombytes fromfile "
     "fromlist fromunicode index insert itemsize pop remove reverse tobytes tofile tolist tounicode typecode "},
    {"range",
     " __bool__ __contains__ __getitem__ __iter__ __len__ __reversed__ count index start step stop "},
    {"NoneType",
     " __bool__ "},
    {"generator",
     " __class_getitem__ __del__ __iter__ __name__ __next__ __qualname__ close gi_code gi_frame gi_running gi_suspended "
     "gi_yieldfrom send throw "},
    {"map",
     " __iter__ __next__ __setstate__ "},
    {"zip",
     " __iter__ __next__ __setstate__ "},
    {"enumerate",
     " __class_getitem__ __iter__ __next__ "},
    {"filter",
     " __iter__ __next__ "},
    {"iterator",   // (CPython's are a type for each container; those of some have __setstate__ too: listed_whole)
     " __iter__ __length_hint__ __next__ "},
    {"dict_keys",
     " __and__ __contains__ __iter__ __len__ __or__ __rand__ __reversed__ __ror__ __rsub__ __rxor__ __sub__ "
     "__xor__ isdisjoint mapping "},
    {"dict_values",
     " __iter__ __len__ __reversed__ mapping "},
    {"dict_items",
     " __and__ __contains__ __iter__ __len__ __or__ __rand__ __reversed__ __ror__ __rsub__ __rxor__ __sub__ "
     "__xor__ isdisjoint mapping "},
};
}  // namespace

bool builtin_attribute(const Any& a, std::string_view name)
{
    const std::string_view type = a.kind() == Kind::Bool ? "int" : type_name(a);
    const std::string word = " " + std::string(name) + " ";
    for (const auto& t : type_names)
        if (type == t.type)
            return object_names.find(word) != std::string_view::npos || t.names.find(word) != std::string_view::npos;
    if (name == "with_traceback" && a.object() != nullptr && !known(a) && is_instance(a.object(), &BaseException::descriptor))
        return true;
    return a.is_none() && object_names.find(word) != std::string_view::npos;
}

// Whether builtin_attribute knows all that a value of a's type has: what it does not name, a lacks
bool listed_whole(const Any& a, std::string_view name)
{
    const std::string_view type = type_name(a);
    return std::any_of(std::begin(type_names), std::end(type_names), [&](const auto& t) { return type == t.type; })
        && !(type == "iterator" && name == "__setstate__");
}

std::string builtin_names(std::string_view type)
{
    std::string names(object_names);
    for (const auto& t : type_names)
        if ((type == "bool" ? "int" : type) == t.type)
            names += t.names;
    return names;
}

bool special_attribute(const Whose& a, std::string_view name)
{
    if (!name.starts_with("__"))
        return false;
    const std::string word = " " + std::string(name) + " ";
    const auto in = [&](std::string_view names) { return names.find(word) != std::string_view::npos; };
    if (in(object_names) || (a.exception && in(" __cause__ __context__ __dict__ __setstate__ __suppress_context__ __traceback__ ")))
        return true;
    const std::string_view type = a.type;
    if (a.of_program)
        return in(" __firstlineno__ __module__ __static_attributes__ ") || (a.has_dict && in(" __dict__ __weakref__ "));
    if (type == "type")
        return in(" __annotate__ __annotations__ __base__ __bases__ __basicsize__ __call__ __dict__ __dictoffset__ __flags__ __instancecheck__ "
                  "__itemsize__ __module__ __mro__ __name__ __or__ __prepare__ __qualname__ __ror__ __subclasscheck__ __subclasses__ "
                  "__text_signature__ __type_params__ __weakrefoffset__ ")
            || in(builtin_names(a.class_name));
    if (type == "function")
        return in(" __annotate__ __annotations__ __builtins__ __call__ __closure__ __code__ __defaults__ __dict__ __get__ __globals__ "
                  "__kwdefaults__ __module__ __name__ __qualname__ __type_params__ ");
    if (type == "method")
        return in(" __call__ __func__ __get__ __module__ __name__ __qualname__ __self__ ");
    if (type == "builtin_function_or_method")
        return in(" __call__ __module__ __name__ __qualname__ __self__ __text_signature__ ");
    if (type == "generator")
        return in(" __class_getitem__ __del__ __iter__ __name__ __next__ __qualname__ ");
    if (type == "iterator")
        return in(" __iter__ __next__ ");
    return false;
}

#if defined(SNAKEHEAD_VM_LOADING)
#include "absent_names.inc"
#endif
void note_absent([[maybe_unused]] const Any& v, [[maybe_unused]] std::string_view name)
{
#if defined(SNAKEHEAD_VM_LOADING)
    if (!watching_lists || raised())
        return;
    const bool type = v.kind() == Kind::Type;
    if (v.is_none() || v.kind() == Kind::Bool || (!type && std::any_of(std::begin(type_names), std::end(type_names), [&](const auto& t) { return type_name(v) == std::string_view(t.type); })))
        return;   // (builtin_attribute knows all that it has)
    const Descriptor* const of = type ? v.type_value() : v.object() != nullptr ? v.type() : nullptr;
    const auto from = [&](std::string_view module) {
        for (const Descriptor* d = of; d != nullptr; d = d->base)
            if (d->module != nullptr && d->module == module)
                return true;
        return false;
    };
    const std::string word = " " + std::string(name) + " ";
    const auto in = [&](std::string_view names) { return names.find(word) != std::string_view::npos; };
    // (by rule, whatever CPython has: a wrong answer is worse than a refusal. The modules of dynamic code, stdlib/_dyn_*.py, ask for
    // these themselves, and an object has them by its own class alone)
    const bool asked = name == "__slots__" || (!type && (name == "__getitem__" || name == "__index__" || name == "__missing__"));
    const bool exception = of != nullptr && is_subtype(of, &BaseException::descriptor);
    if ((name.size() > 4 && name.starts_with("__") && name.ends_with("__") && !asked)
        || (type ? in(absent_type) || in(absent_enum_type) || (exception && in(absent_exception_type))
                 : in(absent_object) || in(absent_function) || in(absent_module) || (exception && in(absent_exception)) || ((from("_enum") || from("enum")) && in(absent_enum))))
        snakehead::loading::note_refused("the attribute '" + std::string(name) + "' of " + (type ? "a class" : "a '" + std::string(type_name(v)) + "'"));
#endif
}
void missing_attribute(const Any& a, std::string_view name, const char* more)
{
    note_absent(a, name);
    if (builtin_attribute(a, name))   // one CPython has: never its AttributeError
        return refusal("'" + std::string(name) + "' of a " + quoted(a) + " is not supported in dynamic code yet");
    return raise_built(FaultKind::AttributeError, [&] {
        return quoted(a) + " object has no attribute '" + std::string(name) + "'" + more;
    });
}
void attribute_error(const Any& a, std::string_view name) { missing_attribute(a, name, ""); }
// Whether the type is one of CPython's whose objects have no __dict__
bool of_built_in_type(std::string_view type)
{
    for (const std::string_view plain : {"NoneType", "int", "float", "bool", "str", "bytes", "bytearray", "array", "list", "tuple", "dict", "set", "frozenset", "range", "object"})
        if (type == plain)
            return true;
    return false;
}
// ... for a store: a value of a built-in type has no __dict__ to take it
void attribute_store_error(const Any& a, std::string_view name)
{
    const std::string_view type = type_name(a);
    if (of_built_in_type(type)) {
        const bool whole = a.kind() == Kind::Int || a.kind() == Kind::Bool;
        if (name == "real" || name == "imag" || name == "numerator" || name == "denominator")
            if (whole || (a.kind() == Kind::Float && name.size() == 4))
                return raise_built(FaultKind::AttributeError, [&] { return "attribute '" + std::string(name) + "' of '" + (whole ? "int" : "float") + "' objects is not writable"; });
        const bool data = a.kind() == Kind::Int || a.kind() == Kind::Bool || a.kind() == Kind::Float || type == "range" || is_array(a);   // (n.real and the like: other words)
        if (!data && has_builtin_method(type, name))
            return raise_built(FaultKind::AttributeError, [&] { return quoted(a) + " object attribute '" + std::string(name) + "' is read-only"; });
        return missing_attribute(a, name, " and no __dict__ for setting new attributes");
    }
    missing_attribute(a, name, "");
}

bool vars_unordered(std::string_view names, std::string_view name, bool gives)
{
    if (const auto dot = name.rfind('.'); dot != std::string_view::npos)
        name = name.substr(dot + 1);
    for (std::size_t at = 0; at < names.size();) {
        const std::size_t end = names.find(' ', at);
        const std::string_view one = names.substr(at, end - at);
        if (one == name || (gives && one.starts_with('+') && one.substr(1) == name))
            return true;
        at = end + 1;
    }
    return false;
}

void no_setter(const Any& a, std::string_view name)
{
    for (const Descriptor* d = a.type(); d != nullptr; d = d->base)   // (an Enum's member: stdlib/_enum.py)
        if (d->module != nullptr && d->module[0] == '_' && std::strcmp(d->module, "_enum") == 0)
            return raise_built(FaultKind::AttributeError, [&] { return "<enum 'Enum'> cannot set attribute '" + std::string(name) + "'"; });
    return raise_built(FaultKind::AttributeError, [&] {
        return "property '" + std::string(name) + "' of " + quoted(a) + " object has no setter";
    });
}

void property_set(Object*, const Any&) { fatal(Fatal::host_contract, "a property's set called"); }

void not_callable(const Any& a) { return type_error(quoted(a) + " object is not callable"); }
void not_subscriptable(const Any& a)
{
    if (a.kind() == Kind::Type)
        return type_error("type '" + type_attr_name(a.type_value()).text() + "' is not subscriptable");
    return type_error(quoted(a) + " object is not subscriptable");
}
void no_item_assignment(const Any& a) { return type_error(quoted(a) + " object does not support item assignment"); }
void no_slice(const Any& a, SliceUse use, bool keys)
{
    if (keys && quoted(a) == "'collections.deque'")
        return type_error("sequence index must be integer, not 'slice'");
    if (keys)
        return refusal("a slice of a " + quoted(a) + " object is not supported in dynamic code yet");
    if (use == SliceUse::Get)
        return not_subscriptable(a);
    if (use == SliceUse::Set)
        return no_item_assignment(a);
    return type_error(quoted(a) + " object does not support item deletion");
}
std::string uneven_text(const char* name, std::size_t at, bool shorter)
{
    return std::string(name) + "() argument " + std::to_string(at + 1) + " is " + (shorter ? "shorter" : "longer") + " than argument"
           + (at == 1 ? " 1" : "s 1-" + std::to_string(at));
}

void not_iterable(const Any& a, const char* text)
{
    if (text == nullptr)
        return type_error(quoted(a) + " object is not iterable");
    return type_error(std::string_view(text).ends_with(' ') ? text + std::string(tp_name(a)) : std::string(text));
}
void not_container(const Any& a) { return type_error("argument of type " + quoted(a) + " is not a container or iterable"); }


// -- the C++ path's engine ------------------------------------------------------------------
// Dynamic code compiled to C++ (docs/design/microcontroller.md 9.8): snakehead::dyn::eval runs
// each operation on Anys, as runtime/vm/dynamic.inc runs it on the VM's words. Its own values:
// list[Any] and dict[str, Any] (the runtime's), tuples (tuple_type over a list of Anys), and
// below, dicts of any key, sets in CPython's order, dict views, ranges and iterators.

namespace {

// (CPython's hashes: snakehead/core/hash.hpp)

// What the program sees of a hash is what its sets use too: an object's __hash__ may be another value's
std::int64_t seen(std::int64_t h) { return detail::hash_seen_word(snk_hash_fix(h)); }

// -- the objects --

// A set of dynamic code: CPython's open-addressed table (Objects/setobject.c), so that it
// iterates and prints in CPython's order (a str hashes as
// under CPython with the same seed: hash_str).
// (24 bytes: a new set's table of 8 is an object of the collector's small sizes. A slot with no element holds None and a
// hash that None has not)
struct SetSlot {
    Any key;
    std::int64_t hash = 0;
    bool live() const { return !key.is_none() || hash == detail::hash_of_none; }
    bool empty() const { return key.is_none() && hash == 0; }
    bool dummy() const { return key.is_none() && hash == -1; }
};
struct SetObj : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::HeapVec<SetSlot> table;
    std::int64_t fill = 0, used = 0;
    std::uint64_t mask = 0, finger = 0;
    std::uint32_t tables = 0;   // counts the tables made, for a search that an __eq__ interrupts
    Object* now = nullptr;      // the TypedTable that it became when typed code took it (become): on_set asks
    // (written by one thread, beside others that ask: as detail::Successor's)
    std::atomic<Object*>& word() const { return reinterpret_cast<std::atomic<Object*>&>(const_cast<Object*&>(now)); }
    TypedTable* gone_to() const { return static_cast<TypedTable*>(word().load(std::memory_order_acquire)); }
    // of a frozenset: whether its elements are ints of 0 to 63 alone (1; -1: not; 0: not looked at yet), and which (few_ints)
    std::int8_t few = 0;
    std::uint64_t which = 0;
    void trace_fields(Tracer& t) const
    {
        t.edge(now);
        for (const SetSlot& s : table)
            if (s.live())
                trace(t, s.key);
        table.trace_buffer(t);   // (last: HeapVec::trace_buffer)
    }
};
const GcType SetObj::gc_type = heap_type<SetObj>();
const Descriptor SetObj::descriptor = detail::runtime_descriptor<SetObj>("set", Kind::Set);

// keys(), values(), items(): the dict, read as it is now
template <int K>
struct ViewObj : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any dict;
    void trace_fields(Tracer& t) const { trace(t, dict); }
};
template <int K>
const GcType ViewObj<K>::gc_type = heap_type<ViewObj<K>>();
template <int K>
const Descriptor ViewObj<K>::descriptor =
    detail::runtime_descriptor<ViewObj<K>>(K == 0 ? "dict_keys" : K == 1 ? "dict_values" : "dict_items");

struct RangeObj : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::int64_t start = 0, stop = 0, step = 1;
    void trace_fields(Tracer&) const {}
};
const GcType RangeObj::gc_type = heap_type<RangeObj>();
const Descriptor RangeObj::descriptor = detail::runtime_descriptor<RangeObj>("range");

// The iterators of dynamic code (dynamic.hpp's DynIterator), each a step at a time: a list's or a
// tuple's items read live (a list appended to is read to its current end), or a list of values
// taken when it was made (a str's, reversed()); a range's; a dict's or a set's; enumerate() and
// zip() over other iterators.
template <class T>
constexpr Descriptor iter_descriptor(const char* name)
{
    return Descriptor{name, nullptr, &T::gc_type, "builtins", 0, Kind::Class, DescFlags::dyn_iterator, object_offset_of<T>};
}

bool next_of(const Any& it, Any& out);

struct SeqIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any items;   // a list or a tuple (a list of Anys); None once it ended (a list appended to stays ended)
    std::int64_t index = 0;
    bool back = false;   // reversed(): from index down to 0
    Any source;   // the dict or the set whose values items are, and its size then
    std::int64_t size = 0;
    bool next(Any& out) override
    {
        const Any from = load(items);   // (load, store: another thread may step it too)
        if (from.is_none())
            return false;
        const std::int64_t at = load(index);
        if (at >= 0 && source.is_none() && (from.type() == &ListObject<Any>::descriptor || from.type() == &tuple_type)) [[likely]]
            if (const std::optional<Any> v = list<Any>::of_object(static_cast<ListObject<Any>*>(from.object_unchecked())).at_now(at)) [[likely]] {
                out = *v;
                store(index, at + (back ? -1 : 1));
                return true;
            }
        if (!source.is_none())
            check_size();
        else if (from.type() == &ListObject<Any>::descriptor && is_lent(from.object()))
            check_kept(from.object());
        if (raised())
            return false;
        const std::int64_t i = load(index);
        if (bool there = false; typed_item(from, i, out, there)) {
            if (!there) {
                store(items, Any());
                return false;
            }
            store(index, i + (back ? -1 : 1));
            return true;
        }
        if (is_array(from)) {   // (read as it is now)
            if (!array_read(from, i, out)) {
                store(items, Any());
                return false;
            }
            store(index, i + (back ? -1 : 1));
            return true;
        }
        if (is_bytes_like(from)) {   // (read as it is now)
            const std::string_view b = byte_view(from);
            if (i < 0 || i >= static_cast<std::int64_t>(b.size())) {
                store(items, Any());
                return false;
            }
            out = Any::of_int(static_cast<std::int64_t>(static_cast<unsigned char>(b[static_cast<std::size_t>(i)])));
            store(index, i + (back ? -1 : 1));
            return true;
        }
        const std::optional<Any> v = i < 0 ? std::nullopt : items_given(from).at_now(static_cast<std::size_t>(i));
        if (!v) {
            store(items, Any());
            return false;
        }
        out = *v;
        store(index, i + (back ? -1 : 1));
        return true;
    }
    void check_size();
    void trace_fields(Tracer& t) const
    {
        trace(t, items);
        trace(t, source);
    }
};
const GcType SeqIter::gc_type = heap_type<SeqIter>();
const Descriptor SeqIter::descriptor = iter_descriptor<SeqIter>("iterator");

struct RangeIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::int64_t cur = 0, step = 1;
    std::uint64_t left = 0;
    bool next(Any& out) override
    {
        const Locked hold(this);
        if (left == 0)
            return false;
        out = Any::of_int(cur);
        cur = range_at(cur, step, 1);   // (past the last value it may wrap: not read)
        left--;
        return true;
    }
    void trace_fields(Tracer&) const {}
};
const GcType RangeIter::gc_type = heap_type<RangeIter>();
const Descriptor RangeIter::descriptor = iter_descriptor<RangeIter>("range_iterator");

// A dict or one of its views, or a set, by position in its table, as CPython's iterators walk
// them: RuntimeError where its size changed (dict_iter_next, set_iter_next below).
struct TableIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any over;                // the dict or the set; None once it ended
    int mode = 0;            // of a dict: 0 the keys, 1 the values, 2 the items
    bool back = false;       // reversed(): from the entry index down to the first
    bool typed = false;      // `index` is a place of the TypedTable's
    // what `over` was when the walk began, asked once: the step looks at the table of that form as long as it has the size it
    // had then. One that typed code took meanwhile (become, take_strs) left it empty
    enum Form : std::uint8_t { Any_form, Own_dict, Own_set } form = Any_form;
    std::int64_t index = 0, used = 0, left = 0;
    bool next(Any& out) override { return next_into(out, nullptr); }
    // the same; of a dict's items `pair`, where one is given, has them from then on and is what it gives (a loop that takes each apart at once)
    bool next_into(Any& out, const Any* pair);
    void trace_fields(Tracer& t) const { trace(t, over); }
};
const GcType TableIter::gc_type = heap_type<TableIter>();
const Descriptor TableIter::descriptor = iter_descriptor<TableIter>("iterator");

struct EnumIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any it;
    Any n;   // the next count: an int of any size
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const
    {
        trace(t, it);
        trace(t, n);
    }
};
const GcType EnumIter::gc_type = heap_type<EnumIter>();
const Descriptor EnumIter::descriptor = iter_descriptor<EnumIter>("enumerate");

struct ZipIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any its;   // a list of iterators
    bool strict = false;
    // zip(a, b) of lists or tuples: the two (None once one ended), and the place in both, with no iterators
    Any a, b;
    std::int64_t at = 0;
    bool next(Any& out) override;
    bool next_pair(Any& out);
    void trace_fields(Tracer& t) const { trace(t, its); trace(t, a); trace(t, b); }
};
const GcType ZipIter::gc_type = heap_type<ZipIter>();
const Descriptor ZipIter::descriptor = iter_descriptor<ZipIter>("zip");

// map(f, a, b...) and filter(f, a) (f None: the true values)
struct MapIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any f, its;   // a list of iterators
    bool strict = false;
    Object* stop = nullptr;   // the args of f's StopIteration in the last step
    bool next(Any& out) override;
    Object* stop_args() override { return stop; }
    void trace_fields(Tracer& t) const { trace(t, f); trace(t, its); t.edge(stop); }
};
const GcType MapIter::gc_type = heap_type<MapIter>();
const Descriptor MapIter::descriptor = iter_descriptor<MapIter>("map");

// itertools' starmap(f, xs), chain(*xs) and zip_longest(*xs, fillvalue=v) (stdlib/_dyn_itertools.py)
struct StarIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any f, it;
    Object* stop = nullptr;   // as MapIter's
    bool next(Any& out) override;
    Object* stop_args() override { return stop; }
    void trace_fields(Tracer& t) const { trace(t, f); trace(t, it); t.edge(stop); }
};
const GcType StarIter::gc_type = heap_type<StarIter>();
const Descriptor StarIter::descriptor = iter_descriptor<StarIter>("starmap");

struct ChainIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any its, now;   // the iterator over the iterables, and that of the one under way (None: between two)
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const { trace(t, its); trace(t, now); }
};
const GcType ChainIter::gc_type = heap_type<ChainIter>();
const Descriptor ChainIter::descriptor = iter_descriptor<ChainIter>("chain");

struct LongestIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any its, fill;   // a list of iterators, None in the place of one that ended
    std::int64_t left = 0;   // how many have not
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const { trace(t, its); trace(t, fill); }
};
const GcType LongestIter::gc_type = heap_type<LongestIter>();
const Descriptor LongestIter::descriptor = iter_descriptor<LongestIter>("zip_longest");

struct FilterIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any f, it;
    Object* stop = nullptr;   // as MapIter's
    bool next(Any& out) override;
    Object* stop_args() override { return stop; }
    void trace_fields(Tracer& t) const { trace(t, f); trace(t, it); t.edge(stop); }
};
const GcType FilterIter::gc_type = heap_type<FilterIter>();
const Descriptor FilterIter::descriptor = iter_descriptor<FilterIter>("filter");

// an object's __getitem__(0), (1)... up to its IndexError or StopIteration (CPython's sequence iterator)
struct GetItemIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any seq;
    std::int64_t index = 0;   // -1 once it ended
    bool back = false;        // reversed(): from index down to 0
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const { trace(t, seq); }
};
const GcType GetItemIter::gc_type = heap_type<GetItemIter>();
const Descriptor GetItemIter::descriptor = iter_descriptor<GetItemIter>("iterator");

// an object with a __next__ of its own, for a loop over it
struct NextIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any it;
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const { trace(t, it); }
};
const GcType NextIter::gc_type = heap_type<NextIter>();
const Descriptor NextIter::descriptor = iter_descriptor<NextIter>("iterator");

// iter(f, sentinel)
struct CallIter final : DynIterator {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any f, sentinel;
    bool done = false;
    bool next(Any& out) override;
    void trace_fields(Tracer& t) const
    {
        trace(t, f);
        trace(t, sentinel);
    }
};
const GcType CallIter::gc_type = heap_type<CallIter>();
const Descriptor CallIter::descriptor = iter_descriptor<CallIter>("callable_iterator");

// -- what an Any holds --

const Descriptor* list_desc() { return &ListObject<Any>::descriptor; }
bool is_list(const Any& a) { return a.type() == list_desc() || a.type() == &FieldList::descriptor; }
// ... a list of Anys that no typed code took
bool is_own_list(const Any& a) { return a.type() == list_desc() && !has_gone(a.object_unchecked()); }
bool is_field_list(const Any& a) { return typed_now(a) != nullptr; }   // (asked once in an operation: another thread may make it one, or end it)
// an object of a NamedTuple class: its class's table (below), null for any other value
const ClassTable* namedtuple_table(const Any& a);
list<Any> namedtuple_items(const Any& a, const ClassTable* t);
bool is_plain_tuple(const Any& a) { return a.type() == &tuple_type; }
bool is_tuple(const Any& a) { return is_plain_tuple(a) || namedtuple_table(a) != nullptr; }
bool is_seq(const Any& a) { return is_list(a) || is_tuple(a); }
// a dict of dynamic code that typed code took: the dict[str, Any] (take_strs) or the TypedTable (become) that it is now
Object* successor_of(const Any& a);
bool is_dict(const Any& a);
// a frozenset: a set's object under another descriptor, so that its box tells it
const Descriptor frozenset_desc = detail::runtime_descriptor<SetObj>("frozenset");
bool is_frozenset(const Any& a) { return a.type() == &frozenset_desc || a.type() == &TypedTable::frozenset_type; }
bool is_set(const Any& a) { return a.type() == &SetObj::descriptor || is_frozenset(a) || a.type() == &TypedTable::set_type; }
// The table of a set, in either form that it has: f(SetObj*), a set of dynamic code's own, or f(TypedTable*), one that typed code
// holds. This is the one way to it: what does not say what it does with both does not compile.
template <class F>
SNK_AT_ONCE decltype(auto) on_set(const Any& a, F&& f)
{
    if (a.type() == &TypedTable::set_type || a.type() == &TypedTable::frozenset_type) [[unlikely]]
        return f(static_cast<TypedTable*>(a.object()));
    auto* const own = static_cast<SetObj*>(a.object());
    if (TypedTable* const now = own->gone_to(); now != nullptr) [[unlikely]]
        return f(now);
    return f(own);
}
template <class... Fs>
struct either : Fs... {
    using Fs::operator()...;
};
template <class... Fs>
either(Fs...) -> either<Fs...>;
SetObj* set_read(const Any& a);    // to read all of it: a typed one's as a set of dynamic code's, as it is now
// ... to change it, where dynamic code alone holds it; else null
inline SetObj* set_write(const Any& a)
{
    return on_set(a, either{[](SetObj* s) { return s; }, [](TypedTable*) { return static_cast<SetObj*>(nullptr); }});
}
std::int64_t set_size(const Any& a);
bool is_range(const Any& a) { return a.type() == &RangeObj::descriptor; }
bool is_iter(const Any& a) { return a.object() != nullptr && (a.type()->flags & DescFlags::dyn_iterator) != 0; }
bool is_func(const Any& a) { return a.object() != nullptr && (a.type()->flags & DescFlags::dyn_function) != 0; }
int view_kind(const Any& a)
{
    return a.type() == &ViewObj<0>::descriptor ? 0 : a.type() == &ViewObj<1>::descriptor ? 1 : a.type() == &ViewObj<2>::descriptor ? 2 : -1;
}
// The list of Anys that a is, itself or by what it was: to change it, or to read all of it. (Where typed code takes it meanwhile the
// operations of list<Any> see to that: Went: own_items, dynamic.hpp)
// a list's or a tuple's items (a tuple's object is a list of Anys; a NamedTuple's fields, a new list); of a
// typed list, those it has now
list<Any> list_of(const Any& a)
{
    if (a.type() == &FieldList::descriptor || (a.type() == list_desc() && has_gone(a.object_unchecked()))) [[unlikely]]
        return is_field_list(a) ? field_list_items(a) : own_items(a);
    if (const ClassTable* t = namedtuple_table(a))
        return namedtuple_items(a, t);
    return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
}
std::int64_t seq_size(const Any& a)
{
    if (std::int64_t n = 0; typed_size(a, n))
        return n;
    return list_of(a).size().value();
}
bool is_index(const Any& a) { return a.type() == &int_type && a.int_value().is_small(); }
// -- a list that typed code has, or had --
//
// The changes of a typed list by dynamic code. What goes in is asked first (taken_by). Then the change is counted in, where other threads
// have the list (ChangingTyped), so that nobody makes it a list of Anys meanwhile: one made of a typed list that had such a change
// behind it would not have that.
bool just_item(const FieldList* f, const Any& x)
{
    return f->kind == &list_kind<false, Int> ? x.type() == &int_type : f->kind == &list_kind<false, double> ? x.type() == &float_type
        : f->kind == &list_kind<false, bool> ? x.type() == &bool_type : f->kind == &list_kind<false, str> ? x.type() == &StrObject::descriptor
        : f->kind->just_one == nullptr || f->kind->just_one(x);
}
enum class Goes_in { yes, again, no };   // (again: the list is one of Anys by now; no: with the TypeError)
Goes_in taken_by(const Any& a, const FieldList* f, const Any& x)
{
    if (f->loose() && !just_item(f, x) && loosen(a))
        return Goes_in::again;
    if (f->kind->fits == nullptr)
        return refuse_field_list("a change"), Goes_in::no;
    if (!changing_typed(f->of))
        return Goes_in::no;
    if (f->kind->fits(x) && !raised())
        return Goes_in::yes;
    if (!raised())
        type_error(std::string("a ") + f->text + " takes no " + type_name(x) + " (typed code holds the list, whose hint gives its items' type)");
    return Goes_in::no;
}
Goes_in all_taken_by(const Any& a, const FieldList* f, const list<Any>& xs)
{
    for (const Any& x : xs)
        if (const Goes_in t = taken_by(a, f, x); t != Goes_in::yes)
            return t;
    return f->kind->fits == nullptr ? (refuse_field_list("a change"), Goes_in::no) : changing_typed(f->of) ? Goes_in::yes : Goes_in::no;
}
// Items [lo, hi) of the typed list f go out of it, by dynamic code: their kinds are known from then on (Kinds). Those of an int, a float, a bool or a str
// at the first time that one does, as all of its items are of it
void note_out(FieldList* f, Bound lo, Bound hi, Int step)
{
    if (!f->dynamic || (f->state.load(std::memory_order_relaxed) & FieldList::kept) != 0)
        return;
    const Kinds* const was = f->left.load(std::memory_order_relaxed);
    const std::uint32_t basic = f->kind == &list_kind<false, Int> ? Kinds::Int : f->kind == &list_kind<false, double> ? Kinds::Float
        : f->kind == &list_kind<false, bool> ? Kinds::Bool : f->kind == &list_kind<false, str> ? Kinds::Str : 0;
    if (basic != 0 && ((was != nullptr && (was->basics & basic) != 0) || f->kind->size(f->of) == 0))
        return;
    const Kinds* now = was;
    if (basic != 0)
        now = kinds_with(was, basic);
    else if (const Any part = f->kind->slice(f->of, lo, hi, step); !raised())
        for (const Any& x : unbox_list(part))
            now = kinds_with_value(now, x);
    // (another thread's, in between: both)
    for (const Kinds* before = was; now != before && !f->left.compare_exchange_weak(before, now, std::memory_order_relaxed, std::memory_order_relaxed);)
        now = before == nullptr ? now : kinds_with_all(now, before);
}
void note_out(FieldList* f, std::int64_t i) { note_out(f, Bound(Int(i)), i == -1 ? Bound(nullptr) : Bound(Int(i + 1)), Int(1)); }
// op(f) of the typed list that a is now, which takes `xs`; false: it is a list of Anys, for which the caller does it. (With its error pending: true)
template <class Ask, class Op>
bool on_typed(const Any& a, Ask ask, Op op)
{
    for (int tries = 0;; tries++) {
        FieldList* const f = typed_now(a);
        if (f == nullptr)
            return false;
        const Goes_in t = ask(f);
        if (t == Goes_in::no)
            return true;
        if (t == Goes_in::again)
            continue;
        if (const ChangingTyped now(f); now.in())
            return op(f), true;
        wait_a_little(tries);
    }
}
bool typed_append(const Any& a, const Any& x)
{
    return on_typed(a, [&](const FieldList* f) { return taken_by(a, f, x); }, [&](FieldList* f) { f->kind->append(f->of, x); });
}
bool typed_store(const Any& a, std::int64_t i, const Any& x)
{
    return on_typed(a, [&](const FieldList* f) { return taken_by(a, f, x); }, [&](FieldList* f) {
        note_out(f, i);
        f->kind->set(f->of, static_cast<std::size_t>(i), x);
    });
}
// xs in place of a slice of it
bool typed_splice(const Any& a, Bound lo, Bound hi, Int step, const list<Any>& xs)
{
    return on_typed(a, [&](const FieldList* f) { return all_taken_by(a, f, xs); }, [&](FieldList* f) {
        note_out(f, lo, hi, step);
        f->kind->splice(f->of, lo, hi, step, xs);
    });
}
constexpr auto any_item = [](const FieldList* f) { return changing_typed(f->of) ? Goes_in::yes : Goes_in::no; };
bool typed_erase(const Any& a, Bound lo, Bound hi, Int step)
{
    return on_typed(a, any_item, [&](FieldList* f) {
        note_out(f, lo, hi, step);
        f->kind->erase(f->of, lo, hi, step);
    });
}
bool typed_pull(const Any& a, std::int64_t at, Any* out, bool& there)
{
    return on_typed(a, any_item, [&](FieldList* f) {
        note_out(f, at);
        if (f->kind->take != nullptr) {
            there = f->kind->take(f->of, at, out);
            return;
        }
        const std::int64_t i = at < 0 ? at + static_cast<std::int64_t>(f->kind->size(f->of)) : at;
        Any was;
        there = i >= 0 && f->kind->read(f->of, static_cast<std::size_t>(i), was);
        if (there)
            f->kind->erase(f->of, Bound(Int(i)), Bound(Int(i + 1)), Int(1));
        if (there && out != nullptr)
            *out = was;
    });
}
// `now` in place of all items, where those are still `was`; `same`: whether they were
bool typed_exchange(const Any& a, const list<Any>& was, const list<Any>& now, bool& same)
{
    return on_typed(a, [&](const FieldList* f) { return all_taken_by(a, f, now); }, [&](FieldList* f) {
        note_out(f, nullptr, nullptr, Int(1));
        if (f->kind->exchange != nullptr)
            same = f->kind->exchange(f->of, was, now);
        else
            f->kind->splice(f->of, nullptr, nullptr, Int(1), now), same = true;
    });
}
// A change of a whole typed list, by f of a list of Anys with its items, which go back into it. (Another thread's change meanwhile: f
// again; `once`, where f runs code of the program's: the ValueError of a sort)
template <class F>
Any change_typed(const Any& a, F&& f, bool once = false)
{
    for (;;) {
        const list<Any> was = list_of(a).copy(), items = was.copy();
        const Any r = f(box(items));
        if (raised())
            return r;
        bool same = true;
        if (!typed_exchange(a, was, items, same)) {   // (a list of Anys by now)
            if (own_items(a).replace_slice_if([&](const auto& xs) { return static_cast<std::int64_t>(xs.size()) == was.size().value() && just_same_items(was, xs.begin()); }, nullptr, nullptr, 1, items))
                return r;
            same = false;
        }
        if (raised() || same)
            return r;
        if (once)
            return raise_kind(FaultKind::ValueError, "list modified during sort"), Any();
    }
}
const Object* table_identity(const Any& a);   // of a dict or a set
RangeObj* range_obj(const Any& a) { return static_cast<RangeObj*>(a.object()); }
DynIterator* dyn_iter(const Any& a) { return static_cast<DynIterator*>(a.object()); }
FuncObj* func_obj(const Any& a) { return static_cast<FuncObj*>(a.object()); }
// The object that `is` compares: v's own, a function's closure
// (of a typed field's list, the list it was read from)
const Object* identity(const Any& v)
{
    if (is_list(v)) {
        // (the list itself, a typed one or not: it is the same object all its life. Else the typed list that it stands for)
        if (v.type() == list_desc())
            if (const FieldList* const f = typed_now(v); f == nullptr || f->dynamic)
                return v.object();
        return list_behind(v.type() == &FieldList::descriptor ? static_cast<const FieldList*>(v.object())->of : typed_now(v)->of);
    }
    return is_func(v) ? func_obj(v)->closure(func_obj(v))
           : v.kind() == Kind::Dict || v.kind() == Kind::Set ? table_identity(v) : v.object();
}
Any view_dict(const Any& a) { return static_cast<ViewObj<0>*>(a.object())->dict; }

Any list_any(const list<Any>& l) { return box(l); }
Any tuple_any(const list<Any>& l) { return Any::of_object(&tuple_type, l.object()); }

void not_yet(std::string what)
{
    return refusal(std::move(what) + " does not run on the C++ path yet (snakehead run runs it, on the VM)");
}


// a == b. False with an exception pending where a class's __eq__ raised or the values nest too
// deeply: a caller that goes on after a false tests raised() first.
bool equal(const Any& a, const Any& b);
bool item_equal(const Any& a, const Any& b);
std::uint64_t range_len(const RangeObj* r);

// Whether a walk of nested values (==, <, hash, repr) must end here, RecursionError pending: the
// native stack is nearly used up. The depth counts nothing in it, as in CPython's.
bool nested_too_deep()
{
    if (!stack_short(ctx())) [[likely]]
        return false;
    if (!raised())
        raise_recursion();
    return true;
}
// Where the stack cannot be read, each level counts as a call: false past the limit, RecursionError
// pending, and the walk ends
#if defined(__EMSCRIPTEN__)
using nested_count = recursion_guard;
#else
struct nested_count {
    explicit constexpr operator bool() const { return true; }
};
#endif

// The frames of this file's largest functions, on WebAssembly: 3 to 7 KB of the JavaScript stack each in the dev profile, where
// the recursion limit reckons with 2.5 KB an activation (errors.hpp, default_depth_limit). So such a frame counts as `n`
// activations more, and a recursion through it ends in RecursionError, not in V8's RangeError. Elsewhere the stack is measured.
#if defined(__EMSCRIPTEN__)
class LargeFrame {
public:
    explicit LargeFrame(std::int32_t n) : c_(ctx()), in_(n == 0 || c_.depth_left >= n), n_(in_ ? n : 0)
    {
        c_.depth_left -= n_;
        if (!in_) [[unlikely]]
            raise_recursion();
    }
    ~LargeFrame() { c_.depth_left += n_; }
    LargeFrame(const LargeFrame&) = delete;
    LargeFrame& operator=(const LargeFrame&) = delete;
    bool in() const { return in_; }

private:
    Context& c_;
    bool in_;
    std::int32_t n_;
};
#else
struct LargeFrame {
    explicit LargeFrame(std::int32_t) {}
    static constexpr bool in() { return true; }
};
#endif

// -- the classes of dynamic code (dynamic.hpp's ClassTable) --

// the tables register_class filed, before main() runs: one for each plain class of a program with
// dynamic code. Found by the class's descriptor: open addressing, at most half full.
const ClassTable** class_tables = nullptr;
std::size_t class_table_slots = 0;   // a power of two, or 0
std::size_t nclass_tables = 0;

// the slot of the table of class d, or the empty one it would be in
const ClassTable*& class_table_slot(const Descriptor* d)
{
    const auto p = reinterpret_cast<std::uintptr_t>(d);
    std::size_t i = (p >> 4) ^ (p >> 12);   // (descriptors lie side by side)
    for (;; i++)
        if (const ClassTable*& s = class_tables[i & (class_table_slots - 1)]; s == nullptr || s->type == d)
            return s;
}

// an argument left out (its parameter's default is taken): no value a script makes
const Descriptor missing_desc{"<missing>", nullptr, nullptr, nullptr, 0, Kind::Class, 0, 0};

const ClassTable* table_of(const Descriptor* d)
{
    return nclass_tables == 0 ? nullptr : class_table_slot(d);
}

// whether v is an object of a class of dynamic code (its class or a base has a table)
bool has_table(const Descriptor* type)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (table_of(d) != nullptr)
            return true;
    return false;
}
bool has_table(const Any& v) { return v.object() != nullptr && !known(v) && has_table(v.type()); }

// v's field `name`, from its class up
const Field* find_field(const Descriptor* type, std::string_view name);
const Field* find_field(const Any& v, std::string_view name) { return find_field(v.type(), name); }
const Field* find_field(const Descriptor* type, std::string_view name)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d))
            for (std::uint16_t i = 0; i < t->nfields; i++)
                if (name == t->fields[i].name)
                    return &t->fields[i];
    return nullptr;
}

Any field_get(const Field* f, Object* o) { return f->slot != nullptr ? load(*f->slot(o)) : f->get(o); }
void field_set(const Field* f, Object* o, const Any& v)
{
    if (f->slot != nullptr)
        store(*f->slot(o), stored<Any>(o, v));
    else
        f->set(o, v);
}

// where v keeps the attributes set after __init__, or null
bool has_no_dict(const Descriptor* type)
{
    const ClassTable* t = table_of(type);
    return t != nullptr && (t->generated & no_dict) != 0;
}
Any* extras_of(const Any& v)
{
    if (has_no_dict(v.type()))   // (its base may keep them for another class below it)
        return nullptr;
    for (const Descriptor* d = v.type(); d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && t->extras != nullptr)
            return t->extras(v.object());
    return nullptr;
}

// the method or class attribute `name` of v's class or of the first base that has it, as
// CPython's MRO finds it (a subclass's attribute hides its base's method)
struct ClassMember {
    const ClassTable* table = nullptr;
    const Method* method = nullptr;
    const Field* attr = nullptr;
};
// Whether a class attribute has not been given its value yet (Dynamic.class_attrs): the class above is asked
bool not_given(const Field& attr) { return attr.global != nullptr && snakehead::load_global(*attr.global).type() == &unbound_desc; }

// (passed: whether one was passed over, so that the answer may be another later)
ClassMember find_member(const Descriptor* type, std::string_view name, bool* passed = nullptr)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base) {
        const ClassTable* t = table_of(d);
        if (t == nullptr)
            continue;
        for (std::uint16_t i = 0; i < t->nmethods; i++)
            if (name == t->methods[i].name)
                return {t, &t->methods[i], nullptr};
        for (std::uint16_t i = 0; i < t->nattrs; i++)
            if (name == t->attrs[i].name) {
                if (!not_given(t->attrs[i]))
                    return {t, nullptr, &t->attrs[i]};
                if (passed != nullptr)
                    *passed = true;
            }
    }
    return {};
}

ClassMember find_member(const Any& v, std::string_view name) { return find_member(v.type(), name); }

// the value of an attribute an extras dict holds, or null
std::optional<Any> extra_attr(const Any& v, std::string_view name)
{
#if defined(SNAKEHEAD_VM_BORDER)
    if (border::hooks.get != nullptr)
        if (Any x; border::hooks.get(v, name, x))
            return x;
#endif
    const Any* slot = extras_of(v);
    const Any x = slot == nullptr ? Any() : load(*slot);
    if (x.is_none())
        return std::nullopt;
    return dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(x.object())).found(str(name));
}

// a method of a built-in type's value: what xs.append gives
struct NativeBound : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any self, name;
    enum Quick : std::uint8_t { ByName, Append, Pop, Insert, Next } quick = ByName;   // of a list, and an iterator's __next__: what loops call by a name of their own
    void trace_fields(Tracer& t) const { trace(t, self); trace(t, name); }
};
const GcType NativeBound::gc_type = heap_type<NativeBound>();
const Descriptor NativeBound::descriptor = [] {
    Descriptor d = detail::runtime_descriptor<NativeBound>("builtin_function_or_method");
    d.flags |= DescFlags::read_again;
    return d;
}();

bool is_native_bound(const Any& a) { return a.type() == &NativeBound::descriptor; }
NativeBound* native_bound(const Any& a) { return static_cast<NativeBound*>(a.object()); }
Any there(const Any& o, std::string_view name);
Any native_bound_to(const Any& self, const Any& name)
{
    NativeBound* const b = make<NativeBound>();
    b->self = stored_new(b, self);
    b->name = stored_new(b, name);
    if (self.type() == list_desc()) {
        const std::string_view n = str_of(name).view();
        b->quick = n == "append" ? NativeBound::Append : n == "pop" ? NativeBound::Pop : n == "insert" ? NativeBound::Insert : NativeBound::ByName;
    } else if (is_iter(self) && str_of(name).view() == "__next__") {
        b->quick = NativeBound::Next;
    }
    return Any::of_object(&NativeBound::descriptor, b);
}

// a method of an object: what o.m gives (CPython's bound method)
struct BoundObj : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any self;
    const Method* method = nullptr;
    Any func;   // where method is null: the function its class was given as an attribute (take = other)
    void trace_fields(Tracer& t) const { trace(t, self); trace(t, func); }
};
const GcType BoundObj::gc_type = heap_type<BoundObj>();
const Descriptor BoundObj::descriptor = detail::runtime_descriptor<BoundObj>("method");

bool is_bound(const Any& a) { return a.type() == &BoundObj::descriptor; }
BoundObj* bound_obj(const Any& a) { return static_cast<BoundObj*>(a.object()); }
// (a method's attributes are its function's, as CPython's error says)
void no_method_attribute(std::string_view name)
{
    return raise_built(FaultKind::AttributeError, [&] { return "'function' object has no attribute '" + std::string(name) + "'"; });
}

// The class a method is in, by its table: for its name in CPython's errors (Point.moved())
const char* method_class(const Any& self, const Method* m)
{
    for (const Descriptor* d = self.type(); d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && m >= t->methods && m < t->methods + t->nmethods)
            return type_qual_name(d);
    return type_name(self);
}

constexpr std::size_t max_params = 16;   // (of what a host calls by name; and those of a call that need no memory of their own)
#if defined(_MSC_VER)
#define SNAKEHEAD_ON_STACK(bytes) _alloca(bytes)
#else
#define SNAKEHEAD_ON_STACK(bytes) __builtin_alloca(bytes)
#endif
// Any name[n], in the frame, where the collector finds what is in them
#define SNAKEHEAD_BOUND(name, n)                                                                                                  \
    Any name##_few[max_params];                                                                                                   \
    Any* const name = (n) <= max_params ? name##_few : made_there(SNAKEHEAD_ON_STACK((n) * sizeof(Any)), n)
Any* made_there(void* at, std::size_t n)
{
    std::uninitialized_value_construct_n(static_cast<Any*>(at), n);
    return static_cast<Any*>(at);
}

// What a call's errors name the function, put together only where one is raised
struct Shown {
    std::string_view cls, name;   // (cls: a method's class, or empty)
    Shown(std::string_view n) : name(n) {}
    Shown(const char* n) : name(n) {}
    Shown(const std::string& n) : name(n) {}
    Shown(std::string_view c, std::string_view n) : cls(c), name(n) {}
    std::string text() const
    {
        if (cls.empty())
            return std::string(name);
        // (a decorated method's, which its class has under a name of its own: Dynamic.decorated_methods)
        const std::size_t own = name.starts_with("_snk_plain_") ? name.rfind("_snk_as_") + 8 : 0;
        // (syntax/descriptors.ml, syntax/attribute_hooks.ml)
        constexpr std::pair<std::string_view, std::string_view> hidden[] = {
            {"_snk_descr_get", "__get__"}, {"_snk_descr_set", "__set__"}, {"_snk_descr_delete", "__delete__"}, {"_snk_descr_name", "__set_name__"},
            {"_snk_set_attr", "__setattr__"}, {"_snk_del_attr", "__delattr__"}, {"_snk_get_attribute", "__getattribute__"}, {"_snk_get_attr", "__getattr__"}};
        if (name.starts_with("_snk_"))
            for (const auto& [is, written] : hidden)
                if (name == is)
                    return std::string(cls) + "." + std::string(written);
        return std::string(cls) + "." + std::string(name.substr(own));
    }
};

// a function value's name: a built-in's (stdlib/_dyn_builtins.py) is marked, for its repr
std::string_view shown_name(const FuncInfo* info)
{
    const std::string_view n = info->name;
    return n.starts_with("<built-in>") ? n.substr(10) : n;
}

// Whether a class attribute's value is a function that an object of the class has as its method, as CPython's
// function.__get__ makes it: one that Python code defines, not a built-in (size = len)
bool binds(const Any& f) { return is_func(f) && shown_name(func_obj(f)->info).data() == func_obj(f)->info->name; }

// what o.name gives of its class's attribute x
Any of_class(const Any& o, const Any& x)
{
    if (!binds(x)) [[likely]]
        return x;
    BoundObj* const b = make<BoundObj>();
    b->self = stored_new(b, o);
    b->func = stored_new(b, x);
    return Any::of_object(&BoundObj::descriptor, b);
}
// the name of the method b in CPython's errors and texts
std::string_view bound_name(const BoundObj* b) { return b->method != nullptr ? std::string_view(b->method->name) : shown_name(func_obj(b->func)->info); }

// The method `name` of the program's class d, and in `of` the class whose body defines it, d or one above; null: it has none
const Method* own_method_of(const Descriptor* d, std::string_view name, const Descriptor*& of)
{
    for (of = d; of != nullptr; of = of->base)
        if (const ClassTable* const t = table_of(of))
            for (std::uint16_t i = 0; i < t->nmethods; i++)
                if (name == t->methods[i].name)
                    return &t->methods[i];
    return nullptr;
}
// ... as CPython's __qualname__ has it: f.<locals>.B.g
std::string method_qualname(const Descriptor* of, std::string_view name) { return Shown(type_attr_qualname(of).view(), name).text(); }

// The arguments of a call bound to the parameters as CPython binds them (npos by position, then
// those named in kw by keyword, the rest left missing() for their defaults), with CPython's
// TypeErrors; `shown` names the function there, and `self` is 1 for a method (CPython counts it)
void bind_args(const Shown& shown, const Param* params, std::uint16_t nparams, std::size_t self, const Any* args,
               std::size_t npos, const std::string_view* kw, std::size_t nkw, Any* bound, bool class_level = false)
{
    if (nkw == 0 && npos <= nparams) {   // (by position alone, the rest left to their defaults)
        std::size_t i = 0;
        while (i < nparams && (i < npos ? params[i].kind <= 1 : params[i].kind <= 2 && params[i].has_default))
            i++;
        if (i == nparams) {
            std::copy(args, args + npos, bound);
            std::fill(bound + npos, bound + nparams, Any::of_object(&missing_desc, nullptr));
            return;
        }
    }
    bool few[max_params] = {};
    bool* const set = nparams <= max_params ? few : static_cast<bool*>(std::memset(SNAKEHEAD_ON_STACK(nparams), 0, nparams));
    std::size_t npositional = 0, nrequired = 0, npos_taken = npos;
    std::size_t varkw = nparams;
    for (std::uint16_t i = 0; i < nparams; i++)
        if (params[i].kind <= 1) {
            npositional++;
            if (!params[i].has_default)
                nrequired++;
        } else if (params[i].kind == 3) {   // *args: the positional arguments past the others
            const list<Any> rest = npos > npositional ? list<Any>::with_room(npos - npositional) : list<Any>();
            for (std::size_t k = npositional; k < npos; k++)
                rest.append(args[k]);
            bound[i] = tuple_any(rest);
            set[i] = true;
            npos_taken = std::min(npos, npositional);
        } else if (params[i].kind == 4) {   // **kwargs: the keyword arguments no parameter names
            dict<str, Any> rest;
            bound[i] = box(rest);
            set[i] = true;
            varkw = i;
        }
    for (std::size_t i = 0; i < std::min(npos_taken, npositional); i++) {
        bound[i] = args[i];
        set[i] = true;
    }
    for (std::size_t k = 0; k < nkw; k++) {
        const auto named = [&](std::size_t p) {   // (by its first character first)
            return (params[p].kind == 0 || params[p].kind == 2) && !kw[k].empty() && kw[k][0] == params[p].name[0] && kw[k] == params[p].name;
        };
        std::uint16_t i = 0;
        if (npos + k < nparams && named(npos + k))   // (most calls name them in their order)
            i = static_cast<std::uint16_t>(npos + k);
        else
            while (i < nparams && !named(i))
                i++;
        if (i == nparams && varkw != nparams) {
            // (**kwargs has the mark of a default where the method's self or cls may be named: Decl.plain_signature)
            if (self != 0 && params[varkw].has_default && (kw[k] == "self" || kw[k] == "cls") && kw[k] == (class_level ? "cls" : "self"))
                return type_error(shown.text() + "() got multiple values for argument '" + std::string(kw[k]) + "'");
            dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(bound[varkw].object())).set(str(kw[k]), args[npos + k]);
            continue;
        }
        if (i == nparams) {
            auto text = [&] {
                std::string by_position;
                std::vector<std::string_view> names;
                for (std::uint16_t p = 0; p < nparams; p++)
                    if (params[p].kind == 0 || params[p].kind == 2)
                        names.push_back(params[p].name);
                    else if (params[p].kind == 1 && std::find(kw, kw + nkw, params[p].name) != kw + nkw)
                        by_position += (by_position.empty() ? "" : ", ") + std::string(params[p].name);
                return by_position.empty() ? unexpected_keyword_text(shown.text(), kw[k], names) : positional_only_text(shown.text(), by_position);
            };
            return type_error(text());
        }
        if (set[i])
            return type_error(shown.text() + "() got multiple values for argument '" + std::string(kw[k]) + "'");
        bound[i] = args[npos + k];
        set[i] = true;
    }
    if (npos_taken > npositional) {   // (after the keywords' errors, as CPython looks)
        std::size_t kwonly = 0;
        for (std::uint16_t i = 0; i < nparams; i++)
            if (params[i].kind == 2 && set[i])
                kwonly++;
        return type_error(too_many_text(shown.text(), nrequired + self, npositional + self, npos + self, kwonly));
    }
    // CPython names the missing positional ones first; the keyword-only ones only when none is
    bool positional_missing = false;
    for (std::uint16_t i = 0; i < nparams; i++)
        if (!set[i] && !params[i].has_default && params[i].kind != 2)
            positional_missing = true;
    std::size_t nmissing = 0;
    for (std::uint16_t i = 0; i < nparams; i++)
        if (!set[i] && !params[i].has_default && (params[i].kind != 2) == positional_missing)
            nmissing++;
    for (std::uint16_t i = 0; i < nparams; i++)
        if (!set[i] && params[i].has_default)
            bound[i] = Any::of_object(&missing_desc, nullptr);
    if (nmissing != 0)
        return raise_built(FaultKind::TypeError, [&] {
            std::string names;
            std::size_t n = 0;
            for (std::uint16_t i = 0; i < nparams; i++) {
                if (set[i] || params[i].has_default || (params[i].kind != 2) != positional_missing)
                    continue;
                if (n != 0)   // CPython's "'a', 'b' and 'c'"
                    names += nmissing == 2 ? " and " : n + 1 == nmissing ? ", and " : ", ";
                names += "'" + std::string(params[i].name) + "'";
                n++;
            }
            return shown.text() + "() missing " + std::to_string(nmissing) + " required " + (positional_missing ? "positional" : "keyword-only")
                   + " argument" + (nmissing == 1 ? "" : "s") + ": " + names;
        });
}

// A method that may answer NotImplemented by a mark (`declined`), where its result is a bool
bool is_special(const char* name) { return name[0] == '_' && name[1] == '_'; }
Any call_with(const Any& self, const Method* m, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, bool held);

// self.m(args...): the arguments bound to m's parameters, then m called
// `held`: whether a frame of the runtime above holds values in no root while the method runs (the
// operands, a sort's lists; SPEC.md 10, Snakehead 0.2): no collection then runs below it. False for
// a call that compiled code makes, whose own frame keeps what it needs: the callee keeps its
// arguments, as any function does.
Any call_bound(const Any& self, const Method* m, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, bool held = true)
{
    if (is_special(m->name)) {
        Asking asking;
        const Any r = call_with(self, m, args, npos, kw, nkw, held);
        return asking.no() ? Any::of_type(&not_implemented) : r;
    }
    return call_with(self, m, args, npos, kw, nkw, held);
}
Any call_with(const Any& self, const Method* m, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, bool held)
{
    if (nkw == 0 && npos == m->nparams && m->call != nullptr && plain_params(m->params, m->nparams)) [[likely]] {
        const Unrooted unrooted(held);
        return m->call(self.object(), args);
    }
    const Shown shown(method_class(self, m), m->name);
    if (m->call == nullptr)
        return not_yet("the method " + shown.text() + "()"), Any();
    SNAKEHEAD_BOUND(bound, m->nparams);
    bind_args(shown, m->params, m->nparams, 1, args, npos, kw, nkw, bound, m->class_level);
    if (raised())
        return Any();
    const Unrooted unrooted(held);
    return m->call(self.object(), bound);
}

// f called with the arguments bound: f in a root meanwhile, as its closure may be held by nothing else
Any invoke(FuncObj* f, const Any* bound)
{
    Context& c = ctx();
    shadow::Roots<FuncObj*> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, f);
    return f->invoke(f, bound);
}

// f(args...) of a function value of dynamic code
Any call_function(FuncObj* f, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, bool held)
{
    if (nkw == 0 && npos == f->info->nparams && f->info->plain) [[likely]] {
        const Unrooted unrooted(held);
        return invoke(f, args);
    }
    if (nkw == 0 && f->info->plain && npos < f->info->nparams && f->info->params[npos].has_default) {   // (the rest left to their defaults)
        SNAKEHEAD_BOUND(bound, f->info->nparams);
        std::copy(args, args + npos, bound);
        std::fill(bound + npos, bound + f->info->nparams, Any::of_object(&missing_desc, nullptr));
        const Unrooted unrooted(held);
        return invoke(f, bound);
    }
    SNAKEHEAD_BOUND(bound, f->info->nparams);
    bind_args(shown_name(f->info), f->info->params, f->info->nparams, 0, args, npos, kw, nkw, bound);
    if (raised())
        return Any();
    const Unrooted unrooted(held);   // (as call_bound's)
    return invoke(f, bound);
}

std::int64_t py_hash(const Any& a, const char* as);
bool seq_compare(Op op, const Any& a, const Any& b);

// The table of the class whose generated method (DataMethod) is `name` for objects of the class `type`: the nearest class up
// that has one, written (null) or generated.
const ClassTable* generated_by(const Descriptor* type, std::string_view name, std::uint8_t method)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d)) {
            for (std::uint16_t i = 0; i < t->nmethods; i++)
                if (name == t->methods[i].name)
                    return nullptr;
            if ((t->generated & method) != 0)
                return t;
        }
    return nullptr;
}
const ClassTable* generated_by(const Any& v, std::string_view name, std::uint8_t method) { return generated_by(v.type(), name, method); }

// v's fields that the generated `method` of t takes, a tuple
Any data_tuple(const Any& v, const ClassTable* t, std::uint8_t method)
{
    list<Any> out;
    for (std::uint16_t i = 0; i < t->ndata; i++)
        if ((t->data[i].in & method) != 0)
            out.append(field_get(find_field(v, t->data[i].name), v.object()));
    return tuple_any(out);
}

const ClassTable* namedtuple_of(const Descriptor* d)
{
    for (; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && (t->generated & data_tuple_bit) != 0)
            return t;
    return nullptr;
}
const ClassTable* namedtuple_table(const Any& a)
{
    if (nclass_tables == 0 || a.object() == nullptr || (a.kind() != Kind::Class && a.kind() != Kind::Value))
        return nullptr;
    return namedtuple_of(a.type());
}

// The answers made so far, by the class and the name: chains that only grow, at their heads
// (a power of two; a board's program has few classes, and its RAM is small)
#if defined(SNAKEHEAD_MCU)
constexpr std::size_t answer_chains = 128;
#else
constexpr std::size_t answer_chains = 1024;
#endif
std::atomic<Answer*> answers[answer_chains];

// Whether setting an attribute of an object of the class is an error, by the class alone
bool is_fixed(const Descriptor* type)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && (t->generated & data_frozen) != 0)
            return true;
    return namedtuple_of(type) != nullptr;
}

// Whether @dataclass generated the class's method of that name (generated_dunder)
bool is_generated(const Descriptor* type, std::string_view name)
{
    const std::uint8_t which = name == "__eq__" ? data_eq : name == "__hash__" ? data_hash : name == "__repr__" ? data_repr
                               : name == "__lt__" || name == "__le__" || name == "__gt__" || name == "__ge__" ? data_order : 0;
    return which != 0 && generated_by(type, name, which) != nullptr;
}

// Whether a class has no __hash__ though one above it has: the nearest class that has either
// writes (or generates) an __eq__ alone, which sets its __hash__ to None in CPython
bool hash_is_none(const Descriptor* type)
{
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d)) {
            bool eq = (t->generated & data_eq) != 0;
            for (std::uint16_t i = 0; i < t->nmethods; i++) {
                if (std::string_view("__hash__") == t->methods[i].name)
                    return false;
                eq = eq || std::string_view("__eq__") == t->methods[i].name;
            }
            if ((t->generated & data_hash) != 0)
                return false;
            if (eq)
                return true;
        }
    return false;
}

Answer* make_answer(const Descriptor* type, const Site& s, Object* o)
{
    const std::string_view name(s.name, s.size);
    Answer* a = new Answer{type, &missing_desc, &missing_desc, &missing_desc, s.hash, Answer::Nothing, false, false, false, 0, 0, -1, nullptr, nullptr, nullptr, nullptr, s.name, nullptr};
    if (name == "__hash__" && hash_is_none(type))
        return a;   // (hash_of: unhashable)
    a->generated = is_generated(type, name);
    a->of_tuple = namedtuple_of(type) != nullptr;
    const auto offset_of = [&](const Any* at) { return static_cast<std::int32_t>(reinterpret_cast<const char*>(at) - reinterpret_cast<const char*>(o)); };
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && t->extras != nullptr && !has_no_dict(type)) {
            a->extras = offset_of(t->extras(o));
            break;
        } else if (t != nullptr && t->asks)
            a->asks = true;
    if (a->extras >= 0 && is_fixed(type)) {   // (one that has both asks each time)
        a->extras = -1;
        a->what = Answer::Asked;
        return a;
    }
    if (const Field* f = find_field(type, name)) {
        if (f->has != nullptr) {   // (it may not be there yet: asked each time)
            a->extras = -1;
            a->field = is_fixed(type) ? nullptr : f;   // (a store needs no asking: setattr_of)
            a->what = Answer::Asked;
            return a;
        }
        a->field = f;
        a->what = is_fixed(type) ? Answer::Fixed : f->slot != nullptr ? Answer::Slot : Answer::ByCall;
        if (f->slot != nullptr) {
            a->offset = offset_of(f->slot(o));
            a->reads = type;
        }
        if (a->what == Answer::Slot)
            a->writes = type;
        return a;
    }
    bool passed = false;
    const ClassMember m = find_member(type, name, &passed);
    if (passed) {
        a->extras = -1;
        a->what = Answer::Asked;
        return a;
    }
    if (m.method != nullptr) {
        a->what = Answer::IsMethod;
        a->method = m.method;
        a->nparams = m.method->nparams;
        a->call = m.method->call;
        a->plain = m.method->call != nullptr && plain_params(m.method->params, m.method->nparams);
        if (a->plain && a->extras < 0 && !a->asks && !is_special(s.name))
            a->calls = type;
    } else if (m.attr != nullptr) {   // (a property goes before the object's own attributes, which cannot have its name)
        a->field = m.attr;
        a->what = m.attr->set == &property_set ? Answer::ByCall : Answer::OfClass;
        a->puts = a->what == Answer::ByCall && m.attr->put != nullptr && !is_fixed(type);
        a->global = a->asks ? nullptr : m.attr->global;
    } else if (a->extras >= 0 && own_of_exception(type, name)) {   // (never among them)
        a->extras = -1;
    }
    return a;
}

// How o, an object of a class with a table, answers to the name
[[gnu::noinline]] const Answer* find_answer(const Site& s, const Any& o)
{
    const Descriptor* const type = o.type();
    std::atomic<Answer*>& chain = answers[(s.hash ^ (reinterpret_cast<std::uintptr_t>(type) >> 4)) & (answer_chains - 1)];
    Answer* const head = chain.load(std::memory_order_acquire);
    for (Answer* a = head; a != nullptr; a = a->next)
        if (a->type == type && a->hash == s.hash && (a->name == s.name || std::string_view(a->name) == std::string_view(s.name, s.size))) [[likely]] {
            s.last.store(a, std::memory_order_release);
            return a;
        }
    if (!has_table(o))   // (asked last: a place that classes take turns at misses often)
        return &no_answer;
    Answer* const made = make_answer(type, s, o.object());
    made->next = head;
    while (!chain.compare_exchange_weak(made->next, made, std::memory_order_acq_rel, std::memory_order_acquire)) {}   // (one made twice is as good)
    s.last.store(made, std::memory_order_release);
    return made;
}
inline const Answer* answer_of(const Site& s, const Any& o)
{
    if (const Answer* const a = s.last.load(std::memory_order_acquire); a->type == o.type()) [[likely]]
        return a;
    return find_answer(s, o);
}

// A name written here, with its place: "__len__"_site
template <std::size_t N>
struct Literal {
    char text[N] = {};
    consteval Literal(const char (&t)[N])
    {
        for (std::size_t i = 0; i < N; i++)
            text[i] = t[i];
    }
};
template <Literal L>
constinit const Site literal_site{L.text};
template <Literal L>
const Site& operator""_site()
{
    return literal_site<L>;
}

// The place of a name that a program computes (getattr(o, name)): the first names met have one each, which stays, and any
// other has none (null)
const Site* computed_site(std::string_view n)
{
    struct Named_site {
        std::string text;
        Site site;
        explicit Named_site(std::string_view n) : text(n), site(std::string_view(text)) {}
    };
    static std::atomic<const Named_site*> places[64];
    if (n.empty() || n.size() > 48 || n.starts_with("__"))
        return nullptr;
    std::atomic<const Named_site*>& place = places[(static_cast<unsigned char>(n.front()) * 7 + static_cast<unsigned char>(n.back()) * 3 + n.size()) % 64];
    const Named_site* p = place.load(std::memory_order_acquire);
    if (p == nullptr) {
        const auto* const made = new Named_site(n);
        if (place.compare_exchange_strong(p, made, std::memory_order_acq_rel, std::memory_order_acquire))
            p = made;
        else
            delete made;
    }
    return p->text == n ? &p->site : nullptr;
}

// The method of v's class at the name, or null
const Method* method_at(const Any& v, const Site& s)
{
    const Answer* const a = answer_of(s, v);
    if (a->what == Answer::IsMethod)
        return a->method;
    return a->what == Answer::Nothing || a->what == Answer::OfClass ? nullptr : find_member(v, std::string_view(s.name, s.size)).method;
}

// v's own method of its class (not one of tuple's, for a NamedTuple)
bool defines(const Any& v, const Site& s) { return method_at(v, s) != nullptr; }
Any namedtuple_fields(const ClassTable* t)
{
    list<Any> names;
    for (std::uint16_t i = 0; i < t->ndata; i++)
        names.append(of_str(str(t->data[i].name)));
    return tuple_any(names);
}
// The i-th of the fields that t's generated methods take, in the object a of t's class or of one below it
Any data_field(const Any& a, const ClassTable* t, std::uint16_t i)
{
    const char* const name = t->data[i].name;
    if (i < t->nfields && table_of(a.type()) == t) {   // (its own fields are most often in the same order)
        const Field& f = t->fields[i];
        if (f.name == name || std::strcmp(f.name, name) == 0)
            return field_get(&f, a.object());
    }
    return field_get(find_field(a, name), a.object());
}
list<Any> namedtuple_items(const Any& a, const ClassTable* t)
{
    list<Any> out;
    for (std::uint16_t i = 0; i < t->ndata; i++)
        out.append(data_field(a, t, i));
    return out;
}

// v.__name__(rest...) by a method @dataclass generates; false where v's class has none of that
// name, or the operands are of two classes (NotImplemented)
bool generated_dunder(const Any& v, std::string_view name, const Any* rest, Any& out)
{
    if (name == "__repr__") {
        const ClassTable* t = generated_by(v, name, data_repr);
        if (t == nullptr)
            return false;
        const repr_guard guard(v.object());
        if (raised())
            return true;
        if (guard.running()) {
            out = of_str(str("..."));
            return true;
        }
        std::string s = ((t->generated & data_tuple_bit) != 0 ? type_attr_name(v.type()) : type_attr_qualname(v.type())).text() + "(";
        const char* sep = "";
        for (std::uint16_t i = 0; i < t->ndata; i++)
            if ((t->data[i].in & data_repr) != 0) {
                s += sep;
                s += t->data[i].name;
                s += '=';
                s += text(field_get(find_field(v, t->data[i].name), v.object()), false);
                sep = ", ";
                if (raised())   // a field's __repr__
                    return true;
            }
        out = of_str(str(s + ")"));
        return true;
    }
    if (name == "__hash__") {
        const ClassTable* t = generated_by(v, name, data_hash);
        if (t != nullptr)
            out = Any::of_int(py_hash(data_tuple(v, t, data_hash), "dict key"));   // (or pending)
        return t != nullptr;
    }
    const bool eq = name == "__eq__";
    if (!eq && name != "__lt__" && name != "__le__" && name != "__gt__" && name != "__ge__")
        return false;
    const ClassTable* t = generated_by(v, name, eq ? data_eq : data_order);
    if (t == nullptr || rest->type() != v.type())
        return false;
    if (eq && rest->object() == v.object()) {
        out = Any::of_bool(true);
        return true;
    }
    if (eq && (t->generated & data_tuple_bit) == 0) {   // field by field (self.x == other.x and ...): one object in both is asked all the same
        bool same = true;
        for (std::uint16_t i = 0; same && i < t->ndata; i++)
            if ((t->data[i].in & data_eq) != 0) {
                const Field* f = find_field(v, t->data[i].name);
                const Any x = field_get(f, v.object());
                const Any y = raised() ? Any() : field_get(f, rest->object());
                same = !raised() && equal(x, y) && !raised();
            }
        out = Any::of_bool(same);
        return true;
    }
    const Any a = data_tuple(v, t, data_eq), b = data_tuple(*rest, t, data_eq);
    out = Any::of_bool(eq ? equal(a, b)
                          : seq_compare(name == "__lt__" ? Op::Lt : name == "__le__" ? Op::Le : name == "__gt__" ? Op::Gt : Op::Ge, a, b));
    return true;
}

bool is_dict(const Any& a);
// Whether the built-in sequence `of` is indexed by an object, which may be a slice (stdlib/_dyn_slice.py)
inline bool takes_slice(const Any& of, const Any& key)
{
    return has_table(key) && !is_dict(of) && (!has_table(of) || namedtuple_table(of) != nullptr);
}

// v.__name__(rest...) of v's class, if it has that dunder method
bool dunder(const Any& v, const Site& s, const Any* rest, std::size_t n, Any& out)
{
    const Answer* const m = answer_of(s, v);
    if (m->type != v.type())
        return false;
    if (m->generated && generated_dunder(v, std::string_view(s.name, s.size), rest, out))
        return true;
    if (m->plain && n == m->nparams) [[likely]] {
        const Unrooted unrooted;
        Asking asking;
        out = m->call(v.object_unchecked(), rest);
        return !said_no(asking, out) && !(n == 1 && raised() && operand_declined(v.type(), std::string_view(s.name, s.size)));
    }
    const Method* const method = method_at(v, s);
    if (method == nullptr)
        return false;
    Asking asking;
    out = call_bound(v, method, rest, n, nullptr, 0, true);
    return !said_no(asking, out) && !(n == 1 && raised() && operand_declined(v.type(), std::string_view(s.name, s.size)));
}

// The dict that an object of a class below dict holds (stdlib/_dyn_bases.py), where CPython copies it without asking the
// object: v itself of every other value.
Any plain_dict(const Any& v)
{
    if (v.object() == nullptr || known(v))
        return v;
    if (Any raw; dunder(v, "_snk_raw"_site, nullptr, 0, raw) && !raised())
        return raw;
    return v;
}

// whether v is an object of a class of dynamic code with the method of that name
bool has_method(const Any& v, const Site& s) { return method_at(v, s) != nullptr; }

// x where an int is needed as an index, a count or a bound: of an object with __index__, that int
Any indexed(const Any& x)
{
    if (is_intlike(x)) [[likely]]
        return x;
    Any r;
    if (!dunder(x, "__index__"_site, nullptr, 0, r))
        return enum_prim(x, true, r) ? r : x;   // (a StrEnum's member: the str a method of a str takes)
    if (raised())
        return Any();
    if (!is_intlike(r))
        return type_error(std::string("__index__ returned non-int (type ") + tp_name(r) + ")"), Any();
    return r;
}

constinit const Site binary_sites[][2] = {
    {"__add__", "__radd__"}, {"__sub__", "__rsub__"}, {"__mul__", "__rmul__"}, {"__matmul__", "__rmatmul__"},
    {"__truediv__", "__rtruediv__"}, {"__floordiv__", "__rfloordiv__"}, {"__mod__", "__rmod__"}, {"__pow__", "__rpow__"},
    {"__lshift__", "__rlshift__"}, {"__rshift__", "__rrshift__"}, {"__and__", "__rand__"}, {"__or__", "__ror__"},
    {"__xor__", "__rxor__"}};
constinit const Site inplace_sites[] = {"__iadd__", "__isub__", "__imul__", "__imatmul__", "__itruediv__", "__ifloordiv__", "__imod__",
                                        "__ipow__", "__ilshift__", "__irshift__", "__iand__", "__ior__", "__ixor__"};

// a op b by a dunder method of either operand's class (a.__add__(b), then b.__radd__(a)); two objects of
// one class have a's asked alone, and b's goes first where its class derives from a's and has another
// __radd__ than a's (CPython's binary_op1 and slot functions)
bool either_dunder(const Site& name, const Site& reflected, const Any& a, const Any& b, Any& out)
{
    if (has_table(a) && has_table(b)) {
        if (a.type() == b.type())
            return dunder(a, name, &b, 1, out);
        const Method* const theirs = method_at(b, reflected);
        if (theirs != nullptr && theirs != method_at(a, reflected) && is_subtype(b.type(), a.type()))
            return dunder(b, reflected, &a, 1, out) || dunder(a, name, &b, 1, out);
    }
    return dunder(a, name, &b, 1, out) || dunder(b, reflected, &a, 1, out);
}
bool binary_dunder_call(Op op, const Any& a, const Any& b, Any& out)
{
    return either_dunder(binary_sites[static_cast<int>(op)][0], binary_sites[static_cast<int>(op)][1], a, b, out);
}

// a op b by __eq__ ... __ge__ (the reflected one of b: __eq__, __ne__, __gt__ ...); != by __eq__
// negated where the class has no __ne__ (object.__ne__)
bool compare_dunder_call(Op op, const Any& a, const Any& b, bool& out)
{
    static constinit const Site names[] = {"__eq__", "__ne__", "__lt__", "__le__", "__gt__", "__ge__"};
    static constinit const Site swapped[] = {"__eq__", "__ne__", "__gt__", "__ge__", "__lt__", "__le__"};
    const int i = static_cast<int>(op) - static_cast<int>(Op::Eq);
    // each side asked once, the right one first (reflected) where its class is a proper subclass of the left
    // one's (CPython's do_richcompare); a side with no __ne__ gives its __eq__ negated
    const auto ask = [&](const Any& self, const Any& other, const Site& name) {
        const bool negated = op == Op::Ne && !has_method(self, name);
        Any r;
        if (!dunder(self, negated ? "__eq__"_site : name, &other, 1, r))
            return false;
        out = !raised() && (r.kind() == Kind::Bool ? r.bool_value() : !r.is_none()) != negated;
        return true;
    };
    bool right_first = false;
    if (a.type() != b.type() && has_table(a) && has_table(b))
        for (const Descriptor* d = b.type()->base; d != nullptr && !right_first; d = d->base)
            right_first = d == a.type();
    if (right_first && ask(b, a, swapped[i]))
        return true;
    return ask(a, b, names[i]) || (!right_first && ask(b, a, swapped[i]));
}

void missing_self(const Descriptor* t, std::string_view name)
{
    const ClassTable* const own = find_member(t, name).table;
    while (table_of(t) != own)
        t = t->base;
    type_error(type_attr_qualname(t).text() + "." + std::string(name) + "() missing 1 required positional argument: 'self'");
}

Any& function_dicts();
bool function_attr(const Any& f, std::string_view name, Any& out);
bool function_key(const Any& f, Any& key);
Any function_dict(const Any& f, bool make);
std::optional<Any> dict_find(const Any& d, const Any& key);
void dict_set(const Any& d, const Any& key, const Any& v);
Any native_bound_of(const Any& self, std::string_view name)
{
    return native_bound_to(self, of_str(str(name)));
}

// v.name by the __getattr__ of v's class, asked for what an object does not have
bool asked_getattr(const Any& v, std::string_view name, Any& out)
{
    if (!has_table(v) || !has_method(v, "__getattr__"_site) || name.starts_with("_snk_"))   // (a name of ours)
        return false;
    // (a __getattr__ that reads what the object lacks again asks itself: the frames of a read of an attribute, large in the dev profile)
    const LargeFrame frame(1);
    if (!frame.in())
        return true;
    const Any asked = of_str(str(name));
    return dunder(v, "__getattr__"_site, &asked, 1, out);
}

// getattr(v, name) where v has it: a field, an attribute set after __init__, a method (bound to
// v) or a class attribute
bool object_getattr(const Any& v, std::string_view name, Any& out)
{
    if (v.kind() == Kind::Type) {   // a type object: its name, its module, a class attribute
        const Descriptor* d = v.type_value();
        if (name == "__name__" || name == "__qualname__") {
            out = of_str(name == "__name__" ? type_attr_name(d) : type_attr_qualname(d));
            return true;
        }
        if (name == "__module__") {
            out = of_str(type_attr_module(d));
            return true;
        }
#if defined(SNAKEHEAD_VM_BORDER)
        if (border::hooks.of_class != nullptr && border::hooks.of_class(d, name, out))
            return true;
#endif
        for (; d != nullptr; d = d->base)
            if (const ClassTable* t = table_of(d))
                for (std::uint16_t i = 0; i < t->nattrs; i++)
                    if (name == t->attrs[i].name && t->attrs[i].set != &property_set && !not_given(t->attrs[i])) {
                        out = t->attrs[i].get(nullptr);
                        return true;
                    }
#if defined(SNAKEHEAD_VM_LOADING)
        if (find_member(v.type_value(), name).attr != nullptr)
            snakehead::loading::note_refused("the property object '" + std::string(name) + "' of the class '" + std::string(type_attr_name(v.type_value()).view()) + "'");
#endif
        if (find_member(v.type_value(), name).method != nullptr) {   // C.m: a function of an object of C
            out = native_bound_of(v, name);
            return true;
        }
        if (Any d, get; !name.starts_with("_snk_") && !name.starts_with("__") && object_getattr(v, "_snk_descr_" + std::string(name), d)) {
            // C.x of a descriptor (compiler/ocaml/src/syntax/descriptors.ml)
            out = object_getattr(d, "_snk_descr_get", get) ? eval(Op::CallMethod, "_snk_descr_get", {d, Any(), v}) : d;
            return true;
        }
        const ClassTable* tuple = name == "_fields" || name == "_make" ? namedtuple_of(v.type_value()) : nullptr;
        if (tuple != nullptr && name == "_fields") {
            out = namedtuple_fields(tuple);
            return true;
        }
        if (tuple == nullptr
            && (table_of(v.type_value()) != nullptr || builtin_type(type_short_name(v.type_value())) != v.type_value() || !has_builtin_method(type_short_name(v.type_value()), name)))
            return false;
        // a built-in type's method (str.upper): called with the value as its first argument
        out = native_bound_of(v, name);
        return true;
    }
    if (!function_dicts().is_none() && (is_func(v) || is_bound(v) || is_native_bound(v)) && function_attr(v, name, out))
        return true;
    if (is_func(v) && !func_obj(v)->wrapped.is_none() && (name == "__name__" || name == "__qualname__" || name == "__wrapped__")) {
        out = func_obj(v)->wrapped;
        return name == "__wrapped__" || object_getattr(Any(out), name, out);
    }
    if (is_func(v) && (name == "__name__" || name == "__qualname__")) {
        const std::string_view shown = shown_name(func_obj(v)->info);
        std::string_view n = shown;
        if (name == "__name__" && n.rfind('.') != std::string_view::npos)
            n = n.substr(n.rfind('.') + 1);
        out = of_str(str(n));
        return true;
    }
    if (is_bound(v) && name == "__self__") {
        out = bound_obj(v)->self;
        return true;
    }
    if (is_bound(v) && name == "__func__")
        return function_key(v, out);
    if (is_bound(v) && (name == "__name__" || name == "__qualname__") && bound_obj(v)->method == nullptr)
        return object_getattr(bound_obj(v)->func, name, out);
    if (is_bound(v) && name == "__name__") {
        const std::string_view n = bound_name(bound_obj(v));
        out = of_str(str(n.substr(n.rfind('.') + 1)));   // (npos + 1: all of it)
        return true;
    }
    if (const Descriptor* of; is_bound(v) && name == "__qualname__" && own_method_of(bound_obj(v)->self.type(), bound_name(bound_obj(v)), of) != nullptr) {
        out = of_str(str(method_qualname(of, bound_name(bound_obj(v)))));
        return true;
    }
    if (is_native_bound(v) && (name == "__name__" || name == "__qualname__")) {
        const NativeBound* const b = native_bound(v);
        if (const Descriptor* of; name == "__qualname__" && b->self.kind() == Kind::Type && own_method_of(b->self.type_value(), str_of(b->name).view(), of) != nullptr) {
            out = of_str(str(method_qualname(of, str_of(b->name).view())));
            return true;
        }
        out = name == "__name__" ? b->name : of_str(str(native_method_qualname(b->self, str_of(b->name).view())));
        return true;
    }
    const bool exception = v.object() != nullptr && !known(v) && is_instance(v.object(), &BaseException::descriptor);
    if (!has_table(v)) {
        if (exception ? exception_attr(v.object(), name, out) : number_attr(v, name, out))
            return true;
        if (!(exception && (name == "add_note" || name == "with_traceback")) && !has_builtin_method(type_name(v), name))
            return false;
        out = native_bound_of(v, name);
        return true;
    }
    if (const Field* f = find_field(v, name); f != nullptr && (f->has == nullptr || f->has(v.object()))) {
        out = field_get(f, v.object());
        return true;
    }
    if (const std::optional<Any> x = extra_attr(v, name)) {
        out = *x;
        return true;
    }
    const ClassMember c = find_member(v, name);
    if (const ClassTable* t = name == "_fields" ? namedtuple_table(v) : nullptr) {
        out = namedtuple_fields(t);
        return true;
    }
    if (c.method != nullptr) {
        BoundObj* b = make<BoundObj>();
        b->self = stored_new(b, v);
        b->method = c.method;
        out = Any::of_object(&BoundObj::descriptor, b);
        return true;
    }
    if (c.attr != nullptr) {
        if (c.attr->set != &property_set) {
            out = of_class(v, c.attr->get(v.object()));
            return true;
        }
        // a property's getter: what it raises is pending, for getattr(o, n, default) to take an AttributeError
        const Any r = c.attr->get(v.object());
        if (!raised())
            out = r;
        else if (raised_is<AttributeError>() && has_method(v, "__getattr__"_site)) {
            take_raised();
            return asked_getattr(v, name, out);
        }
        return true;
    }
    if (namedtuple_table(v) != nullptr && is_namedtuple_method(name)) {
        out = native_bound_of(v, name);
        return true;
    }
    if (exception && (name == "add_note" || name == "with_traceback")) {
        out = native_bound_of(v, name);
        return true;
    }
    return (exception && exception_attr(v.object(), name, out)) || asked_getattr(v, name, out);
}

// the dict of an object's attributes made after __init__, where it has none yet: one thread's
void install_extras(Object* o, Any* slot)
{
    const Any made = stored(o, box(dict<str, Any>()));
    const Locked hold(o);
    if (slot->is_none())
        detail::write_field(*slot, made);   // (a reader takes no lock: load_apart)
}

void raise_frozen(std::string_view name)
{
    const std::string text = "cannot assign to field '" + std::string(name) + "'";
    return raise_text<FrozenInstanceError>(text.data(), text.size());
}

void no_new_attribute(std::string_view type, std::string_view name)
{
    const std::string text = "'" + std::string(type) + "' object has no attribute '" + std::string(name) + "' and no __dict__ for setting new attributes";
    return raise_text<AttributeError>(text.data(), text.size());
}

// Whether v is an exception of CPython's own classes that has no attribute of this name for certain (exception_attr said no)
// (CPython's object takes the attribute, but where its class has __slots__)
void note_fixed([[maybe_unused]] const Any& v, [[maybe_unused]] std::string_view name)
{
#if defined(SNAKEHEAD_VM_LOADING)
    if (!raised())
        snakehead::loading::note_refused("setting the attribute '" + std::string(name) + "' of a '" + type_name(v) + "', which keeps its attributes in fixed places");
#endif
}
bool lacks_attribute(const Any& v, std::string_view name)
{
    return v.object() != nullptr && !known(v) && is_instance(v.object(), &BaseException::descriptor) && (name == "__notes__" || !name.starts_with("__"));
}

// The attributes that the program gave its functions, f.count = 0: a dict of dicts, by the function. (A function value is made where
// one is read, more than once; two of one def in one call are equal, and so found by one key.)
Any& function_dicts()
{
    static Any all;
    static const bool rooted = (snakehead::add_root_tracer([](Tracer& t, void* data) noexcept { trace(t, *static_cast<Any*>(data)); }, &all), true);
    (void)rooted;
    return all;
}
// What f's attributes are kept by: f, the function of a bound method, a class's method as the class has it; false for another value
bool function_key(const Any& f, Any& key)
{
    const auto method = [&](const Descriptor* type, std::string_view name) {
        const Descriptor* of;
        if (own_method_of(type, name, of) == nullptr)
            return false;
        key = native_bound_of(Any::of_type(of), name);
        return true;
    };
    if (is_bound(f)) {
        if (bound_obj(f)->method != nullptr)
            return method(bound_obj(f)->self.type(), bound_name(bound_obj(f)));
        key = bound_obj(f)->func;
        return true;
    }
    if (is_native_bound(f))
        return native_bound(f)->self.kind() == Kind::Type && method(native_bound(f)->self.type_value(), str_of(native_bound(f)->name).view());
    key = f;
    return is_func(f) && shown_name(func_obj(f)->info).data() == func_obj(f)->info->name;
}
// the function's own dict, or None where it has none yet and `make` is not asked for
Any function_dict(const Any& f, bool make)
{
    Any& all = function_dicts();
    Any key;
    if ((all.is_none() && !make) || !function_key(f, key))
        return Any();
    if (all.is_none())
        all = stored_global(eval(Op::Builtin, "dict", {}));
    if (const std::optional<Any> own = dict_find(all, key))
        return *own;
    if (!make)
        return Any();
    const Any own = eval(Op::Builtin, "dict", {});
    dict_set(all, key, own);
    return own;
}
bool function_attr(const Any& f, std::string_view name, Any& out)
{
    const Any own = function_dict(f, false);
    if (own.is_none())
        return false;
    const std::optional<Any> x = dict_find(own, of_str(str(name)));
    if (x)
        out = *x;
    return x.has_value();
}
// f.name = x: false for what is no function of the program's
bool function_setattr(const Any& f, std::string_view name, const Any& x)
{
    Any key;
    if (is_bound(f) || !function_key(f, key))
        return false;
    if ((name == "__name__" || name == "__qualname__") && !is_str(x))
        return type_error(std::string(name) + " must be set to a string object"), true;
    // (what a function of CPython's has beside its __dict__, and what the making of a class asks of one; any other name is the program's own)
    static constexpr std::string_view special[] = {"__annotate__", "__annotations__", "__builtins__", "__class__", "__closure__", "__code__", "__defaults__", "__dict__", "__globals__",
                                                   "__isabstractmethod__", "__kwdefaults__", "__set_name__", "__type_params__"};
    if (std::find(std::begin(special), std::end(special), name) != std::end(special))
        return refusal("setting the " + std::string(name) + " of a function is not supported in dynamic code yet"), true;
    dict_set(function_dict(f, true), of_str(str(name)), x);
    return true;
}

list<Any> values_of(const Any& v, const char* no_items = nullptr);
// setattr(v, name, x): a field, or an attribute after __init__ (where v's class keeps them);
// put: of an object being made, as object.__setattr__ (a frozen one's too); true too where it raised
bool object_setattr(const Any& v, std::string_view name, const Any& x, bool put = false)
{
    if (v.kind() == Kind::Type) {   // C.n = x: C's own variable
        if (const ClassTable* t = table_of(v.type_value()))
            for (std::uint16_t i = 0; i < t->nattrs; i++)
                if (name == t->attrs[i].name && t->attrs[i].global != nullptr) {
                    if (find_member(v.type_value(), "_snk_compute_" + std::string(name)).method != nullptr)
                        return over_cached(v.type_value(), name), true;
                    snakehead::store_global(const_cast<Any&>(*t->attrs[i].global), snakehead::stored_global(x));
                    for (const Descriptor* k = next_copy(v.type_value()); k != nullptr; k = next_copy(v.type_value(), k))
                        (void)object_setattr(Any::of_type(k), name, x);
                    return true;
                }
        return false;   // (a class of a module that is loaded has another way: Op::SetAttr)
    }
    if (v.object() != nullptr && !known(v) && is_instance(v.object(), &BaseException::descriptor) && find_field(v, name) == nullptr
        && find_member(v, name).table == nullptr) {
        const Any items = name == "args" ? list_any(values_of(x)) : Any();
        if (raised() || set_exception_attr(v.object(), name, x, items))
            return true;
    }
    if (function_setattr(v, name, x))
        return true;
    if (!has_table(v))
        return false;
    if (!put && namedtuple_table(v) != nullptr)
        return namedtuple_set_error(type_name(v), name, find_field(v, name) != nullptr, find_member(v, name).method != nullptr), true;
    for (const Descriptor* d = put ? nullptr : v.type(); d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d); t != nullptr && (t->generated & data_frozen) != 0)
            return raise_frozen(name), true;
    if (const Field* f = find_field(v, name)) {
        if (f->set == nullptr && f->slot == nullptr)
            return not_yet("setting the field '" + std::string(name) + "' of a '" + type_name(v) + "'"), true;
        field_set(f, v.object(), x);
        return true;
    }
    if (const ClassMember c = find_member(v, name); c.attr != nullptr && c.attr->set == &property_set) {
        if (c.attr->put == nullptr)
            return no_setter(v, name), true;
        c.attr->put(v.object(), x);
        return true;
    }
#if defined(SNAKEHEAD_VM_BORDER)
    if (border::hooks.set != nullptr && border::hooks.set(v, name, x))
        return true;
#endif
    Any* slot = extras_of(v);
    if (slot == nullptr) {
        if (put)
            return false;
        if (namedtuple_table(v) != nullptr)
            return no_new_attribute(type_name(v), name), true;
        if (const ClassTable* t = table_of(v.type()); t != nullptr && (t->generated & data_frozen) != 0)
            return raise_frozen(name), true;
        if (has_no_dict(v.type()))
            return namedtuple_set_error(type_name(v), name, false, find_member(v, name).table != nullptr), true;
        return false;
    }
    if (load(*slot).is_none())
        install_extras(v.object(), slot);
    dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(load(*slot).object())).set(str(name), x);
    return true;
}

// delattr(v, name): a property's deleter, or an attribute that v holds beside its fields. The compiler gives an attribute
// that its module deletes no field (Semantic.Dynamic.deleted).
void delete_attribute(const Any& v, const std::string& name)
{
    if (has_table(v)) {
        if (const ClassMember c = find_member(v, "_snk_del_" + name); c.method != nullptr) {
            (void)call_bound(v, c.method, nullptr, 0, nullptr, 0);
            return;
        }
        if (Any* const slot = extras_of(v); slot != nullptr && !load(*slot).is_none())
            if (const auto own = dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(load(*slot).object())); own.contains(str(name)))
                return own.erase(str(name));
        for (const Descriptor* d = v.type(); d != nullptr; d = d->base)
            if (const ClassTable* t = table_of(d); t != nullptr && (t->generated & data_frozen) != 0) {
                const std::string text = "cannot delete field '" + name + "'";
                return raise_text<FrozenInstanceError>(text.data(), text.size());
            }
        if (find_field(v, name) != nullptr)
            return refusal("deleting '" + name + "' of a " + quoted(v) + ", which is set in another module or has a hint, is not supported in dynamic code yet");
        if (const ClassMember c = find_member(v, name); c.attr != nullptr && c.attr->set == &property_set)
            return raise_built(FaultKind::AttributeError, [&] { return "property '" + name + "' of " + quoted(v) + " object has no deleter"; });
    } else if (const Any own = function_dict(v, false); !own.is_none()) {
        if (dict_find(own, of_str(str(name))))
            return (void)eval(Op::DelItem, "", {own, of_str(str(name))});
    } else if (of_built_in_type(type_name(v)))
        return attribute_store_error(v, name);   // (CPython's words for both)
    else if (v.kind() == Kind::Type || v.object() != nullptr)
        return refusal("deleting an attribute of a " + quoted(v) + " is not supported in dynamic code yet");
    return raise_built(FaultKind::AttributeError, [&] { return quoted(v) + " object has no attribute '" + name + "'"; });
}

// Whether a is an object of a class of the program, no NamedTuple, without a __hash__ and an __eq__, written or generated:
// it hashes by its identity, and is equal to itself alone. (A class's methods stay as they are, so its answers do.)
inline bool by_identity(const Any& a)
{
    if (a.kind() != Kind::Class)
        return false;
    const auto none = [&](const Site& s) {
        const Answer* const m = answer_of(s, a);
        return m->type == a.type() && m->what == Answer::Nothing && !m->generated && !m->of_tuple && !m->asks;
    };
    return none("__hash__"_site) && none("__eq__"_site);
}

// hash(a): false, and *bad the type's name, for an unhashable one

// whether two methods of built-in values, or of classes, are of the same one
bool same_self(const Any& a, const Any& b)
{
    if (a.kind() != b.kind())
        return false;
    return a.kind() == Kind::Type ? a.type_value() == b.type_value() : a.object() != nullptr || b.object() != nullptr ? identity(a) == identity(b) : equal(a, b);
}

// CPython's frozenset_hash (builtins.hpp), of a set's elements as they are now
std::int64_t elements_hash(const SetObj* s)
{
    const LockedRead hold(s);
    std::uint64_t h = 0;
    for (const SetSlot& e : s->table)
        if (e.live())
            h = snk_hash_set_add(h, e.hash);
    return detail::hash_seen_word(snk_hash_set_end(h, static_cast<std::uint64_t>(s->used)));
}

bool hash_of(const Any& a, std::int64_t* out, const char** bad)
{
    switch (a.kind()) {
    case Kind::None: *out = detail::hash_of_none; return true;
    case Kind::Bool: *out = a.bool_value() ? 1 : 0; return true;
    case Kind::Int: *out = hash_int(a.int_value()).value(); return true;
    case Kind::Float: *out = detail::word_bits == 32 && !std::isnan(a.float_value()) ? detail::hash_double_32(a.float_value()) : snk_hash_double(a.float_value()); return true;
    case Kind::Str: *out = detail::hash_seen_word(detail::hash_text(str_of(a))); return true;
    case Kind::Type: *out = seen(static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(type_identity(a.type_value())) >> 4)); return true;
    default: break;
    }
    if (by_identity(a)) {
        *out = seen(snakehead::identity_hash(a.object()));
        return true;
    }
    if (is_bytes(a)) {
        *out = detail::hash_seen_word(detail::hash_binary(bytes::of_object(static_cast<BytesObject*>(a.object()))));
        return true;
    }
    if (is_bytearray(a)) {
        *bad = "bytearray";
        return false;
    }
    if (is_array(a)) {
        *bad = "array.array";
        return false;
    }
    if (is_plain_tuple(a) || (is_tuple(a) && !defines(a, "__hash__"_site) && !defines(a, "__eq__"_site))) {
        const ClassTable* const named = namedtuple_table(a);
        KeptHash* const kept = named != nullptr && named->hash != nullptr ? named->hash(a.object()) : nullptr;
        if (kept != nullptr && kept->get() != 0) {
            *out = kept->get();
            return true;
        }
        const nested_count depth;
        if (nested_too_deep() || !depth) {
            *out = 0;
            return true;
        }
        std::uint64_t acc = snk_hash_tuple_start;
        std::int64_t size = 0;
        const auto add = [&](const Any& x) {   // false: the hash ends here
            std::int64_t lane;
            if (!hash_of(x, &lane, bad) || raised())
                return false;
            acc = snk_hash_tuple_add(acc, lane);
            size++;
            return true;
        };
        if (named != nullptr) {   // (its fields are read where they are: no list of them is made)
            for (std::uint16_t i = 0; i < named->ndata; i++)
                if (!add(data_field(a, named, i)))
                    return raised();
        } else {
            for (const Any& x : list_of(a))
                if (!add(x))
                    return raised();
        }
        *out = detail::hash_seen_word(snk_hash_tuple_end(acc, static_cast<std::uint64_t>(size)));
        if (kept != nullptr)
            kept->set(*out);
        return true;
    }
    if (is_frozenset(a)) {
        *out = elements_hash(set_read(a));
        return true;
    }
    if (is_range(a)) {   // the tuple (length, first, step), None for what an empty or a one-value range has not
        const RangeObj* r = range_obj(a);
        const std::uint64_t n = range_len(r);
        const list<Any> t{Any::of_int(range_size(n)), n == 0 ? Any() : Any::of_int(r->start), n <= 1 ? Any() : Any::of_int(r->step)};
        return hash_of(tuple_any(t), out, bad);
    }
    const Kind k = a.kind();
    if (k == Kind::List || k == Kind::Dict || k == Kind::Set || view_kind(a) >= 0) {
        *bad = type_name(a);
        return false;
    }
    if (has_table(a)) {   // __hash__; a class with __eq__ and no __hash__ is unhashable
        Any h;
        if (dunder(a, "__hash__"_site, nullptr, 0, h)) {
            *out = raised() ? 0 : snakehead::detail::hash_word(int_val(h));   // (a generated one's too: its value is a hash already)
            return true;
        }
        if (find_member(a, "__eq__").method != nullptr || generated_by(a, "__eq__", data_eq) != nullptr) {
            *bad = type_name(a);
            return false;
        }
    }
    if (is_bound(a)) {   // by its object and its method
        const BoundObj* const b = bound_obj(a);
        const std::int64_t of = b->method != nullptr ? static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(b->method) >> 4)
                                                     : snakehead::identity_hash(identity(b->func));
        *out = seen(snakehead::identity_hash(b->self.object()) ^ of);
        return true;
    }
    if (is_native_bound(a)) {   // by its value, or its class, and its name
        const Any& self = native_bound(a)->self;
        std::int64_t of = 0;
        if (self.object() != nullptr)
            of = snakehead::identity_hash(identity(self));
        else if (!hash_of(self, &of, bad))
            return false;
        *out = seen(of ^ detail::hash_text(str_of(native_bound(a)->name)));
        return true;
    }
    // object.__hash__: from the object's identity number, which a compaction keeps (builtins.hpp)
    *out = seen(snakehead::identity_hash(identity(a)));
    return true;
}

std::int64_t float_or_int(const Any& a) { return a.kind() == Kind::Float ? static_cast<std::int64_t>(a.float_value()) : int_of(a); }

// hash(a) as a dict key or a set element (`as`): CPython's TypeError for an unhashable one
std::int64_t py_hash(const Any& a, const char* as)
{
    std::int64_t h;
    const char* bad = nullptr;
    if (!hash_of(a, &h, &bad))
        return type_error(as == nullptr ? std::string("unhashable type: '") + bad + "'" : std::string("cannot use '") + tp_name(a) + "' as a " + as + " (unhashable type: '" + bad + "')"), 0;
    return h;
}

}  // namespace

// A key of a dict of dynamic code: an Any, hashed and compared as CPython does (1, 1.0 and True
// are one key; a list is unhashable). dict.hpp's table finds these by argument-dependent lookup.
struct AnyKey {
    using becomes = void;   // (dict.hpp, Successor)
    Any a;
    void trace_fields(Tracer& t) const { trace(t, a); }
    // (dict.hpp: the same object; of a number it says no, and == decides)
    bool same_as(const AnyKey& k) const { return a.object() != nullptr && a.type() == k.a.type() && a.object() == k.a.object(); }
    bool replaced_by(const AnyKey& k) const { return !unchanged(k); }
    // (what an entry held before a comparison and holds after it: the same object, or the same number)
    bool unchanged(const AnyKey& k) const { return a.same_bits(k.a); }
};
std::uint64_t hash_key(const AnyKey& k) { return static_cast<std::uint64_t>(py_hash(k.a, "dict key")); }
bool key_equal(const AnyKey& x, const AnyKey& y)
{
    if (x.a.type() == y.a.type()) {   // what most keys are
        if (x.a.type() == &StrObject::descriptor)
            return x.a.object_unchecked() == y.a.object_unchecked() || str_of(x.a).view() == str_of(y.a).view();
        if (x.a.type() == &int_type)
            return x.a.int_value() == y.a.int_value();
    }
    return item_equal(x.a, y.a);
}
std::string repr_text(const AnyKey& k) { return text(k.a, false); }
Any box(const AnyKey& k) { return k.a; }   // a KeyError's args hold the key itself

namespace {

using ADict = dict<AnyKey, Any>;
Object* successor_of(const Any& a)
{
    return a.type() != &DictObject<AnyKey, Any>::descriptor ? nullptr
           : static_cast<DictObject<AnyKey, Any>*>(a.object_unchecked())->successor.word().load(std::memory_order_acquire);
}
Any box_adict(const ADict& d) { return Any::of_object(&DictObject<AnyKey, Any>::descriptor, d.object()); }
bool is_dict(const Any& a) { return a.type() == &DictObject<AnyKey, Any>::descriptor || a.type() == &DictObject<str, Any>::descriptor || a.type() == &TypedTable::descriptor; }
// The table of a dict, in the form that it has: f(ADict), a dict of dynamic code's own, of any keys; f(dict<str, Any>), one that
// typed code may hold as a dict[str, Any]; f(TypedTable*), one that it holds as another type. As on_set: the one way to it.
template <class F>
SNK_AT_ONCE decltype(auto) on_dict(const Any& a, F&& f)
{
    using Strs = DictObject<str, Any>;
    if (a.type() == &DictObject<AnyKey, Any>::descriptor) [[likely]] {
        Object* const now = successor_of(a);
        if (now == nullptr) [[likely]]
            return f(ADict::of_object(static_cast<DictObject<AnyKey, Any>*>(a.object())));
        if (now->type == &TypedTable::gc_type)
            return f(static_cast<TypedTable*>(now));
        return f(dict<str, Any>::of_object(static_cast<Strs*>(now)));
    }
    if (a.type() == &TypedTable::descriptor)
        return f(static_cast<TypedTable*>(a.object()));
    return f(dict<str, Any>::of_object(static_cast<Strs*>(a.object())));
}
// ... where one form has a faster way than all have: none of another's
std::optional<ADict> own_dict(const Any& a)
{
    if (a.type() != &DictObject<AnyKey, Any>::descriptor || successor_of(a) != nullptr)
        return std::nullopt;
    return ADict::of_object(static_cast<DictObject<AnyKey, Any>*>(a.object()));
}
std::optional<dict<str, Any>> strs_of(const Any& a)
{
    using Found = std::optional<dict<str, Any>>;
    if (!is_dict(a))
        return std::nullopt;
    return on_dict(a, either{[](const ADict&) { return Found(); }, [](const dict<str, Any>& d) { return Found(d); }, [](TypedTable*) { return Found(); }});
}
TypedTable* typed_of(const Any& a)   // (of a dict or a set)
{
    if (is_set(a))
        return on_set(a, either{[](SetObj*) -> TypedTable* { return nullptr; }, [](TypedTable* t) { return t; }});
    return on_dict(a, either{[](const ADict&) -> TypedTable* { return nullptr; }, [](const dict<str, Any>&) -> TypedTable* { return nullptr; }, [](TypedTable* t) { return t; }});
}
const Object* table_identity(const Any& a)
{
    if (is_set(a))
        return on_set(a, either{[](SetObj* s) -> const Object* { return s; }, [](TypedTable* t) -> const Object* { return t->of; }});
    return on_dict(a, either{[](const ADict& d) -> const Object* { return d.object(); }, [](const dict<str, Any>& d) -> const Object* { return d.object(); },
                             [](TypedTable* t) -> const Object* { return t->of; }});
}
// A change of what typed code holds, by dynamic code
void refuse_table(const TypedTable* t, std::string_view what)
{
    return refusal(std::string(what) + " of a " + t->text + " that typed code holds is not supported in dynamic code yet (change it in typed code, or change a copy)");
}

// Whether each key of a dict of dynamic code is a str; if so *out is the dict as a dict[str, Any]. With `take`
// both are one dict from then on: the entries are in the new one, and the old object names it as its
// successor, so that whoever has the old one reads and changes the new one. It takes no other key then.
bool take_strs(const Any& a, bool take, dict<str, Any>* out, Any* bad = nullptr)
{
    auto* const old = static_cast<DictObject<AnyKey, Any>*>(a.object());
    const dict<str, Any> made;
    const LockedWrite hold(old);   // (another thread's operation on it is before all this, or after: meets_successor)
    if (old->successor.word().load(std::memory_order_relaxed) != nullptr) {
        const std::optional<dict<str, Any>> now = strs_of(a);
        *out = now.value_or(made);
        return now.has_value();
    }
    const auto& entries = old->table.entries;
    for (std::size_t i = 0; i < entries.size(); i++)
        if (const auto e = entries[i]; e.live && e.key.a.kind() != Kind::Str) {
            if (bad != nullptr)
                *bad = e.key.a;
            return false;
        }
    // each entry at its place, the dead ones too: an iterator may be under way
    std::vector<str> holes;
    for (std::size_t i = 0; i < entries.size(); i++) {
        const auto e = entries[i];
        if (e.live) {
            made.set(str_of(e.key.a), e.value);
        } else if (take) {
            std::size_t n = i;
            str hole;
            do {
                hole = str("\x01" + std::to_string(n));
                n += entries.size();
            } while (old->table.find(AnyKey{of_str(hole)}) >= 0);
            made.set(hole, Any());
            holes.push_back(hole);
        }
    }
    for (const str& hole : holes)
        made.erase(hole);
    *out = made;
    if (take) {
        old->successor.word().store(stored(old, made.object()), std::memory_order_release);
        old->table.clear();
    }
    return true;
}

// -- dicts of either kind (a dict[str, Any] from typed code, a dict of any key from dynamic code) --

// An operation on a dict of dynamic code that did not find what it asked for, or wrote: whether the dict became a
// dict[str, Any] meanwhile, by another thread or by an __eq__ that it ran. It is done again then, on that one.
bool meets_successor(const Any& d) { return successor_of(d) != nullptr; }

std::int64_t dict_len(const Any& d)
{
    return on_dict(d, either{[&](const ADict& own) {
                                 const std::int64_t n = own.size().value();
                                 return n != 0 || !meets_successor(d) ? n : dict_len(d);
                             },
                             [](const dict<str, Any>& strs) { return strs.size().value(); }, [](TypedTable* t) { return t->kind->size(t->of); }});
}
// The places of its entries: where a walk backwards starts, and one more
std::int64_t dict_places(const Any& d)
{
    return on_dict(d, either{[](const ADict& own) { return own.last_place() + 1; }, [](const dict<str, Any>& strs) { return strs.last_place() + 1; },
                             [](TypedTable* t) { return t->kind->places(t->of); }});
}

bool item_equal(const Any& a, const Any& b);
list<Any> dict_list(const Any& d, int what);
// Whether `key` is in a typed dict or set, and the value there. A key of a type that does not tell (a StrEnum's member, a tuple
// of a float) is looked for among all of its hash.
bool typed_find(const TypedTable* t, const Any& key, Any* value, const char* as)
{
    const int there = t->kind->find(t->of, key, value);
    if (there >= 0 || raised())
        return there == 1 && !raised();
    const std::int64_t h = py_hash(key, as);
    if (raised())
        return false;
    Any k;
    for (std::int64_t i = 0; i < t->kind->places(t->of); i++) {   // (as many as there are now: an __eq__ may change it)
        if (!t->kind->entry(t->of, i, &k, value) || py_hash(k, as) != h)
            continue;
        const bool same = item_equal(key, k);
        if (same || raised())
            return !raised();
    }
    return false;
}
// The key in it that is equal to `key`, as it holds it
bool typed_key(const TypedTable* t, const Any& key, Any& held, const char* as)
{
    const std::int64_t h = py_hash(key, as);
    if (raised())
        return false;
    for (std::int64_t i = 0; i < t->kind->places(t->of); i++) {
        if (!t->kind->entry(t->of, i, &held, nullptr) || py_hash(held, as) != h)
            continue;
        const bool same = item_equal(key, held);
        if (same || raised())
            return !raised();
    }
    return false;
}
// d[key] = v, s.add(key): a key that is there stays the object it was, as in CPython
void typed_put(const TypedTable* t, const Any& key, const Any& v, const char* as)
{
    if (t->kind->fits(key, v))
        return raised() ? void() : t->kind->put(t->of, key, v);
    if (raised())
        return;
    Any held;
    const bool there = typed_key(t, key, held, as);
    if (raised() || (there && t->kind->slot != nullptr))
        return;
    if (there && t->kind->fits(held, v))
        return raised() ? void() : t->kind->put(t->of, held, v);
    if (raised())
        return;
    const std::string what = t->kind->slot != nullptr ? type_name(key) : std::string(type_name(v)) + " at a key that is a " + type_name(key);
    return refusal(std::string("a ") + t->text + " takes no " + what + " (typed code holds it, whose hint gives the types in it)");
}
// (value: null of a set)
bool typed_take(const TypedTable* t, const Any& key, Any* value, const char* as)
{
    if (t->kind->take(t->of, key, value))
        return true;
    if (raised() || t->kind->find(t->of, key, nullptr) >= 0 || raised())
        return false;
    Any held;
    return typed_key(t, key, held, as) && t->kind->take(t->of, held, value);
}
// The key of a dict[str, Any] that `key` is: itself, a str, or the one that an object with a __hash__ and an __eq__ of
// its own (a StrEnum's member) equals, which is looked for among all. False where there is none, or an exception is
// pending (an unhashable key's, a method's).
bool sdict_key(const Any& d, const Any& key, str& out)
{
    if (key.kind() == Kind::Str) [[likely]] {
        out = str_of(key);
        return true;
    }
    const std::int64_t h = py_hash(key, "dict key");
    if (raised() || !has_table(key))
        return false;
    for (const Any& k : dict_list(d, 0)) {   // (as they are now: an __eq__ may change the dict)
        if (py_hash(k, "dict key") != h)
            continue;
        const bool same = item_equal(key, k);
        if (raised())
            return false;
        if (same) {
            out = str_of(k);
            return true;
        }
    }
    return false;
}

// Most keys are strs and small ints, whose hash and == run no code of the program and raise nothing. These find one in a
// dict of any key that no other thread reaches, at once: the hash and the position; `ask` where the general way must.
using AnyTable = snakehead::detail::HashedTable<AnyKey, Any>;
SNK_AT_ONCE AnyTable* own_table(const Any& a)
{
    if (a.type() != &DictObject<AnyKey, Any>::descriptor)
        return nullptr;
    auto* const d = static_cast<DictObject<AnyKey, Any>*>(a.object_unchecked());
    // (one that became a dict[str, Any] keeps the descriptor)
    return d->successor.word().load(std::memory_order_relaxed) == nullptr && !snakehead::detail::shared_now(d) ? &d->table : nullptr;
}
struct Place {
    std::int64_t at, hash;
};
// The table of a's class, a NamedTuple with no __hash__ and no __eq__ of its own, whose objects keep their hash; or null
const ClassTable* plain_named(const Any& a)
{
    struct Known {
        const Descriptor* type;
        const ClassTable* table;
    };
#if defined(SNAKEHEAD_MCU)
    static constinit thread_local Known known_types[2] = {};
#else
    static constinit thread_local Known known_types[16] = {};
#endif
    if (a.kind() != Kind::Class)
        return nullptr;
    Known& k = known_types[(reinterpret_cast<std::uintptr_t>(a.type()) >> 4) % std::size(known_types)];
    if (k.type != a.type()) [[unlikely]] {
        const ClassTable* const t = namedtuple_table(a);
        k = {a.type(), t != nullptr && t->hash != nullptr && !defines(a, "__hash__"_site) && !defines(a, "__eq__"_site) ? t : nullptr};
    }
    return k.table;
}

// Keys whose hash and == run no code of the program's: a str, a small int, a bool, a float, None, bytes, and a tuple or a NamedTuple of such
// values (`deep` levels). false: another key.
// The hash of a str or a bytes that has it
SNK_AT_ONCE bool hash_kept(const Any& a, std::int64_t& h)
{
    const std::int64_t kept = a.type() == &BytesObject::descriptor && a.object_unchecked() != nullptr ? static_cast<const BytesObject*>(a.object_unchecked())->kept_hash()
        : a.type() == &StrObject::descriptor && a.object_unchecked() != nullptr ? static_cast<const StrObject*>(a.object_unchecked())->kept_hash() : 0;
    h = detail::hash_seen_word(kept);
    return kept != 0;
}
// ... of an int that is its own hash
SNK_AT_ONCE bool hash_small(const Any& a, std::int64_t& h)
{
    if (a.type() != &int_type || detail::word_bits != 64 || !a.int_value().is_small())
        return false;
    constexpr std::int64_t own = std::int64_t{1} << 60;
    const std::int64_t v = a.int_value().value();
    h = v == -1 ? -2 : v;
    return v < own && v > -own;
}
bool plain_hash(const Any& a, std::int64_t& h, int deep = 6)
{
    if (a.type() == &StrObject::descriptor) {
        h = detail::hash_seen_word(detail::hash_text(str_of(a)));
        return true;
    }
    if (a.type() == &BytesObject::descriptor) {
        if (const auto* const o = static_cast<const BytesObject*>(a.object_unchecked()); o != nullptr && o->kept_hash() != 0) [[likely]]
            return h = detail::hash_seen_word(o->kept_hash()), true;
        h = detail::hash_seen_word(detail::hash_binary(bytes::of_object(static_cast<BytesObject*>(a.object()))));
        return true;
    }
    if (is_index(a)) {
        h = hash_int(a.int_value()).value();
        return true;
    }
    if (a.is_none() || a.type() == &bool_type || a.type() == &float_type) {
        const char* none = nullptr;
        return hash_of(a, &h, &none);
    }
    if (deep == 0)
        return false;
    std::uint64_t acc = snk_hash_tuple_start;
    if (a.type() == &tuple_type) {
        const auto& items = static_cast<const ListObject<Any>*>(a.object_unchecked())->items;
        for (std::size_t i = 0; i < items.size(); i++) {
            std::int64_t lane;
            if (!hash_small(items[i], lane) && !hash_kept(items[i], lane) && !plain_hash(items[i], lane, deep - 1))
                return false;
            acc = snk_hash_tuple_add(acc, lane);
        }
        h = detail::hash_seen_word(snk_hash_tuple_end(acc, items.size()));
        return true;
    }
    const ClassTable* const t = plain_named(a);
    if (t == nullptr)
        return false;
    KeptHash* const kept = t->hash(a.object());
    if (h = kept->get(); h != 0) [[likely]]
        return true;
    for (std::uint16_t i = 0; i < t->ndata; i++) {
        std::int64_t lane;
        if (!plain_hash(data_field(a, t, i), lane, deep - 1))
            return false;
        acc = snk_hash_tuple_add(acc, lane);
    }
    h = detail::hash_seen_word(snk_hash_tuple_end(acc, t->ndata));
    kept->set(h);
    return true;
}
// a == b of such values, as the items of a container are compared: 1, 0, or -1 where that is not told here
int plain_same(const Any& a, const Any& b, int deep = 6)
{
    enum Sort { other, text, binary, number, none, tuple };
    const auto sort = [](const Any& x) {
        return x.type() == &StrObject::descriptor ? text : x.type() == &BytesObject::descriptor ? binary
            : is_index(x) || x.type() == &bool_type || x.type() == &float_type ? number : x.is_none() ? none
            : x.type() == &tuple_type || plain_named(x) != nullptr ? tuple : other;
    };
    if (a.type() != b.type()) {   // (True is 1, and a NamedTuple equal to a tuple)
        const Sort x = sort(a), y = sort(b);
        return x == other || y == other || x == y ? -1 : 0;
    }
    if (a.type() == &StrObject::descriptor)
        return a.object_unchecked() == b.object_unchecked() || str_of(a).view() == str_of(b).view() ? 1 : 0;
    if (a.type() == &int_type)
        return is_index(a) && is_index(b) ? (a.same_bits(b) ? 1 : 0) : -1;
    if (a.type() == &BytesObject::descriptor)
        return a.object_unchecked() == b.object_unchecked() || byte_view(a) == byte_view(b) ? 1 : 0;
    if (a.is_none())
        return 1;
    if (a.type() == &bool_type)
        return a.bool_value() == b.bool_value() ? 1 : 0;
    if (a.type() == &float_type)
        return a.float_value() == b.float_value() || detail::same_float(a.float_value(), b.float_value()) ? 1 : 0;
    if (a.type() == &tuple_type) {
        const auto& x = static_cast<const ListObject<Any>*>(a.object_unchecked())->items;
        const auto& y = static_cast<const ListObject<Any>*>(b.object_unchecked())->items;
        if (x.size() != y.size())
            return 0;
        if (&x == &y)
            return 1;
        if (deep == 0)
            return -1;
        for (std::size_t i = 0; i < x.size(); i++)
            if (x[i].same_bits(y[i]))   // (an object is what it is, whatever its ==)
                continue;
            else if (two_small(x[i], y[i]))
                return 0;
            else
                if (const int same = plain_same(x[i], y[i], deep - 1); same != 1)
                    return same;
        return 1;
    }
    const ClassTable* const t = plain_named(a);
    if (t == nullptr)
        return -1;
    if (a.object_unchecked() == b.object_unchecked())
        return 1;
    if (const std::int64_t x = t->hash(a.object())->get(), y = t->hash(b.object())->get(); x != 0 && y != 0 && x != y)
        return 0;
    if (deep == 0)
        return -1;
    for (std::uint16_t i = 0; i < t->ndata; i++)
        if (const int same = plain_same(data_field(a, t, i), data_field(b, t, i), deep - 1); same != 1)
            return same;
    return 1;
}
[[gnu::noinline]] Place place_of_plain(const AnyTable& t, const Any& key)
{
    std::int64_t h;
    if (!plain_hash(key, h))
        return {AnyTable::ask, 0};
    return {t.find_at_once(h, [&](const AnyKey& held) { return plain_same(held.a, key); }), h};
}
// ... of a tuple, whose items are mostly small ints and strs that have their hashes
[[gnu::noinline]] Place place_of_tuple(const AnyTable& t, const Any& key)
{
    const auto& items = static_cast<const ListObject<Any>*>(key.object_unchecked())->items;
    const std::size_t n = items.size();
    std::uint64_t acc = snk_hash_tuple_start;
    for (std::size_t i = 0; i < n; i++) {
        std::int64_t lane;
        if (!hash_small(items[i], lane) && !hash_kept(items[i], lane) && !plain_hash(items[i], lane, 5)) [[unlikely]]
            return {AnyTable::ask, 0};
        acc = snk_hash_tuple_add(acc, lane);
    }
    const std::int64_t h = detail::hash_seen_word(snk_hash_tuple_end(acc, n));
    return {t.find_at_once(h, [&](const AnyKey& held) {
        if (held.a.type() != &tuple_type) [[unlikely]]
            return plain_same(held.a, key);
        const auto& x = static_cast<const ListObject<Any>*>(held.a.object_unchecked())->items;
        if (x.size() != n) [[unlikely]]
            return 0;
        for (std::size_t i = 0; i < n; i++)
            if (!x[i].same_bits(items[i]))
                if (const int same = two_small(x[i], items[i]) ? 0 : plain_same(x[i], items[i], 5); same != 1)
                    return same;
        return 1;
    }), h};
}
SNK_AT_ONCE Place place_of(const AnyTable& t, const Any& key)
{
    if (key.type() == &StrObject::descriptor) {
        const auto* const k = static_cast<const StrObject*>(key.object_unchecked());
        if (k == nullptr) [[unlikely]]
            return {AnyTable::ask, 0};
        std::int64_t h = k->kept_hash();
        if (h == 0) [[unlikely]]
            h = detail::hash_text(str_of(key));
        h = detail::hash_seen_word(h);
        return {t.find_at_once(h, [&](const AnyKey& held) {
            if (held.a.type() != &StrObject::descriptor) [[unlikely]]
                return held.a.type() == &int_type ? 0 : -1;
            const auto* const x = static_cast<const StrObject*>(held.a.object_unchecked());
            if (x == k) [[likely]]
                return 1;
            return x != nullptr && x->size == k->size && std::memcmp(x->data(), k->data(), k->size) == 0 ? 1 : 0;
        }), h};
    }
    if (key.type() == &int_type && detail::word_bits == 64) {
        const Int k = key.int_value();
        const std::int64_t v = k.is_small() ? k.value() : std::numeric_limits<std::int64_t>::max();
        constexpr std::int64_t own = std::int64_t{1} << 60;   // (within it, an int is its own hash, but for -1)
        if (v < own && v > -own) [[likely]] {
            const std::int64_t h = v == -1 ? -2 : v;
            return {t.find_at_once(h, [&](const AnyKey& held) {
                if (held.a.type() == &int_type) [[likely]]
                    return held.a.same_bits(key) ? 1 : 0;
                return held.a.type() == &StrObject::descriptor ? 0 : -1;
            }), h};
        }
    }
    if (key.type() == &tuple_type)
        return place_of_tuple(t, key);
    if (key.kind() == Kind::Type)
        if (std::int64_t h = 0; plain_hash(key, h))
            return {t.find_at_once(h, [&](const AnyKey& held) {
                return held.a.kind() == Kind::Type ? (held.a.type_value() == key.type_value() ? 1 : -1) : held.a.type() == &StrObject::descriptor || held.a.type() == &int_type ? 0 : -1;
            }), h};
    if (by_identity(key)) {
        const Object* const k = key.object_unchecked();
        const std::int64_t h = seen(snakehead::identity_hash(k));
        return {t.find_at_once(h, [&](const AnyKey& held) {
            if (held.a.type() == key.type()) [[likely]]
                return held.a.object_unchecked() == k ? 1 : 0;
            return held.a.type() == &StrObject::descriptor || held.a.type() == &int_type ? 0 : -1;
        }), h};
    }
    return place_of_plain(t, key);
}
// d[key] = v at its place there; v may be an object made since the dict was
void put_at(AnyTable& t, const Place& p, const Any& key, const Any& v)
{
    (void)stored(&t, v);
    if (p.at >= 0) [[likely]] {
        Any& slot = t.entries.in_place(static_cast<std::size_t>(p.at)).value;
        detail::dropping(slot);
        slot = v;
        return;
    }
    (void)stored(&t, key);
    (void)t.put(-1, static_cast<std::uint64_t>(p.hash), AnyKey{key}, v);
}

// d[key]'s value, or none; an unhashable key is an error
std::optional<Any> dict_find(const Any& d, const Any& key)
{
    if (const AnyTable* const t = own_table(d))
        if (const Place p = place_of(*t, key); p.at != AnyTable::ask)
            return p.at < 0 ? std::nullopt : std::optional<Any>(t->entries[static_cast<std::size_t>(p.at)].value);
    return on_dict(d, either{[&](const ADict& own) {
                                 const std::optional<Any> v = own.found(AnyKey{key});
                                 return v || raised() || !meets_successor(d) ? v : dict_find(d, key);
                             },
                             [&](const dict<str, Any>& strs) {
                                 str k;
                                 return sdict_key(d, key, k) ? strs.found(k) : std::nullopt;
                             },
                             [&](TypedTable* t) {
                                 Any v;
                                 return typed_find(t, key, &v, "dict key") ? std::optional<Any>(v) : std::nullopt;
                             }});
}

void dict_set(const Any& d, const Any& key, const Any& v)
{
    if (AnyTable* const t = own_table(d))
        if (const Place p = place_of(*t, key); p.at != AnyTable::ask)
            return put_at(*t, p, key, v);
    if (const auto own = own_dict(d)) {
        own->set(AnyKey{key}, v);
        if (raised() || !meets_successor(d))
            return;
    }
    const auto strs = strs_of(d);
    if (!strs)
        return typed_put(typed_of(d), key, v, "dict key");
    str k;
    const bool there = sdict_key(d, key, k);
    if (raised())
        return;
    if (!there)
        return type_error(std::string("this dict takes str keys only, not ") + type_name(key) + ": typed code holds it as a dict[str, Any] (give typed code dict(...) of it)");
    strs->set(k, v);
}

bool dict_del(const Any& d, const Any& key)
{
    if (const auto own = own_dict(d)) {
        if (dict_len(d) == 0)
            (void)py_hash(key, "dict key");   // (an empty dict's pop() asks for none, its del does)
        if (raised())
            return true;   // (the caller finds it pending)
        const Any was = own->pop(AnyKey{key}, unbound());
        if (raised() || was.type() != &unbound_desc)
            return true;
        if (!meets_successor(d))
            return false;
    }
    const auto strs = strs_of(d);
    if (Any was; !strs)
        return typed_take(typed_of(d), key, &was, "dict key") || raised();
    str k;
    if (!sdict_key(d, key, k) || !strs->contains(k))
        return raised();   // (pending: the caller finds it)
    strs->erase(k);
    return true;
}

// its keys (0), values (1) or (key, value) tuples (2), as a list
list<Any> dict_list(const Any& d, int what)
{
    list<Any> out;
    auto add = [&](const Any& k, const Any& v) {
        if (what == 0)
            out.append(k);
        else if (what == 1)
            out.append(v);
        else
            out.append(tuple_any(list<Any>{k, v}));
    };
    const bool again = on_dict(d, either{[&](const ADict& own) {
                                             for (auto [k, v] : own.stable().items())
                                                 add(k.a, v);
                                             return out.size() == Int(0) && meets_successor(d);
                                         },
                                         [&](const dict<str, Any>& strs) {
                                             for (auto [k, v] : strs.stable().items())
                                                 add(of_str(k), v);
                                             return false;
                                         },
                                         [&](TypedTable* t) {
                                             Any k, v;
                                             for (std::int64_t i = 0, n = t->kind->places(t->of); i < n; i++)
                                                 if (t->kind->entry(t->of, i, &k, &v))
                                                     add(k, v);
                                             return false;
                                         }});
    return again ? dict_list(d, what) : out;
}

void key_error(const Any& key) { detail::raise_key_of(AnyKey{key}); }

// -- sets: the table --

constexpr std::uint64_t LINEAR_PROBES = 9;

void table_reset(SetObj* s, std::uint64_t size)
{
    s->table.assign_zero(static_cast<std::size_t>(size));   // (SetSlot{})
    s->mask = size - 1;
    s->tables++;
}

// s gets a table of the mask `now`: a search under way starts again, but for a table of eight slots in
// place of another, which CPython keeps in the set itself (there only the slot compared tells)
void table_moved(SetObj* s, std::uint64_t now) { s->tables += s->mask != 7 || now != 7 ? 1 : 0; }

SetObj* new_set(std::uint64_t size = 8)
{
    SetObj* s = make<SetObj>();
    table_reset(s, size);
    return s;
}

// a new set as a frozenset where `like` is one, as a frozenset's operations give
Any set_like(const Any& like, SetObj* s) { return Any::of_object(is_frozenset(like) ? &frozenset_desc : &SetObj::descriptor, s); }
Any set_any(SetObj* s) { return Any::of_object(&SetObj::descriptor, s); }

// Whether slot j still holds what e, a copy taken before an __eq__ ran, says.
bool slot_kept(const SetObj* s, std::uint32_t tables, std::uint64_t j, const SetSlot& e)
{
    if (s->tables != tables)
        return false;
    const SetSlot& now = s->table[static_cast<std::size_t>(j)];
    return now.live() && now.hash == e.hash && AnyKey{now.key}.unchanged(AnyKey{e.key});
}

// In a program with threads (SPEC.md 5.3 T7) a set's table is read and changed under the set's lock alone,
// and no code of the program runs under it: set_seek() lets it go for each comparison and looks at
// the slot again after, by the rule that CPython has for an __eq__ that changes the set.

// Typed code may take a set of dynamic code's at any moment (become, under the lock), which leaves its table empty and names the
// typed one that it is now. So each operation that has the lock asks whether that came before it, and is done on that one then.
// f(whether key (hash h) is there, its slot or the free one that ends the search, the last dummy passed
// or -1), under the lock; not called with an exception pending. To add, an equal element ends the
// search first, as in CPython's set_add_entry.
template <class F>
void set_seek(SetObj* s, const Any& key, std::int64_t h, bool adding, F&& f)
{
    std::optional<SetSlot> asked;   // the element compared last, of slot j; none: from the start
    bool same = false;
    std::uint32_t tables = 0;
    std::uint64_t perturb = 0, i = 0, j = 0;
    std::int64_t freeslot = -1;
    for (;;) {
        {
            const Locked hold(s);
            const bool kept = asked && slot_kept(s, tables, j, *asked);
            if (asked && same && (kept || adding)) {
                f(true, j, std::int64_t{-1});
                return;
            }
            const std::uint64_t mask = s->mask;
            const auto step = [&] {
                if (j < (i + LINEAR_PROBES <= mask ? i + LINEAR_PROBES : i)) {
                    j++;
                    return;
                }
                perturb >>= 5;
                i = j = (i * 5 + 1 + perturb) & mask;
            };
            if (kept) {
                step();
            } else {   // (the table made anew, or the slot changed: again from the start)
                tables = s->tables;
                perturb = static_cast<std::uint64_t>(h);
                i = j = perturb & mask;
                freeslot = -1;
            }
            asked.reset();
            while (!asked) {
                const SetSlot& e = s->table[static_cast<std::size_t>(j)];
                if (e.empty()) {
                    if (freeslot >= 0 && !s->table[static_cast<std::size_t>(freeslot)].dummy()) {   // an __eq__ took it
                        perturb = static_cast<std::uint64_t>(h);
                        i = j = perturb & mask;
                        freeslot = -1;
                        continue;
                    }
                    f(false, j, freeslot);
                    return;
                }
                if (e.live() && e.hash == h) {
                    if (two_small(e.key, key) ? e.key.int_value().value() == key.int_value().value()
                                              : key.type() == &StrObject::descriptor && e.key.type() == key.type() && e.key.object_unchecked() == key.object_unchecked()) {
                        f(true, j, std::int64_t{-1});   // (the same small int, the same str: no code of the program's to ask)
                        return;
                    }
                    asked = e;
                    break;
                }
                if (e.dummy())
                    freeslot = static_cast<std::int64_t>(j);
                step();
            }
        }
        same = item_equal(asked->key, key);
        if (raised())
            return;
    }
}

// Whether a small int or a str is in the table, by set_seek's own steps: 1 or 0; -1 where an element with the hash is to be
// asked whether it is equal
inline int set_peek_now(const SetObj* s, const Any& key, std::int64_t h)   // (under the lock)
{
    const std::uint64_t mask = s->mask;
    std::uint64_t perturb = static_cast<std::uint64_t>(h), i = perturb & mask, j = i;
    for (;;) {
        const SetSlot& e = s->table[static_cast<std::size_t>(j)];
        if (e.empty())
            return 0;
        if (e.live() && e.hash == h) {
            if (two_small(e.key, key)) {
                if (e.key.int_value().value() == key.int_value().value())
                    return 1;
            } else if (e.key.type() == key.type() && e.key.type() == &StrObject::descriptor) {
                if (e.key.object_unchecked() == key.object_unchecked() || str_of(e.key).view() == str_of(key).view())
                    return 1;
            } else {
                return -1;
            }
        }
        if (j < (i + LINEAR_PROBES <= mask ? i + LINEAR_PROBES : i)) {
            j++;
        } else {
            perturb >>= 5;
            i = j = (i * 5 + 1 + perturb) & mask;
        }
    }
}
int set_peek(SetObj* s, const Any& key, std::int64_t h)
{
    const LockedRead hold(s);
    return s->gone_to() != nullptr ? -1 : set_peek_now(s, key, h);
}
bool set_has_h(SetObj* s, const Any& key, std::int64_t h)
{
    if (const int at = set_peek(s, key, h); at >= 0) [[likely]]
        return at != 0;
    bool there = false;
    const TypedTable* now = nullptr;
    set_seek(s, key, h, false, [&](bool found, std::uint64_t, std::int64_t) {
        there = found;
        now = s->gone_to();
    });
    return now != nullptr ? typed_find(now, key, nullptr, "set element") : there;
}
// The hash by which `in`, discard() and remove() look: a set is no element, but is looked for as the frozenset of its
// elements, as in CPython
std::int64_t looked_hash(const Any& key)
{
    if (!is_set(key) || is_frozenset(key))
        return py_hash(key, "set element");
    for (;;) {
        const SetObj* const s = set_read(key);
        const std::int64_t h = elements_hash(s);
        if (s->gone_to() == nullptr)
            return h;
    }
}
bool set_has(SetObj* s, const Any& key)
{
    const std::int64_t h = looked_hash(key);
    return !raised() && set_has_h(s, key, h);
}

std::int64_t set_len(const SetObj* s)
{
    const TypedTable* now = nullptr;
    {
        const LockedRead hold(s);
        now = s->gone_to();
        if (now == nullptr) [[likely]]
            return s->used;
    }
    return now->kind->size(now->of);
}
std::int64_t set_size(const Any& a)
{
    return on_set(a, either{[](SetObj* s) { return set_len(s); }, [](TypedTable* t) { return t->kind->size(t->of); }});
}
SetObj* set_read(const Any& a)
{
    return on_set(a, either{[](SetObj* s) { return s; },
                            [](TypedTable* t) {   // (slot for slot: its order is the typed one's)
                                SetObj* const s = make<SetObj>();
                                const std::int64_t n = t->kind->places(t->of);
                                table_reset(s, static_cast<std::uint64_t>(n));
                                for (std::int64_t i = 0; i < n; i++) {
                                    std::int64_t h = 0;
                                    const int state = t->kind->slot(t->of, i, &h);
                                    Any key;
                                    if (state == 0 || (state == 1 && !t->kind->entry(t->of, i, &key, nullptr)))
                                        continue;
                                    s->table.in_place(static_cast<std::size_t>(i)) = state == 1 ? SetSlot{stored(s, key), h} : SetSlot{Any(), -1};
                                    s->fill++;
                                    s->used += state == 1 ? 1 : 0;
                                }
                                return s;
                            }});
}
bool set_holds(const Any& a, const Any& key)
{
    return on_set(a, either{[&](SetObj* s) { return set_has(s, key); }, [&](TypedTable* t) { return typed_find(t, key, nullptr, "set element"); }});
}

void insert_clean(detail::HeapVec<SetSlot>& t, std::uint64_t mask, const Any& key, std::int64_t h)
{
    const std::size_t at = detail::set_clean_slot(mask, h, [&](std::size_t j) { return t[j].empty(); });
    t.in_place(at) = SetSlot{stored(&t, key), h};
}

void set_resize(SetObj* s, std::int64_t minused)
{
    std::uint64_t size = 8;
    while (size <= static_cast<std::uint64_t>(minused))
        size <<= 1;
    if (size == 8 && s->mask == 7 && s->fill == s->used)
        return;   // no dummies, so nothing to do
    detail::HeapVec<SetSlot> table;
    table.assign_zero(static_cast<std::size_t>(size));
    for (const SetSlot& e : s->table)
        if (e.live())
            insert_clean(table, size - 1, e.key, e.hash);
    s->table.swap(table);
    table_moved(s, size - 1);
    s->mask = size - 1;
    s->fill = s->used;
}

void set_add_h(SetObj* s, const Any& key, std::int64_t h)
{
    (void)stored(s, key);   // (published before the lock is taken; and again, as an __eq__ may have shared the set)
    const TypedTable* now = nullptr;
    set_seek(s, key, h, true, [&](bool found, std::uint64_t at, std::int64_t dummy) {
        now = s->gone_to();
        if (found || now != nullptr)
            return;
        s->table.in_place(static_cast<std::size_t>(dummy >= 0 ? static_cast<std::uint64_t>(dummy) : at)) = SetSlot{stored(s, key), h};
        s->used++;
        if (dummy >= 0)
            return;
        s->fill++;
        if (static_cast<std::uint64_t>(s->fill) * 5 >= s->mask * 3)
            set_resize(s, s->used > 50000 ? s->used * 2 : s->used * 4);
    });
    if (now != nullptr)
        typed_put(now, key, Any(), "set element");
}

// The same for a key that no element of s equals, of a set that no other thread knows yet: it goes to the place set_seek finds.
// An element with the key's own hash is still asked, as CPython asks it.
void set_add_new(SetObj* s, const Any& key, std::int64_t h)
{
    const std::uint64_t mask = s->mask;
    std::uint64_t perturb = static_cast<std::uint64_t>(h), i = perturb & mask, j = i;
    for (;;) {
        const SetSlot& e = s->table[static_cast<std::size_t>(j)];
        if (e.empty())
            break;
        if (e.hash == h || e.dummy())
            return set_add_h(s, key, h);
        if (j < (i + LINEAR_PROBES <= mask ? i + LINEAR_PROBES : i)) {
            j++;
        } else {
            perturb >>= 5;
            i = j = (i * 5 + 1 + perturb) & mask;
        }
    }
    s->table.in_place(static_cast<std::size_t>(j)) = SetSlot{stored(s, key), h};
    s->used++;
    s->fill++;
    if (static_cast<std::uint64_t>(s->fill) * 5 >= mask * 3)
        set_resize(s, s->used > 50000 ? s->used * 2 : s->used * 4);
}

void set_add(SetObj* s, const Any& key)
{
    if (two_small(key, key)) {
        set_add_h(s, key, hash_int(key.int_value()).value());
        return;
    }
    const std::int64_t h = py_hash(key, "set element");
    if (raised())
        return;
    set_add_h(s, key, h);
}

bool set_discard_h(SetObj* s, const Any& key, std::int64_t h)
{
    bool there = false;
    const TypedTable* now = nullptr;
    set_seek(s, key, h, false, [&](bool found, std::uint64_t at, std::int64_t) {
        there = found;
        now = s->gone_to();
        if (!found)
            return;
        SetSlot& e = s->table.in_place(static_cast<std::size_t>(at));
        detail::dropping(e.key);
        e = SetSlot{Any(), -1};
        s->used--;
    });
    return now != nullptr ? typed_take(now, key, nullptr, "set element") : there;
}

bool set_discard(SetObj* s, const Any& key)
{
    const std::int64_t h = looked_hash(key);
    return !raised() && set_discard_h(s, key, h);
}

// its elements and their hashes, in the table's order
list<Any> set_list(SetObj* s)
{
    list<Any> out;
    const TypedTable* now = nullptr;
    {
        const LockedRead hold(s);
        now = s->gone_to();
        for (const SetSlot& e : s->table)
            if (e.live())
                out.append(e.key);
    }
    if (Any key; now != nullptr)
        for (std::int64_t i = 0, n = now->kind->places(now->of); i < n; i++)
            if (now->kind->entry(now->of, i, &key, nullptr))
                out.append(key);
    return out;
}

// fn(key, hash) of each element, in the table's order, until it gives false or raises; the table as
// it is at each step (fn may change it), as CPython's set_next reads it
template <class F>
void set_each(SetObj* s, F fn, std::uint64_t from = 0)
{
    for (std::uint64_t i = from;; i++) {
        SetSlot e;
        const TypedTable* now = nullptr;
        {
            const LockedRead hold(s);
            now = s->gone_to();
            if (now == nullptr) [[likely]] {
                while (i <= s->mask && !s->table[static_cast<std::size_t>(i)].live())
                    i++;
                if (i > s->mask)
                    return;
                e = s->table[static_cast<std::size_t>(i)];
            }
        }
        if (now != nullptr) {   // (it kept the slots)
            const auto n = static_cast<std::uint64_t>(now->kind->places(now->of));
            while (i < n && (now->kind->slot(now->of, static_cast<std::int64_t>(i), &e.hash) != 1
                             || !now->kind->entry(now->of, static_cast<std::int64_t>(i), &e.key, nullptr)))
                i++;
            if (i >= n)
                return;
        }
        if constexpr (std::is_same_v<decltype(fn(e.key, e.hash)), bool>) {
            if (!fn(e.key, e.hash))
                return;
        } else
            fn(e.key, e.hash);
        if (raised())
            return;
    }
}

void set_clear(SetObj* s)
{
    const TypedTable* now = nullptr;
    {
        const Locked hold(s);
        now = s->gone_to();
        for (const SetSlot& e : s->table)
            if (e.live())
                detail::dropping(e.key);
        table_reset(s, 8);
        s->fill = 0;
        s->used = 0;
    }
    if (now != nullptr)
        now->kind->clear(now->of);
}

void set_merge(SetObj* so, SetObj* other)
{
    if (so == other)
        return;
    if (const LockedPair hold(so, other); so->gone_to() == nullptr && other->gone_to() == nullptr) [[likely]] {
        if (other->used == 0)
            return;
        if ((so->fill + other->used) * 5 >= static_cast<std::int64_t>(so->mask) * 3)
            set_resize(so, (so->used + other->used) * 2);
        if (so->fill == 0) {   // (no element to compare with)
            if (so->mask == other->mask && other->fill == other->used) {   // the same size and no dummies: the slots copied
                for (std::uint64_t i = 0; i <= other->mask; i++)
                    if (const SetSlot& e = other->table[static_cast<std::size_t>(i)]; e.live())
                        so->table.in_place(static_cast<std::size_t>(i)) = SetSlot{stored(so, e.key), e.hash};
                so->fill = other->fill;
            } else {
                for (const SetSlot& e : other->table)
                    if (e.live())
                        insert_clean(so->table, so->mask, e.key, e.hash);
                so->fill = other->used;
            }
            so->used = other->used;
            return;
        }
    }
    set_each(other, [&](const Any& k, std::int64_t h) { set_add_h(so, k, h); });
}

SetObj* set_copy(SetObj* s)
{
    SetObj* r = new_set();
    set_merge(r, s);
    return r;
}

Any make_iter(const Any& v, bool stepped);

// Set by walked() alone, for sum(), min(), max() and `in` over an iterator: every reference above that loop is in a root, so that the
// loop may take safe points with what it holds itself. The loop takes it back before it runs any code of the program's.
constinit thread_local bool above_rooted = false;

// fn(x) of each value of an iterable until it gives false or an exception is pending. An iterator's come one at a time, so that
// what it does and what fn does alternate as in CPython, with no list between
template <class F>
void each_value(const Any& v, F fn)
{
    // (typed code's list, read live: a __hash__ may change it)
    if (is_iter(v) || is_field_list(v) || (has_table(v) && !is_tuple(v) && has_method(v, "__iter__"_site))) {
        const Any it = is_iter(v) ? v : make_iter(v, true);
        if (raised())
            return;
        for (Any x; next_of(it, x);)
            if (!fn(x) || raised())
                return;
        return;
    }
    const list<Any> items = values_of(v);
    if (raised())
        return;
    for (const Any& x : items)
        if (!fn(x) || raised())
            return;
}

// room for n elements more, as set_update_dict makes it
void set_expect(SetObj* s, std::int64_t n)
{
    const Locked hold(s);
    if (s->gone_to() != nullptr)
        return;
    if ((s->fill + n) * 5 >= static_cast<std::int64_t>(s->mask) * 3)
        set_resize(s, (s->used + n) * 2);
}

// s.update(other): another set's table merged, a dict's keys, or an iterable's values
void set_update(SetObj* s, const Any& other)
{
    if (is_set(other)) {
        set_merge(s, set_read(other));
        return;
    }
    if (const auto own = own_dict(other)) {   // (set_update_dict: by the hashes the dict keeps)
        const ADict from = own->stable();
        if (!meets_successor(other)) {
            const auto& d = from.object()->table;
            set_expect(s, d.used);
            for (std::size_t i = 0; i < d.entries.size() && !raised(); ++i)
                if (d.entries[i].live) {
                    const Any k = d.entries[i].key.a;
                    set_add_h(s, k, d.entries[i].hash);
                    if (raised())
                        return;
                }
            return;
        }
    }
    if (is_dict(other))
        set_expect(s, dict_len(other));
    each_value(other, [&](const Any& x) { return set_add(s, x), true; });
}

bool items_here(const Any& a);
const ListObject<Any>* items_in(const Any& a);
// A new set of the first of n small ints and strs, `begun` of them, until it has five elements: the table of eight slots, which
// the fifth replaces, is on the stack. null: another value is among them
SetObj* set_begun(const Any* items, std::size_t n, std::size_t& begun)
{
    struct {
        Any key;
        std::int64_t hash;
        bool live;
    } small[8] = {};
    std::size_t i = 0, used = 0;
    for (; i < n && used < 5; i++) {
        const Any& x = items[i];
        const bool number = two_small(x, x);
        if (!number && x.type() != &StrObject::descriptor)
            return nullptr;
        const std::int64_t h = number ? hash_int(x.int_value()).value() : py_hash(x, "set element");
        std::uint64_t perturb = static_cast<std::uint64_t>(h), at = perturb & 7;
        bool there = false;
        for (; small[at].live && !there;) {
            const Any& own = small[at].key;
            there = small[at].hash == h && own.type() == x.type()
                    && (number ? own.int_value().value() == x.int_value().value() : own.object_unchecked() == x.object_unchecked() || str_of(own).view() == str_of(x).view());
            if (!there) {
                perturb >>= 5;
                at = (at * 5 + 1 + perturb) & 7;
            }
        }
        if (there)
            continue;
        small[at] = {x, h, true};
        used++;
    }
    begun = i;
    SetObj* const s = make<SetObj>();
    table_reset(s, used == 5 ? 32 : 8);
    for (std::size_t k = 0; k < 8; k++)
        if (small[k].live) {
            if (used == 5)
                insert_clean(s->table, 31, small[k].key, small[k].hash);
            else
                s->table.in_place(k) = SetSlot{stored(s, small[k].key), small[k].hash};
        }
    s->used = s->fill = static_cast<decltype(s->fill)>(used);
    return s;
}
SetObj* set_of(const Any& iterable)
{
    std::size_t begun = 0;
    SetObj* const few = items_here(iterable) ? set_begun(items_in(iterable)->items.begin(), items_in(iterable)->items.size(), begun) : nullptr;
    SetObj* s = few != nullptr ? few : new_set();
    if (items_here(iterable)) {
        for (std::size_t i = begun; items_here(iterable) && i < items_in(iterable)->items.size(); i++) {   // (a __hash__ may change it)
            const Any x = items_in(iterable)->items[i];
            const std::int64_t h = two_small(x, x) ? hash_int(x.int_value()).value() : py_hash(x, "set element");
            if (raised())
                return s;
            set_add_new(s, x, h);
            if (raised())
                return s;
        }
        if (items_here(iterable))
            return s;
    }
    set_update(s, iterable);
    return s;
}

Any set_pop(SetObj* s)
{
    const TypedTable* now = nullptr;
    {
        const Locked hold(s);
        now = s->gone_to();
        if (s->used != 0) {
            std::uint64_t e = s->finger & s->mask;
            while (!s->table[static_cast<std::size_t>(e)].live())
                e = e + 1 > s->mask ? 0 : e + 1;
            const Any key = s->table[static_cast<std::size_t>(e)].key;
            detail::dropping(key);
            s->table.in_place(static_cast<std::size_t>(e)) = SetSlot{Any(), -1};
            s->used--;
            s->finger = e + 1;
            return key;
        }
    }
    if (Any key; now != nullptr && now->kind->pop(now->of, &key))
        return key;
    return detail::raise_key_of(str("pop from an empty set")), Any();
}

bool contains_any(const Any& c, const Any& x);

bool set_isdisjoint(SetObj* so, const Any& other)
{
    if (is_set(other)) {
        SetObj *a = so, *b = set_read(other);
        if (a == b)
            return set_len(so) == 0;
        if (set_len(b) > set_len(a))
            std::swap(a, b);
        bool none = true;
        set_each(b, [&](const Any& k, std::int64_t h) { return none = !set_has_h(a, k, h); });
        return none;
    }
    bool none = true;
    each_value(other, [&](const Any& k) { return none = !set_has(so, k); });
    return none && !raised();
}

// r: a new set of walked's elements that are in `other`, or that are not, as long as they are small ints and strs that
// meet no other kind of the same hash, so that none of the program's code runs: up to the slot given back.
std::uint64_t set_sifted(SetObj*& r, const SetObj* walked, const SetObj* other, bool in)
{
    if (detail::shared_now(walked) || detail::shared_now(other) || walked->table.size() > detail::set_scratch_most) {
        r = new_set();
        return 0;
    }
    detail::SetScratch<128> found(static_cast<std::size_t>(walked->used));   // (the places in walked)
    std::size_t n = 0;
    std::uint64_t i = 0;
    for (; i <= walked->mask; i++) {
        const SetSlot& e = walked->table[static_cast<std::size_t>(i)];
        if (!e.live())
            continue;
        if (!two_small(e.key, e.key) && e.key.type() != &StrObject::descriptor)
            break;
        const int there = set_peek_now(other, e.key, e.hash);
        if (there < 0)
            break;
        if ((there != 0) == in)
            found[n++] = static_cast<std::uint32_t>(i);
    }
    const std::size_t size = detail::set_grown_size(n);
    r = new_set(size);
    detail::set_grown(n, [&](std::size_t k) { return walked->table[found[k]].hash; }, [&](std::size_t k) {
        const SetSlot& e = walked->table[found[k]];
        insert_clean(r->table, size - 1, e.key, e.hash);
    });
    r->used = r->fill = static_cast<decltype(r->fill)>(n);
    return i;
}

// set_or: a new set, a copy of so and then o's elements. The table that o's elements need is there from the start, with so's in the
// order in which they would come out of the copy.
SetObj* set_union(SetObj* so, SetObj* o)
{
    const bool alone = !detail::shared_now(so) && !detail::shared_now(o);
    const auto mine = static_cast<std::uint64_t>(alone ? so->used : 0), both = mine + static_cast<std::uint64_t>(alone ? o->used : 0);
    const std::size_t copy = detail::set_too_full(mine, 8) ? detail::set_table_size(mine * 2) : 8;
    if (so == o || mine == 0 || both == mine || !detail::set_too_full(both, copy) || so->table.size() > detail::set_scratch_most) {
        SetObj* const u = set_copy(so);
        if (so != o && !raised())
            set_merge(u, o);
        return u;
    }
    const std::size_t size = detail::set_table_size(both * 2);
    SetObj* const u = new_set(size);
    const auto take = [&](const SetSlot& e) { insert_clean(u->table, size - 1, e.key, e.hash); };
    if (so->table.size() == copy && so->fill == so->used) {   // (the copy is slot for slot)
        for (const SetSlot& e : so->table)
            if (e.live())
                take(e);
    } else {
        detail::SetScratch<128> order(static_cast<std::size_t>(mine));   // (the places in so)
        detail::SetScratch<256> table(copy);
        std::size_t n = 0;
        for (std::size_t i = 0; i < so->table.size(); i++)
            if (so->table[i].live())
                order[n++] = static_cast<std::uint32_t>(i);
        detail::set_lie(copy, n, order, table, [&](std::uint32_t i) { return so->table[i].hash; });
        for (std::size_t k = 0; k < n; k++)
            take(so->table[order[k]]);
    }
    u->used = u->fill = so->used;
    set_each(o, [&](const Any& k, std::int64_t h) { set_add_new(u, k, h); });
    return u;
}

SetObj* set_intersection(SetObj* so, const Any& other)
{
    if (is_set(other) && set_read(other) == so)
        return set_copy(so);
    SetObj* r = nullptr;
    if (is_set(other)) {
        SetObj* a = so;
        SetObj* b = set_read(other);
        if (set_len(b) > set_len(a))
            std::swap(a, b);
        const std::uint64_t from = set_sifted(r, b, a, true);
        set_each(b, [&](const Any& k, std::int64_t h) {
            if (set_has_h(a, k, h) && !raised())
                set_add_new(r, k, h);
        }, from);
        return r;
    }
    r = new_set();
    each_value(other, [&](const Any& k) {
        const std::int64_t h = py_hash(k, nullptr);
        if (raised() || !set_has_h(so, k, h) || raised())
            return true;
        set_add_h(r, k, h);
        return set_len(r) < set_len(so);
    });
    return r;
}

void set_difference_update(SetObj* so, const Any& other)
{
    if (is_set(other) && set_read(other) == so) {
        set_clear(so);
        return;
    }
    if (is_set(other)) {
        SetObj* o = set_read(other);
        if ((set_len(o) >> 3) > set_len(so))
            o = set_intersection(so, other);
        if (raised())
            return;
        set_each(o, [&](const Any& k, std::int64_t h) { set_discard_h(so, k, h); });
    } else {
        each_value(other, [&](const Any& k) { return set_discard(so, k), true; });
    }
    if (raised())
        return;
    const Locked hold(so);   // (of one that typed code took, an empty table)
    if (static_cast<std::uint64_t>(so->fill - so->used) <= so->mask / 4)
        return;
    set_resize(so, so->used > 50000 ? so->used * 2 : so->used * 4);
}

SetObj* set_difference(SetObj* so, const Any& other)
{
    std::int64_t other_size = -1;
    if (is_set(other))
        other_size = set_size(other);
    else if (is_dict(other))
        other_size = dict_len(other);
    if (other_size < 0 || (set_len(so) >> 2) > other_size) {
        SetObj* r = set_copy(so);
        if (raised())
            return r;
        set_difference_update(r, other);
        return r;
    }
    SetObj* r = nullptr;
    SetObj* const o = is_set(other) ? set_read(other) : nullptr;
    const std::uint64_t from = o != nullptr ? set_sifted(r, so, o, false) : 0;
    if (o == nullptr)
        r = new_set();
    set_each(so, [&](const Any& k, std::int64_t h) {
        const bool in = o != nullptr ? set_has_h(o, k, h) : contains_any(other, k);
        if (raised())
            return;
        if (!in)
            set_add_new(r, k, h);
    }, from);
    return r;
}

void set_symmetric_difference_update(SetObj* so, const Any& other)
{
    if (is_set(other) && set_read(other) == so) {
        set_clear(so);
        return;
    }
    if (is_dict(other)) {   // its keys in its order
        for (const Any& k : dict_list(other, 0)) {
            const std::int64_t h = py_hash(k, "set element");
            if (raised())
                return;
            if (!set_discard_h(so, k, h) && !raised())
                set_add_h(so, k, h);
            if (raised())
                return;
        }
        return;
    }
    SetObj* o = is_set(other) ? set_read(other) : set_of(other);
    if (raised())
        return;
    set_each(o, [&](const Any& k, std::int64_t h) {
        if (!set_discard_h(so, k, h) && !raised())
            set_add_h(so, k, h);
    });
}

SetObj* set_symmetric_difference(SetObj* so, const Any& other)
{
    SetObj* r = new_set();
    set_update(r, other);
    if (raised())
        return r;
    set_symmetric_difference_update(r, set_any(so));
    return r;
}

bool set_issubset(SetObj* so, const Any& other)
{
    if (!is_set(other))
        return set_intersection(so, other)->used == set_len(so);
    SetObj* o = set_read(other);
    if (set_len(so) > set_len(o))
        return false;
    if (!snakehead::detail::shared_now(so) && !snakehead::detail::shared_now(o)) {   // (small ints and strs: no code runs)
        bool asks = false;
        for (const SetSlot& e : so->table)
            if (e.live()) {
                const int at = set_peek_now(o, e.key, e.hash);
                if (at == 0)
                    return false;
                if (at < 0) {
                    asks = true;
                    break;
                }
            }
        if (!asks)
            return true;
    }
    bool all = true;
    set_each(so, [&](const Any& k, std::int64_t h) { return all = set_has_h(o, k, h); });
    return all;
}

bool set_issuperset(SetObj* so, const Any& other)
{
    if (is_set(other))
        return set_issubset(set_read(other), set_any(so));
    bool all = true;
    each_value(other, [&](const Any& k) { return all = set_has(so, k); });
    return all && !raised();
}

// -- ranges and iterators --

std::uint64_t range_len(const RangeObj* r) { return range_count(r->start, r->stop, r->step); }

// an iterator over the values of a list (or a tuple: its list of Anys), read live
Any seq_iter(const Any& items)
{
    SeqIter* it = make<SeqIter>();
    it->items = stored_new(it, items);
    return Any::of_object(&SeqIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(it)));
}

Any new_iter(const list<Any>& items) { return seq_iter(list_any(items)); }

// the next value of an iterator: false at its end, or with an exception pending (a generator's)
bool next_of(const Any& it, Any& out) { return dyn_iter(it)->next(out); }
// Whether a list can hold what the iterator still gives, as far as that is known: false, with the error pending (range_fits)
bool left_fits(const Any& it) { return it.type() != &RangeIter::descriptor || range_fits(static_cast<const RangeIter*>(dyn_iter(it))->left); }

std::int64_t length(const Any& a);

void SeqIter::check_size()
{
    if (length(source) == load(size))
        return;
    store(size, std::int64_t{-1});   // (from now on too)
    const bool set = is_set(source);
    return raise_built(FaultKind::RuntimeError, [&] { return std::string(set ? "Set" : "dictionary") + " changed size during iteration"; });
}

bool EnumIter::next(Any& out)
{
    Any v;
    if (!next_of(it, v))
        return false;
    const Any at = load(n);
    out = tuple_any(list<Any>{at, v});
    store(n, stored(this, Any::of_int(at.int_value() + Int(1))));
    return true;
}

// zip() and map() with strict=True, whose iterator number `ended` was the first at its end: ValueError unless all are
void ends_together(const list<Any>& its, std::size_t ended, const char* name)
{
    std::size_t other = ended;
    if (ended == 0) {
        const auto n = static_cast<std::size_t>(its.size().value());
        for (other = 1; other < n; other++) {
            Any more;
            if (next_of(its.unchecked(static_cast<std::int64_t>(other)), more))
                break;
            if (raised())
                return;
        }
        if (other == n)
            return;
    }
    raise_built(FaultKind::ValueError, [&] { return uneven_text(name, other, ended != 0); });
}

bool ZipIter::next_pair(Any& out)
{
    const Any x = load(a), y = load(b);   // (load, store: another thread may step it too)
    if (x.is_none() || y.is_none())
        return false;
    const std::int64_t i = load(at);
    const auto item = [&](const Any& s) { return list<Any>::of_object(static_cast<ListObject<Any>*>(s.object())).at_now(i); };
    const std::optional<Any> v = item(x);
    const std::optional<Any> w = v ? item(y) : std::nullopt;
    if (!w) {
        store(a, stored(this, Any()));
        for (const Any& s : {x, y})
            if (s.type() == list_desc() && is_lent(s.object()))
                check_kept(s.object());
        return false;
    }
    store(at, i + 1);
    out = tuple_any(list<Any>{*v, *w});
    return true;
}
bool ZipIter::next(Any& out)
{
    if (its.is_none())
        return next_pair(out);
    const list<Any> l = list<Any>::of_object(static_cast<ListObject<Any>*>(its.object()));
    if (l.size().value() == 0)
        return false;
    Any some[4];   // (gathered first: the tuple is made once, of its size)
    const auto n = static_cast<std::size_t>(l.size().value());
    const list<Any> t = n <= std::size(some) ? unfilled<list<Any>>() : list<Any>::with_room(n);
    std::size_t at = 0;
    for (const Any& i : l) {
        Any v;
        if (!next_of(i, v)) {
            if (strict && !raised())
                ends_together(l, at, "zip");
            return false;
        }
        if (n <= std::size(some))
            some[at] = v;
        else
            t.append(v);
        at++;
    }
    out = tuple_any(n == 1 ? list<Any>{some[0]} : n == 2 ? list<Any>{some[0], some[1]} : n == 3 ? list<Any>{some[0], some[1], some[2]}
                    : n == 4 ? list<Any>{some[0], some[1], some[2], some[3]} : t);
    return true;
}

Any call_value(const Any& f, std::string_view spec, const Any* args, std::size_t n);

bool truth_value(const Any& a);

bool MapIter::next(Any& out)
{
    stop = nullptr;
    const list<Any> l = list_of(its);
    if (l.size() == 1) {
        Any v;
        if (!next_of(l[Int(0)], v))
            return false;
        out = call_value(f, "", &v, 1);
        if (raised_is<StopIteration>())
            return detail::function_stopped(this, stop);
        return !raised();
    }
    list<Any> args;
    for (const Any& i : l) {
        Any v;
        if (!next_of(i, v)) {
            if (strict && !raised())
                ends_together(l, static_cast<std::size_t>(args.size().value()), "map");
            return false;
        }
        args.append(v);
    }
    const std::size_t n = static_cast<std::size_t>(args.size().value());
    if (raised())
        return false;
    out = call_value(f, "", static_cast<ListObject<Any>*>(args.object())->items.begin(), n);
    if (raised_is<StopIteration>())   // the end of a loop over it (which may go on after it, as CPython's)
        return detail::function_stopped(this, stop);
    return !raised();
}

bool FilterIter::next(Any& out)
{
    stop = nullptr;
    while (next_of(it, out)) {
        const Any kept = f.is_none() ? out : call_value(f, "", &out, 1);
        if (raised_is<StopIteration>())
            return detail::function_stopped(this, stop);
        if (raised())
            return false;
        if (truth_value(kept))
            return !raised();
    }
    return false;
}

bool GetItemIter::next(Any& out)
{
    if (index < 0)
        return false;
    const Any i = Any::of_int(index);
    Any x;
    (void)dunder(seq, "__getitem__"_site, &i, 1, x);
    if (raised()) {
        if (raised_is<IndexError>() || raised_is<StopIteration>()) {
            take_raised();
            index = -1;
        }
        return false;
    }
    out = x;
    index += back ? -1 : 1;
    return true;
}

bool NextIter::next(Any& out)
{
    Any x;
    (void)dunder(it, "__next__"_site, nullptr, 0, x);
    if (raised()) {
        if (raised_is<StopIteration>())
            take_raised();
        return false;
    }
    out = x;
    return true;
}

bool CallIter::next(Any& out)
{
    if (done)
        return false;
    out = call_value(f, "", nullptr, 0);
    if (raised()) {
        if (raised_is<StopIteration>()) {
            take_raised();
            done = true;
        }
        return false;
    }
    done = equal(out, sentinel);
    return !done && !raised();
}

template <class T>
Any iter_any(T* it) { return Any::of_object(&T::descriptor, static_cast<Object*>(static_cast<DynIterator*>(it))); }


// What a step over a table found, told once its lock is let go.
enum class TableStep : std::uint8_t { found, ended, size_changed, keys_changed };

// a step over the entries of a dict's table (CPython's dictiter)
template <class T, class KeyAny>
SNK_AT_ONCE TableStep dict_iter_next(TableIter& it, const T& t, KeyAny key_any, Any& key, Any& value)
{
    if (it.used != t.used) {
        it.used = -1;   // (it raises again at a later step)
        return TableStep::size_changed;
    }
    std::size_t i = std::max(static_cast<std::size_t>(it.index), t.front);
    if (it.back) {   // (CPython's dictreviter: no "keys changed")
        std::int64_t at = std::min(it.index, static_cast<std::int64_t>(t.entries.size()) - 1);
        while (at >= 0 && !t.entries[static_cast<std::size_t>(at)].live)
            --at;
        i = at < 0 ? t.entries.size() : static_cast<std::size_t>(at);
    } else {
        while (i < t.entries.size() && !t.entries[i].live)
            ++i;
    }
    const bool more = i < t.entries.size();
    if (!more || (it.left == 0 && !it.back)) {
        it.over = Any();   // ended
        return more ? TableStep::keys_changed : TableStep::ended;
    }
    it.index = static_cast<std::int64_t>(i) + (it.back ? -1 : 1);
    it.left--;
    key = key_any(t.entries[i].key);
    value = t.entries[i].value;
    return TableStep::found;
}

// a step over a set's table from the place `at`, `used` its size when the walk began (CPython's setiter)
SNK_AT_ONCE TableStep set_step(const SetObj* s, std::int64_t& used, std::int64_t& at, Any& key)
{
    if (used != s->used) {
        used = -1;
        return TableStep::size_changed;
    }
    auto i = static_cast<std::size_t>(at);
    while (i <= s->mask && !s->table[i].live())
        ++i;
    at = static_cast<std::int64_t>(i) + 1;
    if (i > s->mask)
        return TableStep::ended;
    key = s->table[i].key;
    return TableStep::found;
}
SNK_AT_ONCE TableStep set_iter_next(TableIter& it, const SetObj* s, Any& key)
{
    const TableStep found = set_step(s, it.used, it.index, key);
    if (found == TableStep::ended)
        it.over = Any();
    return found;
}
void size_changed(bool set)
{
    return raise_built(FaultKind::RuntimeError, [&] { return std::string(set ? "Set" : "dictionary") + " changed size during iteration"; });
}

// ... of one that typed code holds
#if defined(__clang__) || defined(__GNUC__)
[[gnu::noinline]]
#endif
TableStep typed_iter_next(TableIter& it, const TypedTable* t, bool set, Any& key, Any& value)
{
    const TableKind& kind = *t->kind;
    if (it.used != kind.size(t->of)) {
        it.used = -1;
        return TableStep::size_changed;
    }
    // (a dict that became this one meanwhile left its dead entries behind; a set kept its slots)
    if (!it.typed && !set)
        it.index = it.back ? it.left - 1 : it.used - it.left;
    it.typed = true;
    const std::int64_t n = kind.places(t->of), step = it.back ? -1 : 1;
    std::int64_t i = it.back ? std::min(it.index, n - 1) : it.index;
    while (i >= 0 && i < n && !kind.entry(t->of, i, &key, set ? nullptr : &value))
        i += step;
    it.index = i + step;
    const bool more = i >= 0 && i < n;
    if (!more || (it.left == 0 && !it.back)) {
        it.over = Any();
        return more ? TableStep::keys_changed : TableStep::ended;
    }
    it.left--;
    return TableStep::found;
}

// ... of whatever it walks: one that typed code may hold, in either form, or one whose size changed since the walk began
struct Stepped {
    TableStep step = TableStep::ended;
    Any key, value;
};
#if defined(__clang__) || defined(__GNUC__)
[[gnu::noinline]]
#endif
Stepped any_iter_next(TableIter& it, const Any& from)
{
    Stepped r;
    if (it.over.is_none())
        return r;
    if (is_set(from)) {
        SetObj* const own = set_write(from);
        r.step = own != nullptr ? set_iter_next(it, own, r.key) : typed_iter_next(it, typed_of(from), true, r.key, r.value);
    } else if (const auto own = own_dict(from))
        r.step = dict_iter_next(it, own->object()->table, [](const AnyKey& k) { return k.a; }, r.key, r.value);
    else if (const auto strs = strs_of(from))
        r.step = dict_iter_next(it, strs->object()->table, [](const str& k) { return of_str(k); }, r.key, r.value);
    else
        r.step = typed_iter_next(it, typed_of(from), false, r.key, r.value);
    return r;
}

// what a step gives, or its error
SNK_AT_ONCE bool stepped(const TableIter& it, const Any& from, TableStep step, const Any& key, const Any& value, Any& out, const Any* pair)
{
    if (step == TableStep::found) [[likely]] {
        if (it.mode == 2 && pair != nullptr) {
            Object* const o = pair->object_unchecked();
            auto& items = static_cast<ListObject<Any>*>(o)->items;
            items.in_place(0) = stored(o, key);
            items.in_place(1) = stored(o, value);
            out = *pair;
            return true;
        }
        return out = it.mode == 0 ? key : it.mode == 1 ? value : tuple_any(list<Any>{key, value}), true;
    }
    if (step == TableStep::size_changed)
        size_changed(is_set(from));
    else if (step == TableStep::keys_changed)
        raise_kind(FaultKind::RuntimeError, "dictionary keys changed during iteration", 40);
    return false;
}

bool TableIter::next_into(Any& out, const Any* pair)
{
    const Any from = load(over);
    if (from.is_none())
        return false;
    Any key, value;
    TableStep step;
    {
        Object* const o = from.object_unchecked();
        const LockedPair hold(this, o);
        if (form == Own_dict && !over.is_none() && static_cast<DictObject<AnyKey, Any>*>(o)->table.used == used) [[likely]] {
            step = dict_iter_next(*this, static_cast<DictObject<AnyKey, Any>*>(o)->table, [](const AnyKey& k) { return k.a; }, key, value);
        } else if (form == Own_set && !over.is_none() && static_cast<SetObj*>(o)->used == used) [[likely]] {
            step = set_iter_next(*this, static_cast<SetObj*>(o), key);
        } else {
            const Stepped r = any_iter_next(*this, from);
            step = r.step;
            key = r.key;
            value = r.value;
        }
    }
    return stepped(*this, from, step, key, value, out, pair);
}

// iter(v): an iterator itself; a list's or a tuple's items live; a range's; a dict's, a
// view's or a set's; the characters of a str taken now; an object's __iter__, or its __getitem__. An object with a
// __next__ is given as it is (iter(v) is that object), or `stepped` as an iterator over it.
// An Enum of dynamic code (stdlib/_enum.py) as a value: its __members__, the dict of its members by
// name, which the class's iteration, len(), `in`, C[name] and C(value) read
bool enum_members(const Any& v, Any& out)
{
    if (v.kind() != Kind::Type)
        return false;
#if !defined(SNAKEHEAD_VM_LOADING)   // (a class of a loaded module may go, and another take its place)
    static std::atomic<const Descriptor*> no_enums[64];
    const Descriptor* const d = v.type_value();
    std::atomic<const Descriptor*>& seen = no_enums[(reinterpret_cast<std::uintptr_t>(d) >> 5) % 64];
    if (seen.load(std::memory_order_relaxed) == d)
        return false;
    if (find_member(d, "__members__").attr == nullptr && !object_getattr(v, "__members__", out))
        return seen.store(d, std::memory_order_relaxed), false;
#endif
    return object_getattr(v, "__members__", out) && is_dict(out);
}
// o's field of the name of s, from its place in the object where it is known; false: it has none (or a getter raised)
bool named_field(const Site& s, const Any& o, Any& out)
{
    if (has_table(o))
        if (const Answer* const a = answer_of(s, o); a->type == o.type() && a->what != Answer::OfClass && a->field != nullptr && a->field->set != &property_set) {
            if (a->field->has != nullptr && !a->field->has(o.object_unchecked()))
                return false;
            out = field_get(a->field, o.object_unchecked());
            return !raised();
        }
    return object_getattr(o, std::string_view(s.name, s.size), out) && !raised();
}
// Whether m, of the name `name`, is a part of its class: under its own name (another name of one is an alias), and no Flag's of several bits
bool enum_part(const Any& m, const Any& name)
{
    if (Any own; !(named_field("_name_"_site, m, own) && ((own.object() != nullptr && own.object() == name.object()) || equal(own, name))))
        return false;
    Any at;
    return !(!raised() && named_field("_sort_order_"_site, m, at) && is_intlike(at) && int_of(at) < 0);
}
list<Any> enum_list(const Any& members)
{
    list<Any> out;
    if (members.type() == &DictObject<AnyKey, Any>::descriptor) {
        const auto* const d = static_cast<const DictObject<AnyKey, Any>*>(members.object_unchecked());
        Any names[32], few[32];
        std::size_t n = 0;
        {
            const LockedRead hold(d);
            if (d->successor.word().load(std::memory_order_relaxed) != nullptr || d->table.entries.size() > std::size(few))
                n = std::size(few) + 1;
            else
                for (const auto& e : d->table.entries)
                    if (e.live) {
                        names[n] = e.key.a;
                        few[n++] = e.value;
                    }
        }
        if (n <= std::size(few)) {
            for (std::size_t i = 0; i < n; i++) {
                const Any m = few[i];
                if (enum_part(m, names[i]))
                    out.append(m);
                if (raised())
                    return out;
            }
            return out;
        }
    }
    for (const Any& name : dict_list(members, 0)) {
        const std::optional<Any> m = dict_find(members, name);   // (what __members__ holds may be anything)
        if (raised())
            return out;
        if (enum_part(*m, name))
            out.append(*m);
        if (raised())
            return out;
    }
    return out;
}
bool enum_find_many(const Any& members, const Any& x, Any& out);
// the member that is x or has the value x
bool enum_find(const Any& members, const Any& x, Any& out)
{
    if (members.type() == &DictObject<AnyKey, Any>::descriptor) {   // (an alias is a member again, after itself)
        const auto* const d = static_cast<const DictObject<AnyKey, Any>*>(members.object_unchecked());
        Any few[32];
        std::size_t n = 0;
        {
            const LockedRead hold(d);
            if (d->successor.word().load(std::memory_order_relaxed) != nullptr || d->table.entries.size() > std::size(few))
                n = std::size(few) + 1;
            else
                for (const auto& e : d->table.entries)
                    if (e.live)
                        few[n++] = e.value;
        }
        if (n > std::size(few))
            return enum_find_many(members, x, out);
        for (std::size_t i = 0; i < n; i++) {
            const Any m = few[i];
            if (Any value; (x.object() != nullptr && x.object() == m.object()) || (named_field("_value_"_site, m, value) && item_equal(value, x)) || raised()) {
                out = m;
                return true;
            }
        }
        return raised();
    }
    return enum_find_many(members, x, out);
}
bool enum_find_many(const Any& members, const Any& x, Any& out)
{
    for (const Any& m : enum_list(members))
        if (Any value; (x.object() != nullptr && x.object() == m.object())
                       || (object_getattr(m, "_value_", value) && !raised() && item_equal(value, x)) || raised()) {
            out = m;
            return true;
        }
    return raised();
}

Any next_iter(const Any& v)
{
    NextIter* it = make<NextIter>();
    it->it = stored_new(it, v);
    return iter_any(it);
}

// The iterator r for a loop, which nobody sees: of an itertools.chain that whose items its __next__ gives
Any steps_within(const Any& r)
{
    const ClassTable* const t = r.kind() == Kind::Class ? table_of(r.type()) : nullptr;
    if (t != nullptr && r.type()->module != nullptr && std::string_view(r.type()->module) == "itertools")
        for (std::uint16_t i = 0; i < t->nfields; i++)
            if (std::string_view(t->fields[i].name) == "_snk_items")
                if (const Any held = field_get(&t->fields[i], r.object()); is_iter(held))
                    return held;
    return next_iter(r);
}

Any make_iter(const Any& v, bool stepped = true)
{
    if (v.type() == list_desc() || is_plain_tuple(v)) [[likely]]
        return seq_iter(v);
    const bool set = is_set(v);
    if (const int view = set ? 0 : view_kind(v); set || view >= 0 || is_dict(v)) {
        TableIter* it = make<TableIter>();
        it->over = stored_new(it, !set && view >= 0 ? view_dict(v) : v);
        it->mode = std::max(view, 0);
        it->typed = v.type() == &TypedTable::descriptor;   // (of one that became one: at its first step)
        // (an empty one has its size when typed code took it, too: asked at each step)
        if (set) {
            on_set(v, either{[&](SetObj* s) { it->used = set_len(s), it->form = it->used != 0 ? TableIter::Own_set : TableIter::Any_form; },
                             [&](TypedTable* t) { it->used = t->kind->size(t->of); }});
        } else {
            const auto own = own_dict(it->over);
            it->used = own ? own->size().value() : 0;
            if (it->used != 0)
                it->form = TableIter::Own_dict;
            else
                it->used = dict_len(it->over);
        }
        it->left = it->used;
        return Any::of_object(&TableIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(it)));
    }
    if (is_iter(v))
        return v;
    if (Any members; enum_members(v, members))
        return new_iter(enum_list(members));
    if (is_seq(v))
        return seq_iter(is_list(v) ? v : Any::of_object(list_desc(), list_of(v).object()));
    if (is_buffer(v))
        return seq_iter(v);
    if (is_range(v)) {
        const RangeObj* r = range_obj(v);
        RangeIter* it = make<RangeIter>();
        it->cur = r->start;
        it->step = r->step;
        it->left = range_len(r);
        return Any::of_object(&RangeIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(it)));
    }
    if (Any r; const Method* const own = method_at(v, "__iter__"_site)) {
        r = call_bound(v, own, nullptr, 0, nullptr, 0, true);
        if (raised())
            return Any();
        if (!is_iter(r) && !has_method(r, "__next__"_site))
            return type_error(std::string("iter() returned non-iterator of type '") + tp_name(r) + "'"), Any();
        if (stepped && !is_iter(r))
            return steps_within(r);
        // (iter(x) of an itertools object is x; what walks it has the runtime's own iterator within, stdlib/_dyn_itertools.py)
        if (!stepped && is_iter(r) && v.type()->module != nullptr && std::string_view(v.type()->module).ends_with("itertools"))
            return v;
        return r;
    }
    if (has_method(v, "__getitem__"_site)) {
        GetItemIter* it = make<GetItemIter>();
        it->seq = stored_new(it, v);
        return iter_any(it);
    }
    const Any it = new_iter(values_of(v));
    if (is_dict(v) || is_set(v) || view_kind(v) >= 0) {   // (its size kept: CPython's RuntimeError when it changes)
        auto* s = static_cast<SeqIter*>(dyn_iter(it));
        s->source = stored_new(s, view_kind(v) >= 0 ? view_dict(v) : v);
        s->size = length(v);
    }
    return it;
}

// -- values, equality, order, text --

// the values a for loop over v walks (an iterator's that are left, which it then has no more of)
bool items_here(const Any& a);
list<Any> values_of(const Any& v, const char* no_items)   // (no_items: not_iterable's text)
{
    // (those that make their list themselves)
    if (is_seq(v))
        return list_of(v).copy();   // (at one moment, T7)
    if (is_dict(v))
        return dict_list(v, 0);
    if (is_set(v))
        return set_list(set_read(v));
    if (view_kind(v) >= 0)
        return dict_list(view_dict(v), view_kind(v));
    if (is_array(v))
        return array_items(v);
    list<Any> out;
    if (v.kind() == Kind::Str) {
        const str s = str_of(v);
        const std::int64_t n = s.size().value();
        for (std::int64_t i = 0; i < n; i++)
            out.append(of_str(s[Int(i)]));
    } else if (Any members; enum_members(v, members)) {
        out = enum_list(members);
    } else if (is_bytes_like(v)) {
        for (const char c : byte_view(v))
            out.append(Any::of_int(static_cast<std::int64_t>(static_cast<unsigned char>(c))));
    } else if (is_range(v)) {
        const RangeObj* r = range_obj(v);
        const std::uint64_t n = range_len(r);
        if (!range_fits(n))
            return out;
        if (n <= 4096)
            out.object()->items.reserve(static_cast<std::size_t>(n));
        for (std::uint64_t i = 0; i < n; i++)
            out.append(Any::of_int(range_at(r->start, r->step, i)));
    } else if (is_iter(v)) {
        if (!left_fits(v))
            return out;
        if (v.type() == &ChainIter::descriptor) {   // (an iterable that is a list or a tuple: its items at once)
            ChainIter* const c = static_cast<ChainIter*>(v.object());
            while (c->now.is_none() && !c->its.is_none()) {
                Any x;
                if (!next_of(c->its, x)) {
                    c->its = Any();
                    return out;
                }
                if (items_here(x) && !is_lent(x.object_unchecked())) {
                    const auto& from = static_cast<const ListObject<Any>*>(x.object_unchecked())->items;
                    for (std::size_t i = 0, n = from.size(); i < n; i++)
                        out.append(from[i]);
                    continue;
                }
                const Any made = make_iter(x);
                if (raised())
                    return out;
                c->now = stored(c, made);
                for (Any y; !c->now.is_none();) {
                    if (next_of(c->now, y)) {
                        out.append(y);
                    } else {
                        if (raised())
                            return out;
                        c->now = Any();
                    }
                }
            }
        }
        for (Any x; next_of(v, x);)
            out.append(x);
    } else if (has_method(v, "__iter__"_site) || has_method(v, "__getitem__"_site)) {
        const Any it = make_iter(v);
        if (!raised())
            return values_of(it);
    } else if (known(v) || has_table(v) || is_func(v) || is_bound(v)) {
        not_iterable(v, no_items);
    } else {
        not_yet(std::string("iterating a '") + type_name(v) + "'");
    }
    return out;
}

bool view_compare(Op op, const Any& a, const Any& b);
bool views(const Any& a, const Any& b)   // keys or items, with one another or a set
{
    const bool va = view_kind(a) == 0 || view_kind(a) == 2, vb = view_kind(b) == 0 || view_kind(b) == 2;
    return (va && (vb || is_set(b))) || (vb && is_set(a));
}

// Whether two items are the same (item_equal), where their kinds alone say how to compare them: small ints, floats, strs, None. 1, 0, or -1:
// another value is one of the two, whose == may be the program's
inline int same_plain(const Any& a, const Any& b)
{
    const Descriptor *const s = a.type(), *const t = b.type();
    if (s == t) {
        if (s == &int_type)
            return two_small(a, b) ? a.int_value().value() == b.int_value().value() : -1;
        if (s == &StrObject::descriptor)
            return a.object_unchecked() == b.object_unchecked() || str_of(a).view() == str_of(b).view();
        if (s == &float_type)
            return detail::same_float(a.float_value(), b.float_value());
        return s == nullptr || (a.object() != nullptr && a.object_unchecked() == b.object_unchecked()) ? 1 : -1;
    }
    const auto known = [](const Descriptor* d) { return d == nullptr || d == &int_type || d == &StrObject::descriptor || d == &float_type || d == &bool_type; };
    const auto apart = [](const Descriptor* d) { return d == nullptr || d == &StrObject::descriptor; };   // (equal to no value of another of these)
    return (apart(s) || apart(t)) && known(s) && known(t) ? 0 : -1;
}
// The first of l's items from the i-th on that is x, or that same_plain does not tell; the list's length where there is none.
// (Of a list that another thread may change nothing is looked at: i.)
std::int64_t first_like(const list<Any>& l, std::int64_t i, const Any& x)
{
    const ListObject<Any>* const o = static_cast<const ListObject<Any>*>(l.object());
    if (detail::shared_now(o))
        return i;
    const Any* const p = o->items.begin();
    const auto n = static_cast<std::int64_t>(o->items.size());
    if (std::int64_t k; quick_small(x, k)) {
        for (std::int64_t v; i < n && quick_small(p[i], v) && v != k; ++i)
            ;
    } else if (x.type() == &float_type) {
        const double f = x.float_value();
        for (; i < n && p[i].type() == &float_type && !detail::same_float(p[i].float_value(), f); ++i)
            ;
    } else if (x.type() == &StrObject::descriptor) {
        const std::string_view text = str_of(x).view();
        for (; i < n && p[i].type() == &StrObject::descriptor && str_of(p[i]).view() != text; ++i)
            ;
    }
    while (i < n && same_plain(p[i], x) == 0)
        ++i;
    return i;
}
// The first place from the i-th on where x and y have items that are not the same, or that same_plain does not tell; the shorter
// one's length where there is none
std::int64_t first_apart(const list<Any>& x, const list<Any>& y, std::int64_t i)
{
    if (detail::shared_now(x.object()) || detail::shared_now(y.object()))
        return i;
    const auto &a = x.object()->items, &b = y.object()->items;
    for (const auto n = static_cast<std::int64_t>(std::min(a.size(), b.size())); i < n && same_plain(a.begin()[i], b.begin()[i]) == 1; ++i)
        ;
    return i;
}

// Two items of containers: the same object, or ==, as CPython compares them; of two floats the same nan too, by its bits
bool item_equal(const Any& a, const Any& b)
{
    if (two_small(a, b)) [[likely]]
        return a.int_value().value() == b.int_value().value();
    if (const int same = same_plain(a, b); same >= 0)
        return same != 0;
    return (a.object() != nullptr && a.type() == b.type() && identity(a) == identity(b)) || equal(a, b)
           || (a.kind() == Kind::Float && b.kind() == Kind::Float && detail::same_float(a.float_value(), b.float_value()));
}

// (a list that holds itself is a RecursionError)
bool equal(const Any& a, const Any& b)
{
    bool r = false;
    if (compare(Op::Eq, a, b, r))
        return r;
    if (nested_too_deep())
        return false;
    const nested_count depth;
    if (!depth)
        return false;
    if (views(a, b))
        return view_compare(Op::Eq, a, b);
    if ((is_list(a) && is_list(b)) || (is_tuple(a) && is_tuple(b) && !defines(a, "__eq__"_site) && !defines(b, "__eq__"_site))) {
        const list<Any> x = list_of(a), y = list_of(b);
        if (x.size() != y.size())
            return false;
        // (an element's __eq__ may change the lengths: read again, as CPython)
        for (std::int64_t i = first_apart(x, y, 0); i < x.size().value() && i < y.size().value(); i = first_apart(x, y, i + 1))
            if (!item_equal(x[Int(i)], y[Int(i)]))
                return false;
        return x.size() == y.size();
    }
    if (is_dict(a) && is_dict(b)) {
        if (dict_len(a) != dict_len(b))
            return false;
        const recursion_guard depth;
        if (!depth)
            return false;
        if (const auto own = own_dict(a), other_own = own_dict(b); own && other_own) {   // each entry of a looked up in b, by the hash a keeps, as CPython's dict_equal
            const ADict da = own->stable(), db = other_own->stable();
            if (!meets_successor(a) && !meets_successor(b)) {
                const auto &x = da.object()->table, &y = db.object()->table;
                for (std::size_t i = 0; i < x.entries.size(); ++i) {
                    const auto e = x.entries[i];
                    if (!e.live)
                        continue;
                    const std::int64_t at = y.find(e.key, e.hash);
                    if (at < 0)
                        return false;
                    const Any other = y.entries[static_cast<std::size_t>(at)].value;
                    if (!item_equal(e.value, other))
                        return false;
                }
                return true;
            }
        }
        const list<Any> keys = dict_list(a, 0);
        for (const Any& k : keys) {
            const std::optional<Any> v = dict_find(a, k);
            if (raised())
                return false;
            const std::optional<Any> w = dict_find(b, k);
            if (raised())
                return false;
            if (!v || !w || !item_equal(*v, *w))
                return false;
        }
        return true;
    }
    if (is_set(a) && is_set(b))
        return set_size(a) == set_size(b) && set_issubset(set_read(a), b);
    if (is_range(a) && is_range(b)) {   // the same values
        const RangeObj *x = range_obj(a), *y = range_obj(b);
        const std::uint64_t n = range_len(x);
        return n == range_len(y) && (n == 0 || (x->start == y->start && (n == 1 || x->step == y->step)));
    }
    if (a.type() == &unbound_desc || b.type() == &unbound_desc)
        return false;
    if (compare_dunder_call(Op::Eq, a, b, r))
        return r;
    if (is_native_bound(a) && is_native_bound(b))
        return equal(native_bound(a)->name, native_bound(b)->name) && same_self(native_bound(a)->self, native_bound(b)->self);
    if (is_bound(a) && is_bound(b))   // the same method of the same object
        return bound_obj(a)->method == bound_obj(b)->method && bound_obj(a)->self.object() == bound_obj(b)->self.object()
               && (bound_obj(a)->method != nullptr || identity(bound_obj(a)->func) == identity(bound_obj(b)->func));
    return a.type() == b.type() && identity(a) == identity(b);
}

bool seq_compare(Op op, const Any& a, const Any& b);

// Two frozensets of ints of 0 to 63 alone, each as the bits of its elements; false for others. (Looked at once for each
// set, which nothing changes later. Not in a program with threads, two of which would look at once)
bool few_ints(SetObj* s)
{
    if (s->few == 0) {
        std::uint64_t which = 0;
        s->few = 1;
        for (const SetSlot& e : s->table)
            if (e.live()) {
                const std::int64_t k = e.key.type() == &int_type && is_index(e.key) ? e.key.int_value().value() : -1;
                if (k < 0 || k > 63) {
                    s->few = -1;
                    break;
                }
                which |= std::uint64_t{1} << k;
            }
        s->which = which;
    }
    return s->few == 1;
}
inline bool few_ints(const Any& a, const Any& b, std::uint64_t& x, std::uint64_t& y)
{
#if defined(SNAKEHEAD_THREADS)
    (void)a, (void)b, (void)x, (void)y;
    return false;
#else
    if (a.type() != &frozenset_desc || b.type() != &frozenset_desc)
        return false;
    SetObj *const p = static_cast<SetObj*>(a.object_unchecked()), *const q = static_cast<SetObj*>(b.object_unchecked());
    if (p->gone_to() != nullptr || q->gone_to() != nullptr || !few_ints(p) || !few_ints(q))
        return false;
    x = p->which;
    y = q->which;
    return true;
#endif
}
bool order_few(Op op, std::uint64_t x, std::uint64_t y)
{
    switch (op) {
    case Op::Le: return (x & ~y) == 0;
    case Op::Ge: return (y & ~x) == 0;
    case Op::Lt: return x != y && (x & ~y) == 0;
    default: return x != y && (y & ~x) == 0;
    }
}

// The mask of the table that a set of n elements has, added one by one to a new set; and that of a copy of a set of n
std::uint64_t grown_mask(std::int64_t n)
{
    std::uint64_t mask = 7;
    for (std::int64_t k = 1; k <= n; k++)
        if (static_cast<std::uint64_t>(k) * 5 >= mask * 3)
            mask = std::bit_ceil(static_cast<std::uint64_t>(k * 4 + 1)) - 1;
    return mask;
}
std::uint64_t copied_mask(std::int64_t n) { return n * 5 >= 21 ? std::bit_ceil(static_cast<std::uint64_t>(n * 2 + 1)) - 1 : 7; }

// a & b and a - b of two such; false for others. An element's place is the int's by the table's mask, where no other element has
// that place: so a table in which they have places of their own is filled at once, whatever was added first. One of 64 places or
// more is such a table, and may be of any such size (its elements come in the same order, and a copy's size goes by how many they
// are). Another is made as set_intersection and set_difference make it, element after element, so that their order is theirs
bool few_result(Op op, const Any& a, const Any& b, Any& out)
{
    std::uint64_t x, y;
    if ((op != Op::And && op != Op::Sub) || a.object_unchecked() == b.object_unchecked() || !few_ints(a, b, x, y))
        return false;
    SetObj *so = static_cast<SetObj*>(a.object_unchecked()), *o = static_cast<SetObj*>(b.object_unchecked());
    const std::uint64_t which = op == Op::And ? x & y : x & ~y;
    const std::int64_t n = std::popcount(which);
    const bool copied = op == Op::Sub && (so->used >> 2) > o->used;
    SetObj* r;
    std::uint64_t mask = copied ? copied_mask(so->used) : grown_mask(n);
    if (mask >= 63)
        mask = n * 5 < 63 * 3 ? 63 : 127;
    std::uint64_t places = 0;
    bool own = true;
    for (std::uint64_t left = which, size = mask + 1; own && left != 0; left = size < 64 ? left >> size : 0) {
        const std::uint64_t some = size < 64 ? left & ((std::uint64_t{1} << size) - 1) : left;
        own = (places & some) == 0;
        places |= some;
    }
    if (own) {
        r = make<SetObj>();
        table_reset(r, mask + 1);
        for (std::uint64_t left = which; left != 0; left &= left - 1) {
            const std::int64_t k = std::countr_zero(left);
            r->table.in_place(static_cast<std::size_t>(static_cast<std::uint64_t>(k) & mask)) = SetSlot{Any::of_int(k), k};
        }
        r->used = r->fill = n;
    } else if (copied) {
        r = set_difference(so, b);
    } else {
        r = new_set();
        const bool other = op == Op::And && o->used <= so->used;
        for (const SetSlot& e : (other ? o : so)->table)
            if (e.live() && (which >> e.hash & 1) != 0)
                set_add_new(r, e.key, e.hash);
    }
    r->few = 1;
    r->which = which;
    out = Any::of_object(&frozenset_desc, r);
    return true;
}

// subset and superset (CPython's set_richcompare)
bool order_sets(Op op, const Any& a, const Any& b)
{
    if (std::uint64_t p, q; few_ints(a, b, p, q))
        return order_few(op, p, q);
    SetObj *x = set_read(a), *y = set_read(b);
    switch (op) {
    case Op::Le: return set_issubset(x, b);
    case Op::Ge: return set_issuperset(x, b);
    case Op::Lt: return set_len(x) < set_len(y) && set_issubset(x, b);
    default: return set_len(x) > set_len(y) && set_issuperset(x, b);
    }
}

// a and b in order (`less` than, the same as or more than one another: -1, 0, 1), of two strs, small ints, floats or tuples of
// these, with no call and nothing raised; false: something else, or a nan
bool plain_order(const Any& a, const Any& b, int& less, int deep = 6)
{
    if (two_small(a, b)) {
        const std::int64_t x = a.int_value().value(), y = b.int_value().value();
        less = (x > y) - (x < y);
        return true;
    }
    if (a.type() != b.type())
        return false;
    if (a.type() == &StrObject::descriptor) {
        const int c = str_of(a).view().compare(str_of(b).view());
        less = (c > 0) - (c < 0);
        return true;
    }
    if (a.type() == &float_type) {
        const double x = a.float_value(), y = b.float_value();
        less = (x > y) - (x < y);
        return less != 0 || x == y;
    }
    if (a.type() != &tuple_type || deep == 0)
        return false;
    const auto& x = static_cast<const ListObject<Any>*>(a.object_unchecked())->items;
    const auto& y = static_cast<const ListObject<Any>*>(b.object_unchecked())->items;
    const std::size_t n = std::min(x.size(), y.size());
    for (std::size_t i = 0; i < n; i++) {
        if (const int same = plain_same(x[i], y[i]); same < 0)
            return false;
        else if (same == 0)
            return plain_order(x[i], y[i], less, deep - 1);
    }
    less = (x.size() > y.size()) - (x.size() < y.size());
    return true;
}
bool order(Op op, const Any& a, const Any& b)
{
    bool r = false;
    const bool sets = a.object() != nullptr && is_set(a) && is_set(b);
    if (!sets && compare(op, a, b, r))
        return r;
    if ((is_list(a) && is_list(b)) || (is_tuple(a) && is_tuple(b)))
        return seq_compare(op, a, b);
    if (sets)
        return order_sets(op, a, b);
    if (views(a, b))
        return view_compare(op, a, b);
    if (const ClassTable* t = a.type() == b.type() && answer_of("__lt__"_site, a)->generated ? generated_by(a, "__lt__", data_order) : nullptr)
        return seq_compare(op, data_tuple(a, t, data_eq), data_tuple(b, t, data_eq));
    if (compare_dunder_call(op, a, b, r))
        return r;
    return compare_error(op, a, b), false;
}

bool seq_compare(Op op, const Any& a, const Any& b)
{
    if (nested_too_deep())
        return false;
    const nested_count depth;
    if (!depth)
        return false;
    const list<Any> x = list_of(a), y = list_of(b);
    const std::int64_t n = x.size().value(), m = y.size().value();
    for (std::int64_t i = 0; i < n && i < m; i++)
        if (!item_equal(x[Int(i)], y[Int(i)]))
            return !raised() && order(op, x[Int(i)], y[Int(i)]);
    switch (op) {
    case Op::Lt: return n < m;
    case Op::Le: return n <= m;
    case Op::Gt: return n > m;
    default: return n >= m;
    }
}

void repr_into(std::string& out, const Any& a);

void items_into(std::string& out, const list<Any>& given)
{
    const list<Any> items = given.stable();
    bool first = true;
    for (const Any& x : items) {
        if (!first)
            out += ", ";
        first = false;
        repr_into(out, x);
        if (raised())   // a __repr__ raised
            return;
    }
}

// a list's, a tuple's or a dict's repr
void container_into(std::string& out, const Any& a)
{
    if (is_list(a)) {
        out += '[';
        items_into(out, list_of(a));
        if (raised())
            return;
        out += ']';
    } else if (is_tuple(a)) {
        const list<Any> items = list_of(a);
        out += '(';
        items_into(out, items);
        if (raised())
            return;
        out += items.size().value() == 1 ? ",)" : ")";
    } else {
        // (an entry at a time: a __repr__ may add keys, which are shown too, as in CPython)
        out += '{';
        bool first = true;
        std::size_t at = 0;
        const auto entry = [&](Any& k, Any& v) {
            return on_dict(a, either{[&](const ADict& own) {
                                         std::pair<AnyKey, Any> e{};
                                         const bool more = own.entry_from(at, e) || (at == 0 && meets_successor(a) && own.entry_from(at, e));
                                         k = e.first.a;
                                         v = e.second;
                                         return more;
                                     },
                                     [&](const dict<str, Any>& strs) {
                                         std::pair<str, Any> e{};
                                         const bool more = strs.entry_from(at, e);
                                         k = more ? of_str(e.first) : Any();
                                         v = e.second;
                                         return more;
                                     },
                                     [&](TypedTable* t) {
                                         const auto n = static_cast<std::size_t>(t->kind->places(t->of));
                                         while (at < n && !t->kind->entry(t->of, static_cast<std::int64_t>(at), &k, &v))
                                             at++;
                                         return at++ < n;
                                     }});
        };
        list<Any> held{Any(), Any()};
        for (Any k, v; entry(k, v);) {
            held.set(Int(0), k);
            held.set(Int(1), v);
            if (!first)
                out += ", ";
            first = false;
            repr_into(out, k);
            if (raised())
                return;
            out += ": ";
            repr_into(out, v);
            if (raised())
                return;
        }
        out += '}';
    }
}

void repr_into(std::string& out, const Any& a)
{
    if (a.kind() == Kind::Str)
        return detail::put_repr(out, str_of(a));
    if (two_small(a, a))
        return detail::put_repr(out, static_cast<std::int64_t>(a.int_value().value()));
    if (nested_too_deep())
        return;
    if (a.kind() == Kind::Type) {
        out += snakehead::type_repr(a.type_value()).view();
        return;
    }
    if (is_list(a) || is_plain_tuple(a) || is_dict(a)) {
        repr_guard guard(identity(a));
        if (raised())
            return;   // (one that holds itself)
        if (guard.running())
            out += is_list(a) ? "[...]" : is_plain_tuple(a) ? "(...)" : "{...}";
        else
            container_into(out, a);
    } else if (is_set(a)) {
        if (set_size(a) == 0) {
            out += is_frozenset(a) ? "frozenset()" : "set()";
            return;
        }
        const repr_guard guard(identity(a));
        if (raised())
            return;
        if (guard.running()) {
            out += is_frozenset(a) ? "frozenset(...)" : "set(...)";
            return;
        }
        out += is_frozenset(a) ? "frozenset({" : "{";
        items_into(out, set_list(set_read(a)));
        if (raised())
            return;
        out += is_frozenset(a) ? "})" : "}";
    } else if (view_kind(a) >= 0) {
        out += type_name(a);
        out += "([";
        items_into(out, dict_list(view_dict(a), view_kind(a)));
        if (raised())
            return;
        out += "])";
    } else if (is_range(a)) {
        const RangeObj* r = range_obj(a);
        out += "range(" + std::to_string(r->start) + ", " + std::to_string(r->stop);
        out += r->step == 1 ? ")" : ", " + std::to_string(r->step) + ")";
    } else if (Any r; has_table(a) && dunder(a, "__repr__"_site, nullptr, 0, r)) {
        if (!raised())
            out += str_of(r).view();
    } else if (is_func(a)) {
        if (const char* name = func_obj(a)->info->name; shown_name(func_obj(a)->info) != name) {
            out += "<built-in function ";
            out += shown_name(func_obj(a)->info);
            out += '>';
            return;
        }
        const std::string address = detail::address_text(a.object());
        out += "<function ";
        if (Any own; !func_obj(a)->wrapped.is_none() && object_getattr(a, "__qualname__", own) && is_str(own))
            out += str_of(own).view();
        else
            out += func_obj(a)->info->name;
        out += " at ";
        out += address;
        out += '>';
    } else if (is_native_bound(a)) {
        const NativeBound* const b = native_bound(a);
        const Descriptor* of = nullptr;
        // (C.m of a class of the program is a function)
        if (const Method* const m = b->self.kind() == Kind::Type ? own_method_of(b->self.type_value(), str_of(b->name).view(), of) : nullptr)
            out += "<function " + method_qualname(of, m->name) + " at " + detail::address_text(m) + ">";
        else
            out += native_method_text(b->self, str_of(b->name).view());
    } else if (is_bound(a)) {
        const BoundObj* b = bound_obj(a);
        out += "<bound method ";
        if (b->method != nullptr) {
            out += method_class(b->self, b->method);
            out += '.';
        }
        out += bound_name(b);
        out += " of ";
        repr_into(out, b->self);
        if (raised())
            return;
        out += '>';
    } else if (a.object() != nullptr && is_instance(a.object(), &BaseException::descriptor)) {
        out += any_repr_text(a);   // (its args may hold values made here: with the hook)
    } else {   // (object.__repr__: any_repr_text without the hook, which would come back here)
        out += any_repr_alone(a);
    }
}

bool truth_value(const Any& a)
{
    if (a.kind() == Kind::Bool)
        return a.bool_value();
    if (two_small(a, a))
        return a.int_value().value() != 0;
    Any r;
    if (unary(Op::Truth, a, r))
        return r.bool_value();
    if (is_seq(a))
        return seq_size(a) != 0;
    if (is_dict(a))
        return dict_len(a) != 0;
    if (is_set(a))
        return set_size(a) != 0;
    if (view_kind(a) >= 0)
        return dict_len(view_dict(a)) != 0;
    if (is_range(a))
        return range_len(range_obj(a)) != 0;
    if (has_table(a)) {   // __bool__, then __len__
        if (dunder(a, "__bool__"_site, nullptr, 0, r))
            return !raised() && r.kind() == Kind::Bool && r.bool_value();
        if (dunder(a, "__len__"_site, nullptr, 0, r))
            return !raised() && len_of(r) != 0;
    }
    return true;
}

std::int64_t index_in(const Any& at, std::int64_t n, const char* what)
{
    const Any key = indexed(at);
    if (raised())
        return 0;
    if (!is_intlike(key))
        return type_error(std::string(what) + " indices must be integers or slices, not " + tp_name(at)), 0;   // (a StrEnum's member by its class)
    std::int64_t i = index_sized(key, true);
    if (raised())
        return 0;
    if (i < 0)
        i += n;
    if (i < 0 || i >= n)
        return raise_built(FaultKind::IndexError, [&] { return std::string(what) + " index out of range"; }), 0;
    return i;
}

// x where an int is needed: itself, or what its __index__ gives
Any need_intlike(const Any& x)
{
    const Any a = indexed(x);
    if (raised())
        return Any();
    if (!is_intlike(a))
        return type_error(quoted(a) + " object cannot be interpreted as an integer"), Any();
    return a;
}
std::int64_t need_int(const Any& x)
{
    const Any a = need_intlike(x);
    return raised() ? 0 : int_of(a);
}

// a slice's start or stop (None: the end), and its step (None: 1), as CPython takes them; the end too
// where indexed() raised
Bound slice_bound(const Any& a) { return bound_of(indexed(a)); }

// (false: pending)
bool slice_bounds(const Any& from, const Any& to, Bound& lo, Bound& hi)
{
    lo = slice_bound(from);
    if (!raised())
        hi = slice_bound(to);
    return !raised();
}

// a + b of two tuples, one of them empty: the other, itself, as in CPython (null: a new tuple)
const Any* tuple_unchanged(const Any& a, const Any& b)
{
    const Any* const one = list_of(b).size() == 0 ? &a : list_of(a).size() == 0 ? &b : nullptr;
    return one != nullptr && is_plain_tuple(*one) ? one : nullptr;
}

// A slice of the tuple t, its items given: t itself where they are all of it, as in CPython
Any tuple_slice(const Any& t, const list<Any>& items, Int step)
{
    return is_plain_tuple(t) && step == 1 && items.size() == list_of(t).size() ? t : tuple_any(items);
}

Int slice_step(const Any& a)
{
    const Int st(a.is_none() ? 1 : slice_bound(a).value);
    if (raised())
        return Int(0);
    if (st.value() == 0)
        return raise_kind(FaultKind::ValueError, "slice step cannot be zero"), Int(0);
    return st;
}

// what dynamic_array.cpp asks of this engine
constexpr ArrayHost array_host{
    [](const Any& a, bool (*f)(void*, const Any&), void* with) {
        if ((known(a) && a.kind() != Kind::Str && !is_buffer(a)) || (has_table(a) && !has_method(a, "__iter__"_site) && !has_method(a, "__getitem__"_site))
            || is_func(a) || is_bound(a) || a.kind() == Kind::Type)
            return false;
        each_value(a, [&](const Any& x) { return f(with, x); });
        return true;
    },
    [](const Any& a) { return indexed(a); },
    [](const Any& a) { return has_method(a, "__float__"_site) || has_method(a, "__index__"_site) ? eval(Op::Float, "", {a}) : a; },
    [](const Any& a, const Any& b) { return equal(a, b); }};

bool contains_any(const Any& c, const Any& x)
{
    if (const AnyTable* const t = own_table(c))
        if (const Place p = place_of(*t, x); p.at != AnyTable::ask) [[likely]]
            return p.at >= 0;
    bool in = false;
    if (Any members, m; enum_members(c, members))
        return enum_find(members, x, m) || (!raised() && truth(eval(Op::CallMethod, "_contained_", {c, x})) && !raised());
    Any item = x;
    if (is_bytes_like(c)) {   // (an error names what was given)
        if (const Any at = indexed(x); raised() || is_intlike(at))
            item = at;
    }
    if (c.kind() == Kind::Str && x.kind() != Kind::Str)
        (void)enum_prim(x, true, item);   // (a StrEnum's member is a str)
    if (is_array(c))
        return array_contains(c, x, array_host);
    if (raised() || contains(c, item, in))
        return in && !raised();
    if (is_seq(c)) {
        const list<Any> l = list_of(c).stable();
        for (std::int64_t i = first_like(l, 0, x); i < l.size().value(); i = first_like(l, i + 1, x))
            if (item_equal(l[Int(i)], x) || raised())
                return !raised();
        return false;
    }
    if (is_dict(c))
        return dict_find(c, x).has_value();
    if (is_set(c))
        return set_holds(c, x);
    if (is_range(c)) {
        const RangeObj* r = range_obj(c);
        if (!is_intlike(x))
            return contains_any(list_any(values_of(c)), x);
        return range_holds(int_val(x), r->start, r->step, range_len(r));
    }
    if (const int k = view_kind(c); k >= 0) {   // a key; a value; a (key, value) pair
        const Any d = view_dict(c);
        if (k == 0)
            return dict_find(d, x).has_value();
        if (k == 1)
            return contains_any(list_any(dict_list(d, 1)), x);
        if (!is_tuple(x) || list_of(x).size() != 2)
            return false;
        const std::optional<Any> v = dict_find(d, list_of(x)[Int(0)]);
        if (raised())
            return false;
        return v && item_equal(*v, list_of(x)[Int(1)]);
    }
    if (is_iter(c)) {   // consumed up to the value
        const bool polls = std::exchange(above_rooted, false);
        for (Any v; next_of(c, v);) {
            if (item_equal(v, x) || raised())
                return !raised();
            if (polls)
                shadow::safe_point_with(c, x);
        }
        return false;
    }
    if (Any r; dunder(c, "__contains__"_site, &x, 1, r))
        return !raised() && truth_value(r);
    if (has_method(c, "__iter__"_site) || has_method(c, "__getitem__"_site)) {
        const Any it = make_iter(c);
        return !raised() && contains_any(it, x);
    }
    return not_container(c), false;
}

std::int64_t length(const Any& a)
{
    if (Any members; enum_members(a, members))
        return enum_list(members).size().value();
    if (is_seq(a))
        return seq_size(a);
    if (is_dict(a))
        return dict_len(a);
    if (is_set(a))
        return set_size(a);
    if (view_kind(a) >= 0)
        return dict_len(view_dict(a));
    if (is_range(a))
        return range_len_of(range_len(range_obj(a)));
    Any r;
    if (unary(Op::Len, a, r))
        return r.int_value().value();
    if (dunder(a, "__len__"_site, nullptr, 0, r))
        return raised() ? 0 : len_of(r);
    return type_error(std::string("object of type '") + tp_name(a) + "' has no len()"), 0;
}

Any arithmetic(Op o, const Any& a, const Any& b, bool in);
Any& complex_zero();
Any arithmetic_declined(Op o, const Any& a, const Any& b, bool in);
Any inplace(Op o, const Any& a, const Any& b);
Any range_slice(const RangeObj* r, const Bound& lo, const Bound& hi, Int step);
SetObj* view_and(const Any& a, const Any& b);
bool callable(const Any& f);

// a, b = v: v's values, as many as the targets (CPython's ValueErrors). after >= 0 is
// a, *b, c, d = v (n = 1, after = 2): the starred target's values are a list between the others.
Any unpack(const Any& v, std::int64_t n, std::int64_t after = -1)
{
    if (after < 0 && is_tuple(v) && list_of(v).size() == n)
        return v;
    if (Any members; enum_members(v, members))
        return unpack(list_any(enum_list(members)), n, after);
    if (has_method(v, "__iter__"_site) || has_method(v, "__getitem__"_site)) {
        const Any it = make_iter(v);
        return raised() ? Any() : unpack(it, n, after);
    }
    if (has_table(v) && namedtuple_table(v) == nullptr)
        return type_error(std::string("cannot unpack non-iterable ") + tp_name(v) + " object"), Any();
    if (!known(v) && !is_seq(v) && !is_dict(v) && !is_set(v) && view_kind(v) < 0 && !is_range(v) && !is_iter(v))
        return not_yet(std::string("unpacking a '") + type_name(v) + "'"), Any();
    if (v.kind() != Kind::Str && known(v) && !is_buffer(v))
        return type_error(std::string("cannot unpack non-iterable ") + tp_name(v) + " object"), Any();
    if (after >= 0) {   // every value is taken
        const list<Any> items = values_of(v);
        if (raised())
            return Any();
        const std::int64_t m = items.size().value();
        if (m < n + after)
            return raise_built(FaultKind::ValueError, [&] {
                return "not enough values to unpack (expected at least " + std::to_string(n + after) + ", got " + std::to_string(m) + ")";
            }), Any();
        list<Any> out;
        list<Any> rest;
        for (std::int64_t i = 0; i < n; i++)
            out.append(items[Int(i)]);
        for (std::int64_t i = n; i < m - after; i++)
            rest.append(items[Int(i)]);
        out.append(list_any(rest));
        for (std::int64_t i = m - after; i < m; i++)
            out.append(items[Int(i)]);
        return tuple_any(out);
    }
    if (is_iter(v)) {   // n values, and one more is too many (not drained)
        list<Any> got;
        Any x;
        while (got.size().value() < n && next_of(v, x))
            got.append(x);
        if (raised())
            return Any();
        const std::int64_t k = got.size().value();
        if (k < n)
            return raise_built(FaultKind::ValueError, [&] { return "not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(k) + ")"; }), Any();
        if (next_of(v, x))
            return raise_built(FaultKind::ValueError, [&] { return "too many values to unpack (expected " + std::to_string(n) + ")"; }), Any();
        return tuple_any(got);
    }
    const list<Any> items = values_of(v);
    if (raised())
        return Any();
    const std::int64_t m = items.size().value();
    if (m < n)
        return raise_built(FaultKind::ValueError, [&] { return "not enough values to unpack (expected " + std::to_string(n) + ", got " + std::to_string(m) + ")"; }), Any();
    if (m > n)
        return raise_built(FaultKind::ValueError, [&] { return "too many values to unpack (expected " + std::to_string(n) + (is_seq(v) || is_dict(v) ? ", got " + std::to_string(m) : "") + ")"; }), Any();   // (only these tell their size)
    return tuple_any(items);
}

// key(x) for sorted(), min(), max(), list.sort(): x itself without a key
Any key_of(const Any& key, const Any& x) { return key.is_none() ? x : call_value(key, "", &x, 1); }

// ... of ints, of strs or of floats alone (listsort.hpp)
bool sort_plain(const list<Any>& keys, std::vector<std::int64_t>& places)
{
    const auto key = [&](std::int64_t i) { return keys[Int(i)]; };
    return detail::sort_plain<std::int64_t>(places, key, [](const Any& a, std::int64_t& k) { return is_index(a) && (k = a.int_value().value(), true); })
        || detail::sort_plain<detail::TextKey>(places, key, [](const Any& a, detail::TextKey& k) {
               return a.type() == &StrObject::descriptor && (k = detail::TextKey(str_of(a).view()), true);
           })
        || detail::sort_plain<double>(places, key, [](const Any& a, double& k) { return a.type() == &float_type && (k = a.float_value(), true); });
}

// l sorted in place by <: CPython's sort (listsort.hpp), so its comparisons in its order, and its result where < is no
// total order (a nan)
void sort_list(list<Any> l, bool reverse, const Any& key = Any())
{
    const list<Any> items = l.copy();   // (a key function may change the list)
    list<Any> keys = items;
    if (!key.is_none()) {
        keys = list<Any>::with_room(static_cast<std::size_t>(items.size().value()));
        for (const Any& x : items) {
            const Any k = key_of(key, x);
            if (raised())
                return;
            keys.append(k);
        }
    }
    const std::int64_t m = items.size().value();
    std::vector<std::int64_t> places(static_cast<std::size_t>(m));   // (CPython reverses, sorts, and reverses back)
    for (std::int64_t i = 0; i < m; i++)
        places[static_cast<std::size_t>(i)] = reverse ? m - 1 - i : i;
    if (m > 1 && !sort_plain(keys, places))
        detail::listsort(places.data(), static_cast<std::ptrdiff_t>(m), [&](std::int64_t x, std::int64_t y) {
            return !raised() && order(Op::Lt, keys[Int(x)], keys[Int(y)]);
        });
    if (raised())
        return;
    if (l.size().value() != m)
        return raise_kind(FaultKind::ValueError, "list modified during sort");
    for (std::int64_t i = 0; i < m; i++)
        l.set(Int(i), items[Int(places[static_cast<std::size_t>(reverse ? m - 1 - i : i)])]);
}

// A short list of strs, or of small ints, in its place, by insertion, which leaves equal ones in their order: true where it was
// one. No code of the program's runs, which could see the list half sorted.
bool sorted_short(const list<Any>& l, bool reverse)
{
    ListObject<Any>* const o = static_cast<ListObject<Any>*>(l.object());
    if (snakehead::detail::shared_now(o) || o->items.size() > 16 || is_lent(o) || watching_lists)   // (the lock is for the size of a shared one)
        return false;
    const std::size_t n = o->items.size();
    if (n != 0 && two_small(o->items[0], o->items[0])) {
        for (std::size_t i = 1; i < n; i++)
            if (!two_small(o->items[i], o->items[i]))
                return false;
        for (std::size_t i = 1; i < n; i++) {
            const Any x = o->items[i];
            const std::int64_t v = x.int_value().value();
            std::size_t at = i;
            for (; at > 0; at--) {
                const Any before = o->items[at - 1];
                if (!(reverse ? before.int_value().value() < v : v < before.int_value().value()))
                    break;
                o->items.in_place(at) = before;
            }
            o->items.in_place(at) = x;
        }
        return true;
    }
    for (std::size_t i = 0; i < n; i++)
        if (o->items[i].type() != &StrObject::descriptor)
            return false;
    for (std::size_t i = 1; i < n; i++) {
        const Any x = o->items[i];
        const std::string_view text = str_of(x).view();
        std::size_t at = i;
        for (; at > 0; at--) {
            const Any before = o->items[at - 1];
            const std::string_view its = str_of(before).view();
            if (!(reverse ? its < text : text < its))
                break;
            o->items.in_place(at) = before;
        }
        o->items.in_place(at) = x;
    }
    return true;
}

// Whether comparing it with another such value runs no code of the program's
bool compares_alone(const Any& a, int deep = 20)
{
    switch (a.kind()) {
    case Kind::None: case Kind::Bool: case Kind::Int: case Kind::Float: case Kind::Str: return true;
    default: break;
    }
    if (is_bytes(a))
        return true;
    if (!is_plain_tuple(a) || deep == 0)
        return false;
    const auto& items = static_cast<const ListObject<Any>*>(a.object_unchecked())->items;
    return std::all_of(items.begin(), items.end(), [&](const Any& x) { return compares_alone(x, deep - 1); });
}
// The sort without a key of a list that other threads have too: CPython's is one step for them where no comparison runs code of
// the program's. False: one may, or the others change the list again and again
bool sorted_shared(const list<Any>& l, bool reverse)
{
    if (!snakehead::detail::shared_now(l.object()))
        return false;
    for (int tries = 0; tries < 100; tries++) {
        const list<Any> was = l.copy();
        for (const Any& x : was)
            if (!compares_alone(x))
                return false;
        const list<Any> sorted_l = was.copy();
        sort_list(sorted_l, reverse);
        if (raised() || !check_change(l.object()) || l.put_sorted(was, sorted_l))
            return true;
    }
    return false;
}

// list.sort, as CPython's: the list is empty while its keys are computed and compared, and gets its
// items back in their order where one raises; one that changed the list is a ValueError after it
void sort_in_place(const list<Any>& l, bool reverse, const Any& key)
{
    if (key.is_none() && (sorted_short(l, reverse) || sorted_shared(l, reverse)))
        return;
    const list<Any> items = l.set_aside(), sorted_l = items.copy();
    if (raised() || items.size() == 0)   // (a list that typed code holds a copy of; one empty because another thread sorts it)
        return;
    sort_list(sorted_l, reverse, key);
    const bool done = !raised(), modified = l.put_back(done ? sorted_l : items);
    if (done && modified)
        return raise_kind(FaultKind::ValueError, "list modified during sort", 25);
}

// "name/k1,k2": the name, and the keywords whose values are the last arguments. "name/*": a call
// with spread arguments (f(*xs, **kw)), given as the list of the positional ones and the dict of
// those by keyword (spread_args)
struct Spec {
    std::string_view name;
    detail::Few<std::string_view> kw;
    std::size_t nkw = 0;
    std::size_t npos = 0;
    int number = -1;   // of a built-in: builtin_number(name), where it is known
};

Spec parse_spec(std::string_view spec, std::size_t n)
{
    Spec s;
    s.name = spec;
    if (const std::size_t slash = spec.find('/'); slash != std::string_view::npos) {
        s.name = spec.substr(0, slash);
        for (std::string_view rest = spec.substr(slash + 1); !rest.empty();) {
            const std::size_t comma = rest.find(',');
            s.kw.push_back(rest.substr(0, comma));
            s.nkw++;
            rest = comma == std::string_view::npos ? std::string_view() : rest.substr(comma + 1);
        }
    }
    s.npos = n - s.nkw;
    return s;
}

const Any* items_of(const list<Any>& l) { return static_cast<ListObject<Any>*>(l.object())->items.begin(); }

bool spreads(std::string_view spec) { return spec.ends_with("/*"); }

Any spread_display(std::string_view name, const Any* x, std::size_t n);

// a call's arguments made by "args*1" or "kwargs*" where nothing is to be made: xs of f(*xs) itself, which spread_args
// reads at once, and None for no keyword arguments; false for another display
bool names_alone(const AnyTable& t)
{
    return std::all_of(t.entries.begin(), t.entries.end(), [](const auto& e) { return !e.live || e.key.a.type() == &StrObject::descriptor; });
}
bool spread_as_given(std::string_view name, const Any* x, std::size_t n, Any& out)
{
    if (n == 0)
        return name == "kwargs*";   // (None)
    if (n != 1 || (x[0].type() != &tuple_type && x[0].type() != list_desc()) || name != "args*1")
        return false;
    out = x[0];
    return true;
}

// the arguments of a spread call, positional then by keyword: its Spec, and where they are: in all, or a tuple's own
Spec spread_args(std::string_view spec, const Any* x, list<Any>& all, const Any*& args)
{
    Spec s;
    s.name = spec.substr(0, spec.size() - 2);
    if (x[0].type() == &tuple_type && (x[1].is_none() || (x[1].type() == &DictObject<str, Any>::descriptor && dict_len(x[1]) == 0))) {   // (the caller holds the tuple, and nothing changes it)
        const auto& items = static_cast<const ListObject<Any>*>(x[0].object_unchecked())->items;
        s.npos = items.size();
        args = items.begin();
        return s;
    }
    const Any given = x[0].type() == list_desc() ? x[0] : spread_display("args*1", x, 1);   // (f(*xs, k=v)'s xs, any iterable)
    if (raised())
        return {};
    for (const Any& a : list_of(given))
        all.append(a);
    s.npos = static_cast<std::size_t>(all.size().value());
    if (raised())
        return {};
    if (x[1].type() == &DictObject<str, Any>::descriptor) {
        const auto& t = static_cast<const DictObject<str, Any>*>(x[1].object_unchecked())->table;
        for (std::size_t i = 0, n = static_cast<std::size_t>(t.used); n != 0; i++)
            if (const auto& e = t.entries[i]; e.live) {
                n--;
                s.kw.push_back(e.key.view());   // (the dict, an argument, holds it)
                all.append(e.value);
            }
        s.nkw = s.kw.size();
    } else if (!x[1].is_none()) {
        const std::optional<ADict> named = own_dict(x[1]);   // (made for this call)
        for (auto [k, v] : named.value().items()) {
            s.kw.push_back(str_of(k.a).view());   // (the dict, an argument, holds it)
            all.append(v);
        }
        s.nkw = s.kw.size();
    }
    args = items_of(all);
    return s;
}

// What an error says of the function that is called, as CPython has it: "module.qualname() "; nothing where the function does not know both
std::string called_text(const Any& f, std::string_view method)
{
    bool known_all = true;
    const auto read = [&](const Any& o, std::string_view name) {
        Any r = eval(Op::GetAttr, name, {o});
        if (raised()) {
            take_raised();
            known_all = false;
            return Any();
        }
        return r;
    };
    const Any m = method.empty() ? f : read(f, method);
    const Any name = read(m, "__qualname__"), module = read(m, "__module__");
    if (!known_all || name.kind() != Kind::Str || str_of(name).view() == "function")
        return {};
    const bool shown = module.kind() == Kind::Str && str_of(module).view() != "builtins";
    return (shown ? std::string(str_of(module).view()) + "." : std::string()) + std::string(str_of(name).view()) + "() ";
}

// "list*01", "tuple*...", "set*...": a display, or a call's positional arguments, whose items
// marked 1 are spread; "dict*01", "kwargs*...": a dict's, an item a key and a value (0) or a
// mapping (1), in a call's keyword arguments a name given twice CPython's TypeError.
// "kwargsof*...", "kwargsof:METHOD*...": those of a call of x[0], or of its METHOD, which an error names
Any spread_display(std::string_view name, const Any* x, std::size_t n)
{
    const std::size_t star = name.find('*');
    const std::string_view what = name.substr(0, star), mask = name.substr(star + 1);
    const bool named = what.starts_with("kwargsof");
    if (what == "dict" || what == "kwargs" || named) {
        const bool call = what != "dict";
        const auto callee = [&] { return named ? called_text(x[0], what.size() > 9 ? what.substr(9) : std::string_view()) : std::string(); };
        const Any d = box_adict(ADict());
        auto add = [&](const Any& k, const Any& v) {
            if (call && k.kind() != Kind::Str)
                return type_error("keywords must be strings");
            if (call && dict_find(d, k).has_value() && !raised())
                return type_error(callee() + "got multiple values for keyword argument '" + std::string(str_of(k).view()) + "'");
            if (!raised())
                dict_set(d, k, v);
        };
        std::size_t at = named ? 1 : 0;
        for (const char c : mask) {
            if (c == '0') {
                add(x[at], x[at + 1]);
                if (raised())
                    return Any();
                at += 2;
                continue;
            }
            const Any m = plain_dict(x[at++]);
            if (raised())
                return Any();
            if (Any ks; !is_dict(m) && dunder(m, "keys"_site, nullptr, 0, ks)) {   // an object with keys(), a mapping
                if (raised())
                    return Any();
                for (const Any& k : values_of(ks)) {
                    const Any v = eval(Op::GetItem, "", {m, k});
                    if (!raised())
                        add(k, v);
                    if (raised())
                        return Any();
                }
                if (raised())
                    return Any();
                continue;
            }
            if (!is_dict(m))
                return type_error(call ? callee() + "argument after ** must be a mapping, not " + tp_name(m)
                                : std::string("'") + tp_name(m) + "' object is not a mapping"), Any();
            if (const auto own = own_dict(m); own && !call) {   // (by the hashes it keeps)
                own_dict(d).value().update(*own);
                if (raised())
                    return Any();
                if (!meets_successor(m))
                    continue;
            }
            if (const auto strs = strs_of(m); strs && !call) {   // (a **kwargs, whose keys run no code)
                for (auto [k, v] : strs->stable().items())
                    dict_set(d, of_str(k), v);
                if (raised())
                    return Any();
                continue;
            }
            for (const Any& k : dict_list(m, 0)) {
                if (const std::optional<Any> v = dict_find(m, k); v && !raised())   // (another thread may have taken it)
                    add(k, *v);
                if (raised())
                    return Any();
            }
        }
        return d;
    }
    list<Any> items;
    for (std::size_t i = 0; i < n; i++) {
        if (mask[i] == '0')
            items.append(x[i]);
        else if (x[i].type() == &tuple_type)   // (as it is: nothing changes it)
            for (const Any& v : static_cast<const ListObject<Any>*>(x[i].object_unchecked())->items)
                items.append(v);
        else
            for (const Any& v : values_of(x[i], what == "set" ? nullptr : what == "args" ? no_spread_args : no_spread))
                items.append(v);
        if (raised())
            return Any();
    }
    if (what == "set")
        return set_any(set_of(list_any(items)));
    return what == "tuple" ? tuple_any(items) : list_any(items);
}

// -- methods --

list<Any> strs_any(const list<str>& l)
{
    list<Any> r;
    for (const str& x : l)
        r.append(of_str(x));
    return r;
}

// What FieldFormatter asks of this engine
struct FormatArgs {
    const Spec& spec;
    const Any* args;
    Any mapping;   // format_map's
    Any positional(std::int64_t i)
    {
        if (!mapping.is_none())
            return raise_kind(FaultKind::ValueError, "Format string contains positional fields"), Any();
        if (i >= static_cast<std::int64_t>(spec.npos))
            return raise_built(FaultKind::IndexError, [&] { return "Replacement index " + std::to_string(i) + " out of range for positional args tuple"; }), Any();
        return args[i];
    }
    Any named(std::string_view name)
    {
        if (!mapping.is_none())
            return eval(Op::GetItem, "", {mapping, of_str(str(name))});
        for (std::size_t i = 0; i < spec.nkw; i++)
            if (spec.kw[i] == name)
                return args[spec.npos + i];
        return key_error(of_str(str(name))), Any();
    }
    Any attr(const Any& v, std::string_view name) { return eval(Op::GetAttr, name, {v}); }
    Any item(const Any& v, std::string_view key) { return eval(Op::GetItem, "", {v, of_str(str(key))}); }
    Any item(const Any& v, std::int64_t index) { return eval(Op::GetItem, "", {v, Any::of_int(Int(index))}); }
    std::string text(const Any& v, char conversion, const std::string& s)
    {
        Any x = conversion == 0 ? v : eval(conversion == 's' ? Op::Str : Op::Repr, "", {v});
        if (conversion == 'a' && !raised())
            x = of_str(str(ascii_of(str_of(x).text())));
        if (raised())
            return std::string();
        const Any shown = eval(Op::Format, s, {x});
        return raised() ? std::string() : std::string(str_of(shown).view());
    }
};

// s.format(...), s.format_map(d), s.translate(table) and str.maketrans(...), which read this engine's containers
bool str_containers(const str& s, const Spec& spec, const Any* args, Any& out)
{
    if (spec.name == "format" || (spec.name == "format_map" && spec.npos == 1 && spec.nkw == 0)) {
        FormatArgs of{spec, args, spec.name == "format" ? Any() : args[0]};
        out = of_str(str(FieldFormatter<Any, FormatArgs>{of}.run(s.view())));
        return true;
    }
    if (spec.name == "translate" && spec.npos == 1 && spec.nkw == 0) {
        const Any table = args[0];
        out = of_str(str(translate(s, [&](const Any& code, Any& to) {
            if (is_dict(table)) {
                const std::optional<Any> v = dict_find(table, code);
                if (raised())
                    return false;
                if (v)
                    to = *v;
                return v.has_value();
            }
            to = eval(Op::GetItem, "", {table, code});
            return !raised();
        }, is_dict(table))));
        return true;
    }
    if (spec.name == "maketrans" && spec.nkw == 0) {
        list<Any> flat;
        if (spec.npos == 1 && is_dict(args[0])) {
            for (const Any& kv : dict_list(args[0], 2))
                for (const Any& x : list_of(kv))
                    flat.append(x);
        }
        const Any given = spec.npos == 1 && is_dict(args[0]) ? list_any(flat) : Any();
        const list<Any> pairs = maketrans(spec.npos == 1 ? &given : args, spec.npos);
        if (raised())
            return true;
        const Any d = box_adict(ADict());
        for (std::int64_t i = 0; i < pairs.size().value(); i += 2)
            dict_set(d, pairs[Int(i)], pairs[Int(i + 1)]);   // (an int, or a str of one character: hashable)
        out = d;
        return true;
    }
    return false;
}

// s.name(args...) of a str: dyn::str_call, and here what reads this engine's containers
Any str_method(const Any& self, const Spec& s, const Any* x)
{
    const std::string_view name = s.name;
    const str text = str_of(self);
    if (Any out; str_containers(text, s, x, out))
        return out;
    Any args[4];
    const std::size_t n = s.npos + s.nkw;
    if (n > 4)
        return no_str_method(self, name), Any();
    for (std::size_t i = 0; i < n; i++)
        if (args[i] = indexed(x[i]); raised())
            return Any();
    if (name == "join") {
        const Any& it = args[0];
        if ((known(it) && it.kind() != Kind::Str && !is_buffer(it)) || (has_table(it) && !has_method(it, "__iter__"_site) && !has_method(it, "__getitem__"_site)))
            return type_error("can only join an iterable"), Any();
        list<str> parts;
        const list<Any> items = values_of(it);
        if (raised())
            return Any();
        for (const Any& given : items) {
            if (given.type() == &StrObject::descriptor) [[likely]] {
                parts.append(str_of(given));
                continue;
            }
            const Any v = indexed(given);
            if (raised())
                return Any();
            if (v.kind() != Kind::Str)
                return type_error("sequence item " + std::to_string(parts.size().value()) + ": expected str instance, " + tp_name(given) + " found"), Any();
            parts.append(str_of(v));
        }
        return of_str(text.join(parts));
    }
    StrResult r;
    if ((name == "startswith" || name == "endswith") && is_tuple(args[0])) {   // any of them
        for (const Any& part : list_of(args[0])) {
            if (part.kind() != Kind::Str)
                return type_error("tuple for " + std::string(name) + " must only contain str, not " + tp_name(part)), Any();
            args[0] = part;
            (void)str_call(text, name, args, s.npos, s.kw.data(), s.nkw, r);
            if (raised())
                return Any();
            if (r.value.bool_value())
                return r.value;
        }
        return Any::of_bool(false);
    }
    if (!str_call(text, name, args, s.npos, s.kw.data(), s.nkw, r))
        return no_str_method(self, name), Any();
    if (raised())
        return Any();
    if (r.shape == StrResult::Value)
        return r.value;
    const list<Any> parts = strs_any(r.parts);
    return r.shape == StrResult::List ? list_any(parts) : tuple_any(parts);
}

// l.index(x, start, stop) of a list or a tuple: where x is, from start to before stop
Any index_of_value(const Any& self, const Any* args, std::size_t n)
{
    const list<Any> l = list_of(self);
    const Bound lo = n > 1 ? slice_bound(args[1]) : Bound(nullptr);
    if (raised())
        return Any();
    const Bound hi = n > 2 ? slice_bound(args[2]) : Bound(nullptr);
    if (raised())
        return Any();
    std::int64_t i = lo.given ? lo.value : 0;
    if (i < 0)
        i = std::max<std::int64_t>(i + l.size().value(), 0);
    const std::int64_t end = !hi.given ? INT64_MAX : hi.value < 0 ? hi.value + l.size().value() : hi.value;
    // (its size read each time: an __eq__ may change it)
    for (i = first_like(l, i, args[0]); i < l.size().value() && i < end; i = first_like(l, i + 1, args[0])) {
        const bool same = item_equal(l[Int(i)], args[0]);
        if (raised())
            return Any();
        if (same)
            return Any::of_int(i);
    }
    return raise_kind(FaultKind::ValueError, is_list(self) ? "list.index(x): x not in list" : "tuple.index(x): x not in tuple"), Any();
}

Any list_method(const Any& self, std::string_view name, const Any* args, std::size_t n)
{
    if (changes_list(name) && is_field_list(self)) {
        if (name == "append" && n == 1) {
            if (typed_append(self, args[0]))
                return Any();
            return list_method(self, name, args, n);   // (a list of Anys by now; here and below)
        }
        if (name == "extend" && n == 1 && is_seq(args[0]))
            return typed_splice(self, Bound(Int(INT64_MAX >> 2)), nullptr, Int(1), list_of(args[0]).copy()) ? Any() : list_method(self, name, args, n);
        if (name == "extend" && n == 1 && args[0].kind() != Kind::Str && !is_set(args[0]) && !is_dict(args[0]) && view_kind(args[0]) < 0) {
            const Any it = make_iter(args[0]);   // each value appended as it comes
            if (raised() || !left_fits(it))
                return Any();
            for (Any x; !raised() && next_of(it, x);)
                if (!typed_append(self, x))
                    own_items(self).append(x);
            return Any();
        }
        if (name == "insert" && n == 2 && is_index(args[0])) {
            const Bound at(args[0].int_value());
            return typed_splice(self, at, at, Int(1), list<Any>{args[1]}) ? Any() : list_method(self, name, args, n);
        }
        if (name == "pop" && (n == 0 || (n == 1 && is_index(args[0])))) {
            Any x;
            bool there = false;
            if (!typed_pull(self, n == 0 ? -1 : args[0].int_value().value(), &x, there))
                return list_method(self, name, args, n);
            if (!there && !raised())
                raise_kind(FaultKind::IndexError, seq_size(self) == 0 ? "pop from empty list" : "pop index out of range");
            return x;
        }
        if (name == "clear" && n == 0)
            return typed_erase(self, nullptr, nullptr, Int(1)) ? Any() : list_method(self, name, args, n);
        return change_typed(self, [&](const Any& l) { return list_method(l, name, args, n); });
    }
    list<Any> l = changes_list(name) ? own_items(self) : list_of(self);
    if (name == "append" && n == 1) {
        l.append(args[0]);
        return Any();
    }
    if (name == "pop" && n <= 1) {
        const std::int64_t i = n == 0 ? -1 : need_int(args[0]);   // (what is no int before the empty list)
        if (raised())
            return Any();
        if (n == 0 || l.size() == 0)
            return l.pop();
        return l.pop(Int(i));   // (found and taken out at one moment: other threads may change it)
    }
    if (name == "insert" && n == 2) {
        const std::int64_t at = need_int(args[0]);
        if (!raised())
            l.insert(Int(at), args[1]);
        return Any();
    }
    if (name == "clear" && n == 0) {
        l.clear();
        return Any();
    }
    if (name == "copy" && n == 0)
        return list_any(values_of(self));
    if (name == "reverse" && n == 0) {
        l.reverse();
        return Any();
    }
    if (name == "sort") {
        if (n != 0)
            return type_error("sort() takes no positional arguments"), Any();
        sort_in_place(l, false, Any());
        return Any();
    }
    if (name == "index")
        return index_of_value(self, args, n);
    if (name == "count" || name == "remove") {
        std::int64_t count = 0;
        const bool shared = detail::shared_for_read(l.object());   // (all of it at one moment, T7)
        const list<Any> walked = shared ? l.copy() : l;
        for (std::int64_t i = 0; i < walked.size().value(); i++) {
            if (i = first_like(walked, i, args[0]); i >= walked.size().value())
                break;
            const Any x = walked[Int(i)];
            if (const bool found = item_equal(x, args[0]); raised()) {
                return Any();
            } else if (found) {
                if (name == "remove") {   // (an __eq__ may have shortened it)
                    if (!shared)
                        l.erase_at(i);
                    else if (!l.erase_same(i, x))
                        return list_method(self, name, args, n);   // (another thread took it out meanwhile: looked for again)
                    return Any();
                }
                count++;
            }
        }
        if (name == "count")
            return Any::of_int(count);
        return raise_kind(FaultKind::ValueError, "list.remove(x): x not in list"), Any();
    }
    if (name == "extend" && n == 1) {
        if (is_seq(args[0]) || args[0].kind() == Kind::Str || is_set(args[0]) || is_dict(args[0]) || view_kind(args[0]) >= 0) {
            const list<Any> more = values_of(args[0]);   // (itself, as it is now)
            if (!raised())
                l.extend(more);
            return Any();
        }
        const Any it = make_iter(args[0]);   // any iterable: each value appended as it comes
        if (raised() || !left_fits(it))
            return Any();
        for (Any x; !raised() && next_of(it, x);)
            l.append(x);
        return Any();
    }
    return attribute_error(self, name), Any();
}

Any dict_method(const Any& self, std::string_view name, const Any* args, std::size_t n)
{
    if (const auto own = own_dict(self)) {   // one lookup, one __hash__ an operation, as CPython's
        const ADict d = *own;
        const auto again = [&] { return !raised() && meets_successor(self); };
        if (name == "pop" && (n == 1 || n == 2)) {
            const Any v = d.pop(AnyKey{args[0]}, unbound());
            if (again() && v.type() == &unbound_desc)
                return dict_method(self, name, args, n);
            if (raised() || v.type() != &unbound_desc)
                return v;
            if (n == 2)
                return args[1];
            return key_error(args[0]), Any();
        }
        if (name == "setdefault" && (n == 1 || n == 2)) {
            const Any v = d.setdefault(AnyKey{args[0]}, n == 2 ? args[1] : Any());
            return again() ? dict_method(self, name, args, n) : v;
        }
        if (const auto other = n == 1 && name == "update" ? own_dict(args[0]) : std::nullopt) {
            d.update(*other);
            return again() || (!raised() && meets_successor(args[0])) ? dict_method(self, name, args, n) : Any();
        }
        if (name == "clear" && n == 0) {
            d.clear();
            return again() ? dict_method(self, name, args, n) : Any();
        }
        if (name == "popitem" && n == 0) {
            if (d.size() == 0 && again())
                return dict_method(self, name, args, n);
            if (d.size() == 0)
                return detail::raise_key_of(str("popitem(): dictionary is empty")), Any();
            const auto [k, v] = d.popitem();
            return tuple_any(list<Any>{k.a, v});
        }
    }
    if (name == "get" && (n == 1 || n == 2)) {
        const std::optional<Any> v = dict_find(self, args[0]);
        return v ? *v : (n == 2 ? args[1] : Any());
    }
    const auto strs = strs_of(self);
    if (TypedTable* const t = strs ? nullptr : typed_of(self); t != nullptr) {
        if (name == "pop" && (n == 1 || n == 2)) {
            Any v;
            const bool empty = t->kind->size(t->of) == 0;   // (it hashes no key then)
            if (!empty && typed_take(t, args[0], &v, "dict key"))
                return v;
            return raised() ? Any() : n == 2 ? args[1] : (key_error(args[0]), Any());
        }
        if (name == "setdefault" && (n == 1 || n == 2)) {
            if (const std::optional<Any> v = dict_find(self, args[0]); v || raised())
                return v ? *v : Any();
            dict_set(self, args[0], n == 2 ? args[1] : Any());
            const std::optional<Any> now = raised() ? std::nullopt : dict_find(self, args[0]);
            return now ? *now : Any();
        }
        if (name == "clear" && n == 0)
            return t->kind->clear(t->of), Any();
        if (name == "popitem" && n == 0) {
            Any k, v;
            for (std::int64_t i = t->kind->places(t->of) - 1; i >= 0; i--)
                if (t->kind->entry(t->of, i, &k, &v) && t->kind->take(t->of, k, &v))
                    return tuple_any(list<Any>{k, v});
            return detail::raise_key_of(str("popitem(): dictionary is empty")), Any();
        }
        if (name == "copy" && n == 0) {
            const Any d = box_adict(ADict());
            const list<Any> items = dict_list(self, 2);
            for (const Any& kv : items)
                dict_set(d, list_of(kv)[Int(0)], list_of(kv)[Int(1)]);
            return d;
        }
    }
    if (name == "pop" && (n == 1 || n == 2)) {
        // (of a dict[str, Any]: an adict's is above; one operation, T7)
        str k;
        if (sdict_key(self, args[0], k)) {
            if (const std::optional<Any> v = strs.value().pop_found(k))
                return *v;
        }
        if (raised())
            return Any();
        if (n == 2)
            return args[1];
        return key_error(args[0]), Any();
    }
    if (name == "setdefault" && (n == 1 || n == 2)) {
        const Any v = n == 2 ? args[1] : Any();
        if (str k; sdict_key(self, args[0], k))
            return strs.value().setdefault(k, v);
        if (raised())
            return Any();
        dict_set(self, args[0], v);   // (its TypeError)
        return v;
    }
    if (name == "keys" || name == "values" || name == "items") {
        Object* o = name == "keys" ? static_cast<Object*>(make<ViewObj<0>>()) : name == "values" ? static_cast<Object*>(make<ViewObj<1>>()) : static_cast<Object*>(make<ViewObj<2>>());
        static_cast<ViewObj<0>*>(o)->dict = stored_new(o, self);
        return Any::of_object(name == "keys" ? &ViewObj<0>::descriptor : name == "values" ? &ViewObj<1>::descriptor : &ViewObj<2>::descriptor, o);
    }
    if (name == "clear" && n == 0) {
        strs.value().clear();
        return Any();
    }
    if (name == "copy" && n == 0) {
        if (strs)
            return box(strs->copy());
        if (const auto own = own_dict(self))
            if (const Any made = box_adict(own->copy()); !meets_successor(self))
                return made;
        return dict_method(self, name, args, n);   // (typed code took it meanwhile)
    }
    if (name == "update" && n == 1) {   // another dict, or (key, value) pairs
        if (const Any raw = plain_dict(args[0]); raised() || raw.object() != args[0].object())
            return raised() ? Any() : dict_method(self, name, &raw, 1);
        if (Any ks; dunder(args[0], "keys"_site, nullptr, 0, ks)) {   // an object with keys(): its other[k] of each
            if (raised())
                return Any();
            for (const Any& k : values_of(ks)) {
                const Any v = eval(Op::GetItem, "", {args[0], k});
                if (raised())
                    return Any();
                dict_set(self, k, v);
                if (raised())
                    return Any();
            }
            return Any();
        }
        each_value(is_dict(args[0]) ? list_any(dict_list(args[0], 2)) : args[0], [&, i = std::int64_t{0}](const Any& kv) mutable {
            if (known(kv) && kv.kind() != Kind::Str && !is_buffer(kv))
                return type_error("object is not iterable"), false;
            const list<Any> p = is_seq(kv) ? list_of(kv) : values_of(kv);
            if (raised())
                return false;
            if (p.size() != 2)
                return raise_built(FaultKind::ValueError, [&] {
                    return "dictionary update sequence element #" + std::to_string(i) + " has length " + std::to_string(p.size().value()) + "; 2 is required";
                }), false;
            dict_set(self, p[Int(0)], p[Int(1)]);
            i++;
            return true;
        });
        return Any();
    }
    if (name == "fromkeys" && (n == 1 || n == 2)) {
        const Any d = box_adict(ADict());
        each_value(args[0], [&](const Any& k) { return dict_set(d, k, n == 2 ? args[1] : Any()), true; });
        return d;
    }
    if (name == "popitem" && n == 0) {
        if (dict_len(self) == 0)
            return detail::raise_key_of(str("popitem(): dictionary is empty")), Any();
        const auto [k, v] = strs.value().popitem();
        return tuple_any(list<Any>{of_str(k), v});
    }
    return attribute_error(self, name), Any();
}

Any set_method(const Any& self, std::string_view name, const Any* args, std::size_t n);
// A method that changes a set that typed code holds
Any change_typed_set(const Any& self, const TypedTable* t, std::string_view name, const Any* args, std::size_t n)
{
    const auto put = [&](const Any& x) { typed_put(t, x, Any(), "set element"); };
    if (name == "add" && n == 1)
        return put(args[0]), Any();
    if ((name == "discard" || name == "remove") && n == 1) {
        if (!typed_take(t, args[0], nullptr, "set element") && !raised()) {
            if ((void)py_hash(args[0], "set element"); !raised() && name == "remove")
                key_error(args[0]);
        }
        return Any();
    }
    if (name == "clear" && n == 0)
        return t->kind->clear(t->of), Any();
    if (name == "pop" && n == 0) {
        Any key;
        return t->kind->pop(t->of, &key) ? key : (detail::raise_key_of(str("pop from an empty set")), Any());
    }
    const char op = name == "update" ? '|' : name == "intersection_update" ? '&' : name == "difference_update" ? '-' : name == "symmetric_difference_update" ? '^' : 0;
    const auto refuse = [&](const Any& x) { return refuse_table(t, std::string(name) + "() with a " + type_name(x) + " of other elements"), Any(); };
    // what the method makes of a set of dynamic code with these slots, which are the typed one's then: the order is CPython's
    const auto by_copy = [&](const Any* xs, std::size_t count) {
        const Any now = set_any(set_read(self));
        (void)set_method(now, name, xs, count);
        return !raised() && (t->kind->change(t->of, '=', now) || raised());
    };
    if (op == '&' && (n != 1 || !is_set(args[0])))   // (unchanged where an argument raises)
        return n == 0 || by_copy(args, n) || raised() ? Any() : refuse(args[0]);
    for (std::size_t i = 0; op != 0 && i < n && !raised(); i++) {
        const Any& x = args[i];
        if (is_set(x) && (t->kind->change(t->of, op, x) || raised()))
            continue;
        if (op == '-') {
            const auto take = [&](const Any& k) {
                if (!typed_take(t, k, nullptr, "set element") && !raised())
                    (void)py_hash(k, "set element");
                return !raised();
            };
            each_value(x, take);
            if (!raised())
                (void)t->kind->change(t->of, op, set_any(new_set()));   // (the table made anew where many are gone)
        } else if (op == '|' && !is_set(x) && !is_dict(x)) {
            each_value(x, [&](const Any& k) { return put(k), true; });
        } else if ((op == '|' && is_set(x)) || (!by_copy(&x, 1) && !raised())) {
            return refuse(x);
        }
    }
    return op != 0 ? Any() : (attribute_error(self, name), Any());
}

Any set_method(const Any& self, std::string_view name, const Any* args, std::size_t n)
{
    // (what changes it asks for it to be changed; the others read)
    static constexpr std::string_view changing[] = {"add", "discard", "remove", "pop", "clear", "update", "intersection_update", "difference_update", "symmetric_difference_update"};
    const bool change = !is_frozenset(self) && std::find(std::begin(changing), std::end(changing), name) != std::end(changing);
    SetObj* const so = change ? set_write(self) : set_read(self);
    if (so == nullptr)
        return change_typed_set(self, typed_of(self), name, args, n);
    if (is_frozenset(self)) {
        if (!has_builtin_method("frozenset", name))
            return attribute_error(self, name), Any();
        if (name == "copy" && n == 0)
            return self;
    }
    if (name == "add" && n == 1) {
        set_add(so, args[0]);
        return Any();
    }
    if (name == "discard" && n == 1) {
        set_discard(so, args[0]);
        return Any();
    }
    if (name == "remove" && n == 1) {
        if (!set_discard(so, args[0]) && !raised())
            return key_error(args[0]), Any();
        return Any();
    }
    if (name == "pop" && n == 0)
        return set_pop(so);
    if (name == "clear" && n == 0) {
        set_clear(so);
        return Any();
    }
    if (name == "copy" && n == 0)
        return set_any(set_copy(so));
    if (name == "update") {
        for (std::size_t i = 0; i < n && !raised(); i++)
            set_update(so, args[i]);
        return Any();
    }
    if (name == "union") {
        const bool first = n != 0 && is_set(args[0]);
        SetObj* r = first ? set_union(so, set_read(args[0])) : set_copy(so);
        if (raised())
            return Any();
        for (std::size_t i = first ? 1 : 0; i < n && !raised(); i++)
            if (!(is_set(args[i]) && set_read(args[i]) == so))
                set_update(r, args[i]);
        return set_like(self, r);
    }
    if (name == "intersection") {
        SetObj* r = so;
        for (std::size_t i = 0; i < n && !raised(); i++)
            r = set_intersection(r, args[i]);
        return set_like(self, n == 0 ? set_copy(so) : r);
    }
    if (name == "difference") {
        if (n == 0)
            return set_like(self, set_copy(so));
        SetObj* r = set_difference(so, args[0]);
        if (raised())
            return Any();
        for (std::size_t i = 1; i < n && !raised(); i++)
            set_difference_update(r, args[i]);
        return set_like(self, r);
    }
    if (name == "symmetric_difference" && n == 1) {
        const Any other = is_set(args[0]) ? args[0] : set_any(set_of(args[0]));
        return raised() ? Any() : set_like(self, set_symmetric_difference(so, other));
    }
    if (name == "intersection_update") {
        SetObj* r = so;
        for (std::size_t i = 0; i < n; i++) {
            r = set_intersection(r, args[i]);
            if (raised())
                return Any();
        }
        if (r == so)
            return Any();
        if (const Locked hold(so); so->gone_to() == nullptr) {   // its table becomes the result's (set_swap_bodies)
            so->table.swap(r->table);
            so->fill = r->fill;
            so->used = r->used;
            table_moved(so, r->mask);
            so->mask = r->mask;
            return Any();
        }
        return change_typed_set(self, typed_of(self), name, args, n);
    }
    if (name == "difference_update") {
        for (std::size_t i = 0; i < n && !raised(); i++)
            set_difference_update(so, args[i]);
        return Any();
    }
    if (name == "symmetric_difference_update" && n == 1) {
        set_symmetric_difference_update(so, args[0]);
        return Any();
    }
    if (name == "issubset" && n == 1)
        return Any::of_bool(set_issubset(so, args[0]));
    if (name == "issuperset" && n == 1)
        return Any::of_bool(set_issuperset(so, args[0]));
    if (name == "isdisjoint" && n == 1)
        return Any::of_bool(set_isdisjoint(so, args[0]));
    return attribute_error(self, name), Any();
}

Any call_method(const Any& self, const Spec& s, const Any* args, std::size_t n, bool held = true);
Any call_with_self(const Any& f, const Any& self, const Spec& s, const Any* args, bool held);

Any builtin(const Spec& s, const Any* x, std::size_t n);


// -- dict views as sets (Objects/dictobject.c), and what changes in place --

SetObj* view_set(const Any& v) { return is_set(v) ? set_copy(set_read(v)) : set_of(v); }
bool set_view(const Any& v) { return view_kind(v) == 0 || view_kind(v) == 2; }   // (not dict_values)

// view & other: a new set of what is in both, met in the shorter one's order
SetObj* view_and(const Any& a, const Any& b)
{
    Any self = set_view(a) ? a : b, other = set_view(a) ? b : a;
    const std::int64_t n = length(self);   // (of a view or a set: it raises nothing)
    if (is_set(other) && set_size(other) <= n)
        return set_intersection(set_read(other), self);
    if (set_view(other) && length(other) > n)
        std::swap(self, other);
    SetObj* r = new_set();
    for (const Any& x : values_of(other)) {
        if (contains_any(self, x) && !raised())
            set_add(r, x);
        if (raised())
            break;
    }
    return r;
}

// a op b where one is a dict's keys or items: a new set
Any view_binary(Op op, const Any& a, const Any& b)
{
    if (op == Op::And)
        return set_any(view_and(a, b));
    SetObj* r = view_set(a);
    if (raised())
        return Any();
    if (op == Op::Or)
        set_update(r, b);
    else if (op == Op::Sub)
        set_difference_update(r, b);
    else if (const Any other = is_set(b) ? b : set_any(set_of(b)); !raised())
        set_symmetric_difference_update(r, other);
    return set_any(r);
}

bool view_subset(const Any& a, const Any& b)
{
    for (const Any& x : values_of(a))
        if (!contains_any(b, x) || raised())
            return false;
    return true;
}

// a op b of dict views or sets, one a view: by their sizes, then the smaller's members
bool view_compare(Op op, const Any& a, const Any& b)
{
    const std::int64_t n = length(a), m = length(b);
    switch (op) {
    case Op::Eq: return n == m && view_subset(a, b);
    case Op::Lt: return n < m && view_subset(a, b);
    case Op::Le: return n <= m && view_subset(a, b);
    case Op::Gt: return n > m && view_subset(b, a);
    default: return n >= m && view_subset(b, a);
    }
}

// f(args...) of a value: a bound method, an object whose class has __call__
// what dynamic_bytes.cpp asks of this engine
constexpr BytesHost bytes_host{
    [](const Any& a, list<Any>& out) {
        if ((known(a) && a.kind() != Kind::Str && !is_buffer(a)) || (has_table(a) && !has_method(a, "__iter__"_site) && !has_method(a, "__getitem__"_site))
            || is_func(a) || is_bound(a))
            return false;
        out = values_of(a);
        return true;
    },
    [](const Any& a) { return indexed(a); },
    [](const Any& a) { return truth_value(a); },
    [](const Any& a) {
        const bool number = is_num(a) || (has_table(a) && (has_method(a, "__float__"_site) || has_method(a, "__index__"_site)));
        return number ? eval(Op::Float, "", {a}) : Any();
    },
    [](const Any& a, Any& out) {
        if (!has_table(a) || !has_method(a, "__bytes__"_site))
            return false;
        out = eval(Op::CallMethod, "__bytes__", {a});
        return true;
    }};

// Whether the class is an exception's that has no __init__ of its own: BaseException's keeps the arguments
bool keeps_arguments(const ClassTable& t)
{
    return t.ninit == 0 && t.make != nullptr && !std::string_view(t.init_name).ends_with("__") && is_subtype(t.type, &BaseException::descriptor);
}
// The exception [made], of a class without an __init__ of its own, given its args
Any exception_of_args(Any made, const Any* args, std::size_t n)
{
    if (raised())
        return Any();
    tuple_of<Any> given;
    for (std::size_t i = 0; i < n; i++)
        given.append(args[i]);
    BaseException* const e = static_cast<BaseException*>(made.object());
    if (n >= 2 && n <= 5 && is_instance(e, &OSError::descriptor))
        os_error_of_args(e, given);
    else
        e->set_args(given.object());
    if (n == 5 && is_instance(e, &UnicodeError::descriptor))
        snakehead::detail::unicode_error_of_args(static_cast<UnicodeError*>(e), given);
    return made;
}

Any exception_of(const ClassTable& t, const Any* args, std::size_t n) { return exception_of_args(t.make(nullptr), args, n); }

// stdlib/_dyn_functools.py's partial: the places of its attributes, once an object of it was called
struct PartialClass {
    const Descriptor* type;
    const Field *func, *args, *keywords;
};
const PartialClass* partial_class(const Descriptor* type)
{
    static std::atomic<const PartialClass*> known = nullptr;
    if (const PartialClass* const c = known.load(std::memory_order_acquire); c != nullptr)
        return c->type == type ? c : nullptr;
    if (type->module == nullptr || std::string_view(type->module) != "functools" || std::string_view(type_short_name(type)) != "partial")
        return nullptr;
    static const PartialClass made{type, find_field(type, "func"), find_field(type, "args"), find_field(type, "keywords")};
    if (made.func == nullptr || made.args == nullptr || made.keywords == nullptr)
        return nullptr;
    known.store(&made, std::memory_order_release);
    return &made;
}
Any call_spec(const Any& f, const Spec& s, const Any* args, bool held);
// f(args...) of such an f, as its __call__() has it; false: too many arguments for the places here
bool call_partial(const PartialClass& c, const Any& f, const Spec& s, const Any* args, bool held, Any& out)
{
    const Any func = field_get(c.func, f.object()), first = field_get(c.args, f.object()), named = field_get(c.keywords, f.object());
    // (the keywords of the __init__, a dict[str, Any], or one that the program put there)
    const auto* const given_names = named.type() == &DictObject<str, Any>::descriptor ? &static_cast<const DictObject<str, Any>*>(named.object_unchecked())->table : nullptr;
    if (first.type() != &tuple_type || given_names == nullptr)
        return false;
    const auto& before = static_cast<const ListObject<Any>*>(first.object_unchecked())->items;
    const std::size_t npos = before.size() + s.npos;
    if (given_names->used == 0 && s.nkw == 0 && npos <= 4 && is_func(func)) {
        Any few[4];
        std::copy(before.begin(), before.end(), few);
        std::copy(args, args + s.npos, few + before.size());
        out = call_function(func_obj(func), few, npos, nullptr, 0, held);
        return true;
    }
    Any all[max_params];
    if (npos + static_cast<std::size_t>(given_names->used) + s.nkw > max_params)
        return false;
    std::copy(before.begin(), before.end(), all);
    std::copy(args, args + s.npos, all + before.size());
    Spec given;
    given.npos = npos;
    for (std::size_t i = 0, n = static_cast<std::size_t>(given_names->used); n != 0; i++)   // (a keyword of the call's instead of the same one of f's, in its place)
        if (const auto& e = given_names->entries[i]; e.live) {
            n--;
            given.kw.push_back(e.key.view());
            all[npos + given.nkw++] = e.value;
        }
    const std::size_t own = given.nkw;
    for (std::size_t k = 0; k < s.nkw; k++) {
        std::size_t i = 0;
        while (i < own && given.kw[i] != s.kw[k])
            i++;
        if (i == own) {
            given.kw.push_back(s.kw[k]);
            i = given.nkw++;
        }
        all[npos + i] = args[s.npos + k];
    }
    out = call_spec(func, given, all, held);
    return true;
}

Any call_spec(const Any& f, const Spec& s, const Any* args, bool held = true)
{
    const LargeFrame frame(s.nkw != 0 ? 1 : 0);   // (by keywords through eval(), as well)
    if (!frame.in())
        return Any();
    if (f.kind() == Kind::Type) {   // a class: an object of it made with the arguments
        if (is_protocol(f.type_value()))
            return type_error("Protocols cannot be instantiated"), Any();
        if (const std::string* const text = abstract_text(f.type_value())) [[unlikely]]
            return type_error(*text), Any();
        const ClassTable* t = table_of(f.type_value());
        if (t == nullptr)
            if (const std::string_view of = type_short_name(f.type_value()), made = container_made(f.type_value()); !made.empty() || builtin_type(of) == f.type_value()) {
                Spec b = s;
                b.name = made.empty() ? of : made;
                return builtin(b, args, s.npos + s.nkw);
            }
        if (Any members, m; enum_members(f, members)) {   // an Enum: the member with that value
            const auto shown = [&] { return type_attr_name(f.type_value()).text(); };
            if (s.npos != 1 || s.nkw != 0)
                return type_error(shown() + "(...) of an Enum takes a member's value"), Any();
            if (!enum_find(members, args[0], m) && !raised())
                m = eval(Op::CallMethod, "_missed_", {f, args[0]});
            if (!raised() && m.kind() == Kind::None)
                return raise_built(FaultKind::ValueError, [&] { return text(args[0], false) + " is not a valid " + type_attr_qualname(f.type_value()).text(); }), Any();
            return m;
        }
        if (t == nullptr && is_subtype(f.type_value(), &BaseException::descriptor) && s.nkw == 0) {
            if (f.type_value() == &OSError::descriptor && s.npos >= 2 && s.npos <= 5) {   // (of the class its errno has)
                tuple_of<Any> given;
                for (std::size_t i = 0; i < s.npos; i++)
                    given.append(args[i]);
                return box(static_cast<const Object*>(os_error_for(given)));
            }
            if (BaseException* const e = make_built_in_exception(f.type_value()); e != nullptr)
                return exception_of_args(box(static_cast<const Object*>(e)), args, s.npos);
        }
        if (t == nullptr || t->make == nullptr)
            return not_yet("making a '" + type_attr_name(f.type_value()).text() + "' from its type object"), Any();
        if (const Method* const own = find_member(f.type_value(), "_snk_make").method; own != nullptr && t->itself != nullptr)   // (a class with a __new__)
            return call_bound(t->itself(), own, args, s.npos, s.kw.data(), s.nkw, held);
        const std::string_view shown = t->init_name;
        if (s.npos + s.nkw != 0 && t->ninit == 0 && !shown.ends_with("__")) {
            if (!is_subtype(f.type_value(), &BaseException::descriptor))
                return type_error(std::string(shown) + "() takes no arguments"), Any();
            if (s.nkw != 0)
                return type_error(std::string(shown) + "() takes no keyword arguments"), Any();
            const Unrooted unrooted(held);
            return exception_of_args(t->make(nullptr), args, s.npos);
        }
        if (s.nkw == 0 && s.npos == t->ninit && plain_params(t->init_params, t->ninit)) [[likely]] {
            const Unrooted unrooted(held);   // (as call_bound's)
            return t->make(args);
        }
        SNAKEHEAD_BOUND(bound, t->ninit);
        bind_args(shown, t->init_params, t->ninit, 1, args, s.npos, s.kw.data(), s.nkw, bound);
        if (raised())
            return Any();
        const Unrooted unrooted(held);
        return t->make(bound);
    }
    if (is_func(f))
        return call_function(func_obj(f), args, s.npos, s.kw.data(), s.nkw, held);
    if (is_native_bound(f)) {
        Spec m = s;
        m.name = str_of(native_bound(f)->name).view();
        if (native_bound(f)->self.kind() == Kind::Type) {   // str.upper(s)
            const Descriptor* t = native_bound(f)->self.type_value();
            if (const Method* const own = m.name == "_make" && namedtuple_of(t) != nullptr ? nullptr : find_member(t, m.name).method; own != nullptr) {   // C.m(o, ...), C a class of the program
                if (const ClassTable* const c = table_of(t); own->class_level && c != nullptr && c->itself != nullptr)
                    return call_bound(c->itself(), own, args, s.npos, s.kw.data(), s.nkw, held);
                if (own->class_level)
                    return refusal("a static or class method of a class that is a value is not supported in dynamic code yet: name the class"), Any();
                if (s.npos == 0)
                    return missing_self(t, m.name), Any();
                if (!instance_of(args[0], t))
                    return refusal(type_attr_qualname(t).text() + "." + std::string(m.name) + "() of a '" + type_name(args[0]) + "', which is no object of the class, is not supported in dynamic code yet"), Any();
                if (const Descriptor* const k = seen_as(type_of_value(args[0]), t); k != t)   // (its copy's method: the objects are laid out otherwise)
                    return call_bound(args[0], find_member(k, m.name).method, args + 1, s.npos - 1, s.kw.data(), s.nkw, held);
                return call_bound(args[0], own, args + 1, s.npos - 1, s.kw.data(), s.nkw, held);
            }
            if (const ClassTable* tuple = m.name == "_make" ? namedtuple_of(t) : nullptr; tuple != nullptr) {
                if (s.npos != 1 || s.nkw != 0)
                    return type_error(type_attr_name(t).text() + "._make() takes 2 positional arguments but " + std::to_string(s.npos + 1) + (s.npos == 0 ? " was" : " were") + " given"), Any();
                const list<Any> items = values_of(args[0]);
                if (raised())
                    return Any();
                const std::int64_t given = items.size().value();
                if (given != tuple->ndata)
                    return type_error("Expected " + std::to_string(tuple->ndata) + " arguments, got " + std::to_string(given)), Any();
                Spec made;
                made.npos = static_cast<std::size_t>(given);
                return call_spec(native_bound(f)->self, made, static_cast<ListObject<Any>*>(items.object())->items.begin(), held);
            }
            if (m.name == "fromkeys")   // a class method
                return dict_method(box_adict(ADict()), m.name, args, s.npos);
            if (m.name == "maketrans" && std::string_view(t->name) == "str")   // a static method
                return call_method(of_str(str("")), m, args, s.npos + s.nkw, held);
            if (Any out; type_method(t->name, m.name, args, s.npos, s.kw.data(), s.nkw, bytes_host, out))
                return out;
            if (s.npos == 0)
                return type_error("unbound method " + std::string(t->name) + "." + std::string(m.name) + "() needs an argument"), Any();
            if (!instance_of(args[0], t))
                return type_error("descriptor '" + std::string(m.name) + "' for '" + t->name + "' objects doesn't apply to a '" + type_name(args[0]) + "' object"), Any();
            if (const Descriptor* const base = held_base(args[0], t); base != nullptr)   // dict.get(d, k), d of a class below dict: not d.get()
                if (const Method* const own = find_member(base, m.name).method; own != nullptr && !own->class_level)
                    return call_bound(args[0], own, args + 1, s.npos - 1, s.kw.data(), s.nkw, held);
            m.npos--;
            return call_method(args[0], m, args + 1, m.npos + m.nkw, held);
        }
        return call_method(native_bound(f)->self, m, args, s.npos + s.nkw, held);
    }
    if (is_bound(f)) {
        const BoundObj* b = bound_obj(f);
        return b->method != nullptr ? call_bound(b->self, b->method, args, s.npos, s.kw.data(), s.nkw, held)
                                    : call_with_self(b->func, b->self, s, args, held);
    }
    if (has_table(f)) {
        if (const PartialClass* const c = partial_class(f.type())) {
            Any out;
            if (call_partial(*c, f, s, args, held, out))
                return out;
        }
        if (const Method* const own = method_at(f, "__call__"_site))
            return call_bound(f, own, args, s.npos, s.kw.data(), s.nkw, held);
        return not_callable(f), Any();
    }
    if (known(f) || is_seq(f) || is_dict(f) || is_set(f) || is_range(f) || view_kind(f) >= 0 || is_iter(f))
        return not_callable(f), Any();
    return not_yet(std::string("a call of a '") + type_name(f) + "'"), Any();
}

bool callable(const Any& f) { return is_func(f) || is_bound(f) || is_native_bound(f) || f.kind() == Kind::Type || has_method(f, "__call__"_site); }

Any call_value(const Any& f, std::string_view spec, const Any* args, std::size_t n)
{
    return call_spec(f, parse_spec(spec, n), args);
}

// n._replace(k=v...), n._asdict() and tuple's methods of a NamedTuple; false for another name
bool namedtuple_method(const Any& n, const ClassTable* t, const Spec& s, const Any* args, Any& out)
{
    if (s.name == "_asdict" && s.npos == 0 && s.nkw == 0) {
        const list<Any> items = namedtuple_items(n, t);
        out = box_adict(ADict());
        for (std::uint16_t i = 0; i < t->ndata; i++)
            dict_set(out, of_str(str(t->data[i].name)), items[Int(i)]);
        return true;
    }
    if (s.name == "_replace" && t->make != nullptr) {
        if (s.npos != 0)
            return type_error(std::string(type_name(n)) + "._replace() takes 1 positional argument but " + std::to_string(s.npos + 1) + " were given"), true;
        list<Any> items = namedtuple_items(n, t);
        list<Any> unknown;
        for (std::size_t k = 0; k < s.nkw; k++) {
            std::uint16_t i = 0;
            while (i < t->ndata && s.kw[k] != t->data[i].name)
                i++;
            if (i == t->ndata)
                unknown.append(of_str(str(s.kw[k])));
            else
                items.set(Int(i), args[k]);
        }
        if (unknown.size() != 0)
            return type_error("Got unexpected field names: " + text(list_any(unknown), false)), true;
        const ClassTable* const own = table_of(n.type());   // (a class below the one with the fields)
        const Any made = (own != nullptr && own->make != nullptr ? own : t)->make(static_cast<ListObject<Any>*>(items.object())->items.begin());
        out = made;
        return true;
    }
    if (s.name == "index" || s.name == "count" || s.name.starts_with("__")) {
        out = call_method(tuple_any(namedtuple_items(n, t)), s, args, s.npos + s.nkw);
        return true;
    }
    return false;
}

// f(self, args...) of a function that is a method by a class attribute
Any call_with_self(const Any& f, const Any& self, const Spec& s, const Any* args, bool held)
{
    list<Any> all;
    all.append(self);
    for (std::size_t i = 0; i < s.npos + s.nkw; i++)
        all.append(args[i]);
    return call_function(func_obj(f), static_cast<ListObject<Any>*>(all.object())->items.begin(), s.npos + 1, s.kw.data(), s.nkw, held);
}

bool is_exception_value(const Any& v) { return v.object() != nullptr && !known(v) && is_instance(v.object(), &BaseException::descriptor); }
void add_note_of(const Any& e, const Any& note)
{
    if (note.kind() != Kind::Str)
        return type_error("add_note() argument must be str, not " + std::string(tp_name(note)));
    exception_add_note(static_cast<BaseException*>(e.object()), str_of(note));
}

Any call_method(const Any& self, const Spec& s, const Any* args, std::size_t n, bool held)
{
    const std::string_view name = s.name;
    if (has_table(self)) {   // an attribute of the object holding a callable, then its class's method
        if (const Field* f = find_field(self, name); f != nullptr && (f->has == nullptr || f->has(self.object())))
            return call_spec(field_get(f, self.object()), s, args, held);
        if (const std::optional<Any> x = extra_attr(self, name))
            return call_spec(*x, s, args, held);
        const ClassMember c = find_member(self, name);
        if (c.method != nullptr)
            return call_bound(self, c.method, args, s.npos, s.kw.data(), s.nkw, held);
        if (c.attr != nullptr) {
            const Any f = c.attr->get(self.object());
            return c.attr->set != &property_set && binds(f) ? call_with_self(f, self, s, args, held) : call_spec(f, s, args, held);
        }
        if (const ClassTable* t = namedtuple_table(self))
            if (Any out; namedtuple_method(self, t, s, args, out))
                return out;
        if (name == "add_note" && n == 1 && is_exception_value(self))
            return add_note_of(self, args[0]), Any();
        if (name == "with_traceback" && n == 1 && is_exception_value(self))
            return with_traceback_of(self, args[0]);
        if (Any f; asked_getattr(self, name, f))
            return raised() ? Any() : call_spec(f, s, args, held);
        return attribute_error(self, name), Any();
    }
    if (s.nkw == 0) {   // the commonest calls, the number of their arguments right, before the checks of the others
        if (is_list(self) && ((n == 1 && name == "append") || (n == 0 && name == "pop")))
            return list_method(self, name, args, n);
        if ((n == 1 || n == 2) && name == "get" && is_dict(self))
            return dict_method(self, name, args, n);
    }
    if (Any f; !function_dicts().is_none() && (is_func(self) || is_bound(self) || is_native_bound(self)) && function_attr(self, name, f))
        return call_spec(f, s, args, held);
    if (self.kind() == Kind::Type) {   // dict.fromkeys(xs), str.upper(s)
        const Any f = eval(Op::GetAttr, name, {self});
        return raised() ? Any() : call_spec(f, s, args, held);
    }
    if (Op op; s.nkw == 0 && dunder_operation(name, n, op) && has_builtin_method(type_name(self), name)) {
        if (n == 0)
            return eval(op, "", {self});
        // `x in xs` takes its operands the other way round
        return op == Op::Contains ? eval(op, "", {args[0], self}) : n == 1 ? eval(op, "", {self, args[0]}) : eval(op, "", {self, args[0], args[1]});
    }
    if (is_intlike(self) && name == "to_bytes")
        return int_to_bytes(self, args, s.npos, s.kw.data(), s.nkw, bytes_host);
    if (NumberResult r; n == 0 && number_method(self, name, r))
        return r.pair ? tuple_any(list<Any>{r.value, r.second}) : r.value;
    if (name == "update" && is_dict(self)) {   // d.update(other, k=v, ...)
        if (s.npos > 1)
            return type_error("update expected at most 1 argument, got " + std::to_string(s.npos)), Any();
        if (s.npos == 1)
            (void)dict_method(self, name, args, 1);
        for (std::size_t i = 0; i < s.nkw && !raised(); i++)
            dict_set(self, of_str(str(s.kw[i])), args[s.npos + i]);
        return Any();
    }
    (void)check_method_args(self, name, s.npos, s.nkw);
    if (raised())
        return Any();
    if (self.kind() == Kind::Str)
        return str_method(self, s, args);
    if (is_array(self)) {
        Any out;
        if (s.nkw != 0)
            return type_error("array." + std::string(name) + "() takes no keyword arguments"), Any();
        return array_call(self, name, args, s.npos, array_host, out) ? out : (attribute_error(self, name), Any());
    }
    if (is_bytes_like(self)) {
        BytesResult r;
        if (!bytes_call(self, name, args, s.npos, s.kw.data(), s.nkw, bytes_host, r))
            return attribute_error(self, name), Any();
        return r.shape == BytesResult::Value ? r.value : r.shape == BytesResult::List ? list_any(r.parts) : tuple_any(r.parts);
    }
    if (s.nkw != 0) {
        // list.sort(reverse=), the one method with keyword arguments here yet
        if (name == "sort" && is_list(self) && s.npos == 0) {   // sort(key=, reverse=)
            Any key, reverse = Any::of_bool(false);
            for (std::size_t i = 0; i < s.nkw; i++) {
                if (s.kw[i] == "key")
                    key = args[i];
                else if (s.kw[i] == "reverse")
                    reverse = args[i];
                else
                    return type_error("sort() got an unexpected keyword argument '" + std::string(s.kw[i]) + "'"), Any();
            }
            const bool down = truth_value(reverse);
            if (raised())
                return Any();
            const auto sort = [&](const Any& l) { return sort_in_place(own_items(l), down, key), Any(); };
            return is_field_list(self) ? change_typed(self, sort, !key.is_none()) : sort(self);
        }
        return not_yet(std::string(type_name(self)) + "." + std::string(name) + "() with keyword arguments"), Any();
    }
    if (is_list(self))
        return list_method(self, name, args, n);
    if (is_tuple(self) && name == "index")
        return index_of_value(self, args, n);
    if (is_tuple(self) && name == "count") {
        std::int64_t count = 0;
        const list<Any> items = list_of(self);
        for (std::int64_t i = first_like(items, 0, args[0]); i < items.size().value(); i = first_like(items, i + 1, args[0]))
            if (const bool found = item_equal(items[Int(i)], args[0]); raised())
                return Any();
            else if (found)
                count++;
        return Any::of_int(count);
    }
    if (is_range(self) && (name == "index" || name == "count") && !is_num(args[0])) {   // (by ==, one after another)
        const Any items = list_any(values_of(self));
        if (name == "index" && !contains_any(items, args[0]) && !raised())
            return raise_kind(FaultKind::ValueError, "sequence.index(x): x not in sequence"), Any();
        return raised() ? Any() : list_method(items, name, args, 1);
    }
    if (is_range(self) && (name == "index" || name == "count")) {
        const bool in = contains_any(self, args[0]);
        if (raised())
            return Any();
        if (name == "count")
            return Any::of_int(in ? 1 : 0);
        if (!in)
            return raise_kind(FaultKind::ValueError, args[0].kind() == Kind::Float ? "sequence.index(x): x not in sequence" : "range.index(x): x not in range"), Any();
        const RangeObj* r = range_obj(self);
        return Any::of_int((float_or_int(args[0]) - r->start) / r->step);
    }
    if (view_kind(self) == 0 || view_kind(self) == 2)
        if (name == "isdisjoint")
            return Any::of_bool(view_and(self, args[0])->used == 0);
    if (is_dict(self))
        return dict_method(self, name, args, n);
    if (is_set(self))
        return set_method(self, name, args, n);
    if (is_iter(self) && std::string_view(self.type()->name) == "generator" && (name == "send" || name == "throw" || name == "close")) {
        if (name == "close")
            return dyn_iter(self)->close();
        if (name == "throw") {
            if (n == 0 || n > 3)
                return type_error(n == 0 ? "throw expected at least 1 argument, got 0" : "throw expected at most 3 arguments, got " + std::to_string(n)), Any();
            const Any& e = args[0];
            // (the signature of old, throw(type, value, traceback): the exception made is a call's of the class)
            if (n == 3 && !args[2].is_none())
                return refusal("throw() with a traceback is not supported in dynamic code yet"), Any();
            if (n > 1 && !args[1].is_none()) {
                if (e.kind() == Kind::Type || e.object() == nullptr || known(e) || !is_instance(e.object(), &BaseException::descriptor))
                    return refusal("throw() of a class and a value is not supported in dynamic code yet: give it an exception"), Any();
                return type_error("instance exception may not have a separate value"), Any();
            }
            if (e.kind() == Kind::Type)   // (a class written in the call is made an exception by the compiler)
                return refusal("throw() of a class that is a value is not supported in dynamic code yet: give it an exception"), Any();
            if (e.object() == nullptr || known(e) || !is_instance(e.object(), &BaseException::descriptor))
                return type_error("exceptions must be classes or instances deriving from BaseException, not " + std::string(tp_name(e))), Any();
            return dyn_iter(self)->throw_in(static_cast<BaseException*>(e.object()));
        }
        if (Any r; n == 1 && dyn_iter(self)->send(args[0], r))
            return raised() ? Any() : r;
        return raised() ? Any() : (refusal("send() to this generator by dynamic code is not supported yet"), Any());
    }
    if (name == "add_note" && n == 1 && is_exception_value(self))
        return add_note_of(self, args[0]), Any();
    if (name == "with_traceback" && n == 1 && is_exception_value(self))
        return with_traceback_of(self, args[0]);
    if (is_bound(self) && !name.starts_with("__"))
        return no_method_attribute(name), Any();
    if (Any f; is_func(self) && object_getattr(self, name, f))
        return raised() ? Any() : call_spec(f, s, args, held);
    if (!known(self) && !is_tuple(self) && view_kind(self) < 0 && !is_range(self) && !is_iter(self) && !(is_func(self) && !name.starts_with("__")))
        return not_yet(std::string("a method of a '") + type_name(self) + "'"), Any();
    return attribute_error(self, name), Any();
}

// a op b, and a op= b (inplace: only its error's text differs; inplace() has what changes a)
// 0j, once the program has complex numbers
Any& complex_zero()
{
    static Any zero;
    static const bool rooted = (snakehead::add_root_tracer([](Tracer& t, void* data) noexcept { trace(t, *static_cast<Any*>(data)); }, &zero), true);
    (void)rooted;
    return zero;
}

Any arithmetic(Op o, const Any& a, const Any& b, bool in)
{
    Any r;
    if (o == Op::Mod && a.kind() == Kind::Str && held_value(b, "tuple", r))
        return arithmetic(o, a, r, in);
    if (o == Op::Mod && a.kind() == Kind::Str) {   // fmt % args: a tuple's values, or the one value
        const bool tup = is_tuple(b);
        const list<Any> items = tup ? list_of(b) : list<Any>{b};
        const std::function<Any(const str&)> member = [&](const str& k) { return eval(Op::GetItem, "", {b, of_str(k)}); };
        const bool map = is_dict(b) || is_list(b) || is_range(b) || has_method(b, "__getitem__"_site);
        return of_str(percent(str_of(a).view(), static_cast<std::size_t>(items.size().value()),
                              [&](std::size_t i) { return items[Int(static_cast<std::int64_t>(i))]; },
                              [&](const Any& v, bool rp) { return text(v, !rp); }, map ? &member : nullptr));
    }
    if (binary(o, a, b, r, in))
        return r;
    if (o == Op::Pow && complex_power(o, a, b)) {
        if (complex_zero().is_none())
            return no_complex_power(), Any();
        const Any x = arithmetic(Op::Add, complex_zero(), a, false);
        return raised() ? Any() : arithmetic(Op::Pow, x, b, in);
    }
    if ((has_table(a) || has_table(b)) && binary_dunder_call(o, a, b, r))
        return r;
    return arithmetic_declined(o, a, b, in);
}

// ... where no dunder method of the operands' classes takes them
Any arithmetic_declined(Op o, const Any& a, const Any& b, bool in)
{
    if (is_set(a) && is_set(b)) {   // CPython's set_or, set_and, set_sub, set_xor
        SetObj* so = set_read(a);
        switch (o) {
        case Op::Or: {
            SetObj* u = set_union(so, set_read(b));
            return set_like(a, u);
        }
        case Op::And: return set_like(a, set_intersection(so, b));
        case Op::Sub: return set_like(a, set_difference(so, b));
        case Op::Xor: return set_like(a, set_symmetric_difference(so, b));
        default: break;
        }
    }
    if ((set_view(a) || set_view(b)) && (o == Op::Or || o == Op::And || o == Op::Sub || o == Op::Xor))
        return view_binary(o, a, b);
    if (o == Op::Or && is_dict(a) && is_dict(b)) {
        const auto own = own_dict(a);
        const Any d = own ? box_adict(own->copy()) : box_adict(ADict());   // (dict_or: a copy, updated)
        if (!own || meets_successor(a))
            (void)dict_method(d, "update", &a, 1);
        if (!raised())
            (void)dict_method(d, "update", &b, 1);
        return d;
    }
    const bool la = is_list(a), lb = is_list(b), ta = is_tuple(a), tb = is_tuple(b);
    if (o == Op::Add && ((la && lb) || (ta && tb))) {
        if (const Any* one = ta ? tuple_unchanged(a, b) : nullptr; one != nullptr)
            return *one;
        const list<Any> l = list_of(a).joined(list_of(b));
        return la ? list_any(l) : tuple_any(l);
    }
    if (o == Op::Add && (la || ta))
    {
        const std::string kind = la ? "list" : "tuple";
        return type_error("can only concatenate " + kind + " (not \"" + tp_name(b) + "\") to " + kind), Any();
    }
    const bool sa = a.kind() == Kind::Str || is_buffer(a), sb = b.kind() == Kind::Str || is_buffer(b);
    if (o == Op::Add && sa && !is_array(a))
        return concat_error(a, b), Any();
    if (o == Op::Mul && (la || lb || ta || tb || sa || sb)) {
        const bool first = la || ta || sa;
        const Any& l = first ? a : b;
        const Any k = indexed(first ? b : a);
        if (raised())
            return Any();
        if (!is_intlike(k))
            return type_error(std::string("can't multiply sequence by non-int of type '") + tp_name(k) + "'"), Any();
        if (l.kind() == Kind::Str || is_buffer(l))
            return arithmetic(o, l, k, in);
        const list<Any> items = list_of(l).stable();
        const std::int64_t given = index_sized(k, false), times = items.size() == 0 ? 0 : given;
        if (raised())
            return Any();
        if (times > 0 && items.size().value() > INT64_MAX / static_cast<std::int64_t>(sizeof(Any)) / times)
            return raise_kind(FaultKind::MemoryError, ""), Any();
        if (is_plain_tuple(l) && (times == 1 || items.size() == 0))   // (as CPython's: no other tuple of the same items)
            return l;
        // (all of it asked for at once: what memory does not hold is a MemoryError now)
        const list<Any> out = times > 0 ? list<Any>::repeated(items, times, static_cast<std::uint64_t>(items.size().value() * times)) : list<Any>();
        return is_list(l) ? list_any(out) : tuple_any(out);
    }
    if (o == Op::Or)
        if (const Descriptor* const t = type_union(a, b); t != nullptr || raised())
            return raised() ? Any() : Any::of_type(t);
    return binary_error(o, a, b, in), Any();
}

// a op= b: a list, a set or a dict changed in place (another name of it sees the change), an
// object's __iadd__ and the rest, else a op b
Any inplace(Op o, const Any& a, const Any& b)
{
    // (b's __radd__ or __rmul__ first: the number protocol comes before a list's or a bytearray's own += and *=, and before b's __index__)
    if (Any r; (is_list(a) || is_bytearray(a)) && ((o == Op::Add && has_method(b, "__radd__"_site)) || (o == Op::Mul && has_method(b, "__rmul__"_site)))
               && binary_dunder_call(o, a, b, r))
        return r;
    if (is_list(a) && o == Op::Add) {   // any iterable
        (void)list_method(a, "extend", &b, 1);
        return a;
    }
    if (is_field_list(a) && o == Op::Mul)
        return (void)change_typed(a, [&](const Any& l) { return inplace(o, l, b); }), a;
    const Any with = o == Op::Mul && is_bytearray(a) ? indexed(b) : b;
    if (raised() || bytes_inplace(o, a, with))
        return a;
    if (o == Op::Add && is_bytearray(a))   // (its __radd__ was asked)
        return concat_error(a, b), Any();
    if (is_array(a) && (o == Op::Add ? !has_method(b, "__radd__"_site) : o == Op::Mul && !has_method(b, "__rmul__"_site)))
        if (const Any by = o == Op::Mul ? indexed(b) : b; raised() || array_inplace(o, a, by))
            return a;
    if (is_list(a) && o == Op::Mul && (is_intlike(b) || has_method(b, "__index__"_site))) {
        const Any k = indexed(b);
        const std::int64_t times = raised() ? 0 : index_sized(k, false);
        if (!raised())
            own_items(a) *= Int(times);
        return a;
    }
    if (is_set(a) && !is_frozenset(a) && is_set(b) && (o == Op::Or || o == Op::And || o == Op::Sub || o == Op::Xor)) {
        (void)set_method(a, o == Op::Or ? "update" : o == Op::And ? "intersection_update" : o == Op::Sub ? "difference_update"
                                                                                          : "symmetric_difference_update", &b, 1);
        return a;
    }
    if (is_dict(a) && o == Op::Or) {
        (void)dict_method(a, "update", &b, 1);
        return a;
    }
    if (has_table(a)) {
        if (Any r; dunder(a, inplace_sites[static_cast<int>(o)], &b, 1, r))
            return r;
    }
    return arithmetic(o, a, b, true);
}

// a range's item, slice and attributes
Any new_range(std::int64_t start, std::int64_t stop, std::int64_t step)
{
    RangeObj* r = make<RangeObj>();
    r->start = start;
    r->stop = stop;
    r->step = step;
    return Any::of_object(&RangeObj::descriptor, r);
}

Any range_slice(const RangeObj* r, const Bound& lo, const Bound& hi, Int step)
{
    std::int64_t v[3];
    if (!range_slice_of(r->start, r->step, range_len(r), lo, hi, step, v))
        return raise_kind(FaultKind::OverflowError, range_past_64), Any();
    return new_range(v[0], v[1], v[2]);
}

// -- built-ins --

void not_in_names_of_builtins() {}   // (no constant expression calls it)
// A name written here, its number made when the runtime is compiled (one that is not in the table above does not compile)
struct Named {
    int number;
    template <std::size_t N>
    consteval Named(const char (&t)[N]) : number(builtin_number(std::string_view(t, N - 1)))
    {
        if (number == 0)
            not_in_names_of_builtins();
    }
};

bool items_here(const Any& a);
const ListObject<Any>* items_in(const Any& a);
// The least (or the greatest) of a list or a tuple of floats alone, or of strs alone, which a loop by < finds: the first of those that are
// equal; false: it has another value, or none
template <class K, class Get>
bool least_of(const Any& of, bool least, Any& out, Get get)
{
    const auto& items = items_in(of)->items;
    const Any* p = items.begin();
    const Any* const end = p + items.size();
    K best, k;
    if (p == end || !get(*p, best))
        return false;
    const Any* at = p;
    while (++p != end) {
        if (!get(*p, k)) [[unlikely]]
            return false;
        if (least ? k < best : k > best) {
            best = k;
            at = p;
        }
    }
    out = *at;
    return true;
}
// ... or of a set too, of small ints alone
bool least_int(const Any& of, bool least, Any& out)
{
    bool any = false, ints = true;
    std::int64_t best = 0;
#if !defined(SNAKEHEAD_THREADS)
    if (of.type() == &frozenset_desc && static_cast<SetObj*>(of.object_unchecked())->gone_to() == nullptr && few_ints(static_cast<SetObj*>(of.object_unchecked()))) {
        const std::uint64_t which = static_cast<SetObj*>(of.object_unchecked())->which;
        if (which == 0)
            return false;
        out = Any::of_int(Int(static_cast<std::int64_t>(least ? std::countr_zero(which) : 63 - std::countl_zero(which))));
        return true;
    }
#endif
    const auto take = [&](const Any& v) {
        if (!is_index(v))
            return ints = false;
        const std::int64_t i = v.int_value().value();
        if (!any || (least ? i < best : i > best))
            best = i;
        return any = true;
    };
    if (is_set(of)) {
        set_each(set_read(of), [&](const Any& k, std::int64_t) { return take(k); });
    } else if (items_here(of)) {
        for (const Any& v : items_in(of)->items)
            if (!take(v))
                break;
        if (!any)
            return least_of<double>(of, least, out, [](const Any& a, double& k) { return quick_float(a, k); })
                || least_of<std::string_view>(of, least, out, [](const Any& a, std::string_view& k) { return a.type() == &StrObject::descriptor && (k = str_of(a).view(), true); });
    } else {
        return false;
    }
    if (!any || !ints)
        return false;
    out = Any::of_int(Int(best));
    return true;
}

// an int or a bool that a word of 64 bits holds
bool fits_word(const Any& a)
{
    const Int i = int_val(a);
    return i >= Int(INT64_MIN) && i <= Int(INT64_MAX);
}
// The sum of a list or a tuple whose items are small ints alone, or floats alone; false: it has another value, or none, or the sum
// is no small int (nothing was done: the way that asks each value adds them again)
bool sum_plain(const ListObject<Any>* of, const Any& start, Any& out)
{
    const Any* p = of->items.begin();
    const Any* const end = p + of->items.size();
    if (p == end)
        return false;
    if (std::int64_t t; p->type() == &int_type && quick_small(start, t)) {
        for (std::int64_t v; p != end; ++p) {
            if (!quick_small(*p, v)) [[unlikely]]
                return false;
#if SNAKEHEAD_BIGINT
            if (!snakehead::quick_add(t, v, t)) [[unlikely]]
                return false;
#else   // (ints that wrap)
            t = (Int(t) + Int(v)).value();
#endif
        }
        out = Any::of_int(Int(t));
        return true;
    }
    double first;   // (0, sum()'s own start, or a float)
    if (p->type() != &float_type || !quick_real(start, first))
        return false;
    FloatSum floats;
    floats.high = start.type() == &float_type ? first : first + (p++)->float_value();
    for (; p != end; ++p) {
        if (p->type() != &float_type) [[unlikely]]
            return false;
        floats.add(p->float_value());
    }
    out = Any::of_float(floats.value());
    return true;
}

// isinstance(x, T) of a built-in T, by its name (tuple, object, range, set ...; "<sequence>": what a sequence pattern takes)
bool is_builtin_instance(const Any& x, std::string_view t)
{
    if (t == "tuple")
        return is_tuple(x) || instance_of(x, &tuple_type);
    if (t == "dict")
        return is_dict(x) || instance_of(x, &dict_type);
    if (t == "list")
        return is_list(x) || instance_of(x, builtin_type(t));
    if (t == "set" || t == "frozenset")
        return is_set(x) ? is_frozenset(x) == (t == "frozenset") : instance_of(x, builtin_type(t));
    if (t == "int" || t == "float" || t == "str" || (t == "bytes" && !is_bytes(x)))
        return instance_of(x, builtin_type(t));
    return t == "object" || (t == "range" && is_range(x)) || (t == "<sequence>" && is_sequence(x))
           || (t == "bytes" && is_bytes(x)) || (t == "bytearray" && is_bytearray(x))
           || (t == "type" && x.kind() == Kind::Type);
}

// The built-ins that ask for a type, and id() of an object, which loops call: answered before the others are told apart by their names
bool type_question(std::string_view name, int number, const Any* x, std::size_t n, Any& out)
{
    if (n > 2 || (number != 0 && number != Named("type").number && number != Named("id").number && number != Named("typeobj").number
                  && number != Named("isinstance_builtin").number))
        return false;
    if (n == 2 && name == "isinstance_builtin")
        out = Any::of_bool(is_builtin_instance(x[0], str_of(x[1]).view()));
    else if (n == 1 && name == "type")
        out = Any::of_type(type_of_value(x[0]));
    else if (n == 1 && name == "id" && x[0].object() != nullptr)
        out = Any::of_int(id_number(identity(x[0])));
    else if (n == 1 && name == "typeobj")
        out = Any::of_type(builtin_type(str_of(x[0]).view()));
    else
        return false;
    return true;
}

// (reflect::vars_into: a field as dynamic code reads it)
static bool read_field(const Object* o, std::string_view name, Any* out)
{
    for (const Descriptor* d = descriptor_of(o); d != nullptr; d = d->base)
        if (const ClassTable* const t = table_of(d))
            for (std::uint16_t i = 0; i < t->nfields; i++)
                if (t->fields[i].name == name)
                    return *out = field_get(&t->fields[i], const_cast<Object*>(o)), !raised();
    return false;
}

// vars(x): a dict of x's attributes, a copy (CPython's is x's own); names: the classes whose attributes' order is not known
// (Dynamic.unordered), each " " after it
Any vars_dict(const Any& x, std::string_view names)
{
    if (x.kind() == Kind::Type || is_func(x))
        return refusal("vars() of a '" + std::string(type_name(x)) + "' is not supported by Snakehead yet"), Any();
    if (!has_table(x) || x.type() == &PlainObject::descriptor)
        return type_error("vars() argument must have __dict__ attribute"), Any();
    Any out = box_adict(ADict());
    const Any* const extra = extras_of(x);
    const bool more = extra != nullptr && !extra->is_none();
    bool known = !more || (x.type()->flags & DescFlags::complete) != 0;   // (else one set while __init__ ran, before others)
    for (const Descriptor* d = x.type(); d != nullptr; d = d->base)
        if (vars_unordered(names, d->name, more && d != x.type()))
            known = false;
    if (!known && names != "? ")   // ("? ": it does not show)
        return refusal(std::string("vars() of a '") + type_name(x) + "', whose attributes are not all set in one order, is not supported in dynamic code yet"), Any();
    // (a value in its box: reflection's offsets are from the value, not from the box; its fields below, all set by __init__)
    if (x.kind() != Kind::Value) {
        if (reflect::vars_into(x.object(), [](void* to, const str& k, const Any& v) { dict_set(*static_cast<Any*>(to), of_str(k), v); }, &out, read_field) == reflect::Status::ok)
            return out;
        out = box_adict(ADict());   // (it may have given some of them, before one that it can not read)
    }
    std::vector<const ClassTable*> chain;
    for (const Descriptor* d = x.type(); d != nullptr; d = d->base)
        if (const ClassTable* t = table_of(d))
            chain.push_back(t);
    Object* const o = x.object();
    for (auto t = chain.rbegin(); t != chain.rend(); ++t)
        for (std::uint16_t i = 0; i < (*t)->nfields; i++)
            if (const Field& f = (*t)->fields[i]; !std::string_view(f.name).starts_with("_snk_") && (f.has == nullptr || f.has(o)))
                dict_set(out, of_str(str(f.name)), field_get(&f, o));
    if (const Any* extras = extras_of(x); extras != nullptr && !extras->is_none())
        for (const Any& k : dict_list(*extras, 0))
            dict_set(out, k, *dict_find(*extras, k));
    return out;
}

// getattr(o, name) of a field that every object of o's class has
bool field_named(const Any& o, const Any& name, Any& out)
{
    if (name.type() != &StrObject::descriptor || !has_table(o))
        return false;
    const Site* const s = computed_site(str_of(name).view());
    if (s == nullptr)
        return false;
    const Answer* const a = answer_of(*s, o);
    if (a->type != o.type() || (a->what != Answer::Slot && a->what != Answer::ByCall) || a->field->set == &property_set)
        return false;
    out = field_get(a->field, o.object_unchecked());
    return true;
}

Any builtin(const Spec& s, const Any* x, std::size_t n)
{
    const LargeFrame frame(2);
    if (!frame.in())
        return Any();
    const std::string_view name = s.name;
    const int number = s.number >= 0 ? s.number : builtin_number(name);
    const auto is = [&](const Named& x) { return number == x.number; };   // (one integer: a compiler makes a table of jumps of them)
    if (s.number < 0 && name.find('*') != std::string_view::npos)
        return spread_display(name, x, n);
    const std::size_t npos = s.npos;
    auto kw = [&](std::string_view k, const Any& otherwise, bool* given = nullptr) {
        for (std::size_t i = 0; i < s.nkw; i++)
            if (s.kw[i] == k) {
                if (given != nullptr)
                    *given = true;
                return x[npos + i];
            }
        return otherwise;
    };
    // (both false: a TypeError is pending)
    auto only = [&](std::initializer_list<std::string_view> allowed) {
        for (std::size_t i = 0; i < s.nkw; i++)
            if (std::find(allowed.begin(), allowed.end(), s.kw[i]) == allowed.end()) {
                if (s.kw[i] == "key")
                    return not_yet(std::string(name) + "(key=...)"), false;
                return type_error("'" + std::string(s.kw[i]) + "' is an invalid keyword argument for " + std::string(name) + "()"), false;
            }
        return true;
    };
    auto arity = [&](std::size_t lo, std::size_t hi) {
        if (npos < lo || npos > hi)
            return type_error(std::string(name) + "() takes " + (lo == hi ? std::to_string(lo) : "from " + std::to_string(lo) + " to " + std::to_string(hi))
                       + " positional argument" + (hi == 1 ? "" : "s") + " but " + std::to_string(npos) + (npos == 1 ? " was" : " were") + " given"), false;
        return true;
    };
    // The arguments of a built-in whose parameters have names, each by position or by name: into `into`, what is not
    // given left as it is. False: a TypeError is pending.
    auto named = [&](std::initializer_list<std::string_view> names, std::size_t least, Any* into) {
        if (!only(names))
            return false;
        if (npos > names.size())
            return arity(least, names.size());
        std::copy(x, x + npos, into);
        std::uint32_t there = (1u << npos) - 1;
        for (std::size_t i = 0; i < s.nkw; i++) {
            const auto at = static_cast<std::size_t>(std::find(names.begin(), names.end(), s.kw[i]) - names.begin());
            if ((there >> at & 1) != 0)
                return type_error("argument for " + std::string(name) + "() given by name ('" + std::string(s.kw[i]) + "') and position (" + std::to_string(at + 1) + ")"), false;
            there |= 1u << at;
            into[at] = x[npos + i];
        }
        for (std::size_t i = 0; i < least; i++)
            if ((there >> i & 1) == 0)
                return type_error(std::string(name) + "() missing required argument '" + std::string(names.begin()[i]) + "' (pos " + std::to_string(i + 1) + ")"), false;
        return true;
    };
    // strict= of zip() and map()
    bool strict = false;
    auto lengths = [&] {
        if (!only({"strict"}))
            return false;
        strict = s.nkw != 0 && truth_value(x[npos]);
        return !raised();
    };
    if (is("give_back")) {   // (a list, the typed one made of it by reference): the end of the call it was made for
        give_back(x[0], x[1]);
        return Any();
    }
    if (is("omitted"))
        return Any::of_type(&omitted);
    if (is("complex_zero"))
        return complex_zero() = x[0], Any();
    if (is("notimplemented"))
        return Any::of_type(&not_implemented);
    if (is("declined")) {   // `return NotImplemented` of a method whose result is a bool
        declined = true;
        return Any::of_bool(false);
    }
    if (is("to_raise") || is("to_cause")) {   // raise x, and from x: an exception (of a class, one made of it), or None for a cause
        if (is("to_cause") && x[0].is_none())
            return x[0];
        const Any e = x[0].kind() == Kind::Type ? call_spec(x[0], parse_spec("", 0), nullptr) : x[0];
        if (raised())
            return Any();
        if (!is_exception_value(e))
            return type_error(is("to_cause") ? "exception causes must derive from BaseException" : "exceptions must derive from BaseException"), Any();
        return e;
    }
    if (is("digits_of")) {   // int(x, base)'s x: its text
        if (x[0].kind() == Kind::Str)
            return x[0];
        if (!is_bytes_like(x[0]))
            return type_error("int() can't convert non-string with explicit base"), Any();
        return of_str(str(byte_view(x[0])));
    }
    if (is("float_result")) {   // what a __float__ returns: (self, the value)
        if (x[1].kind() != Kind::Float)
            return type_error(std::string(tp_name(x[0])) + ".__float__ returned non-float (type " + tp_name(x[1]) + ")"), Any();
        return x[1];
    }
    if (is("unbound"))   // a local before its first assignment: a value no script makes
        return Any::of_object(&unbound_desc, nullptr);
    if (is("bound")) {   // a read that may come before the assignment
        if (x[0].type() == &unbound_desc) {
            const std::string message = "cannot access local variable '" + std::string(str_of(x[1]).view()) + "' where it is not associated with a value";
            return raise_text<UnboundLocalError>(message.data(), message.size()), Any();
        }
        return x[0];
    }
    if (is("free")) {   // the same read in a closure
        if (x[0].type() == &unbound_desc) {
            free_var_unbound(std::string(str_of(x[1]).view()).c_str(), false);
            return Any();
        }
        return x[0];
    }
    if (is("getattr") || is("hasattr")) {   // an object's attribute by name
        if (!only({}))
            return Any();
        if (!arity(2, is("getattr") ? 3 : 2))
            return Any();
        if (x[1].kind() != Kind::Str)
            return type_error(std::string("attribute name must be string, not '") + tp_name(x[1]) + "'"), Any();
        Any out;
        if (field_named(x[0], x[1], out))
            return is("hasattr") ? Any::of_bool(true) : out;
        const std::string_view attr = str_of(x[1]).view();
        if (x[0].kind() == Kind::Type)   // (a NamedTuple class has a property there)
            if (const ClassTable* t = namedtuple_of(x[0].type_value()))
                for (std::uint16_t i = 0; i < t->nfields; i++)
                    if (attr == t->fields[i].name)
                        return is("hasattr") ? Any::of_bool(true) : (not_yet("reading '" + std::string(attr) + "' of the class '" + type_attr_name(t->type).text() + "'"), Any());
        if (object_getattr(x[0], attr, out)) {
            if (raised()) {   // a property's getter raised: an AttributeError is "not there"
                if (is("getattr") && npos == 2)
                    return Any();
                if (!raised_is<AttributeError>())
                    return Any();
                take_raised();
                return is("hasattr") ? Any::of_bool(false) : x[2];
            }
            return is("hasattr") ? Any::of_bool(true) : out;
        }
        if (!has_table(x[0]) && builtin_attribute(x[0], attr)) {
            if (is("hasattr"))
                return Any::of_bool(true);
            return attribute_error(x[0], attr), Any();
        }
        const bool type_object = x[0].kind() == Kind::Type;   // object_getattr knows a class's attributes
        if (is("hasattr")) {
            const ClassTable* const of = type_object || x[0].object() == nullptr ? nullptr : table_of(x[0].type());
            const Whose whose{type_name(x[0]), type_object ? type_attr_name(x[0].type_value()).view() : std::string_view(), of != nullptr,
                                   of != nullptr && (of->generated & no_dict) == 0,
                                   x[0].object() != nullptr && !known(x[0]) && is_instance(x[0].object(), &BaseException::descriptor)};
            if (special_attribute(whose, attr))
                return Any::of_bool(true);
            if (attr.starts_with("__") && whose.known()) {
                note_absent(x[0], attr);
                return Any::of_bool(false);
            }
        }
        if (attr.starts_with("__") && !has_table(x[0]) && !lacks_attribute(x[0], attr) && !listed_whole(x[0], attr) && !type_object && !known(x[0]) && !is_seq(x[0]) && !is_dict(x[0]) && !is_set(x[0]) && !is_range(x[0]))
            return not_yet(std::string(name) + "() of a '" + type_name(x[0]) + "'"), Any();
        note_absent(x[0], attr);
        if (is("hasattr"))
            return Any::of_bool(false);
        if (npos == 3)
            return x[2];
        if (type_object)
            return raise_built(FaultKind::AttributeError, [&] {
                return "type object '" + std::string(type_attr_name(x[0].type_value()).view()) + "' has no attribute '" + std::string(attr) + "'";
            }), Any();
        return attribute_error(x[0], attr), Any();
    }
    if (is("method")) {   // types.MethodType(f, o)
        if (!only({}) || npos != 2)
            return type_error("method expected 2 arguments, got " + std::to_string(npos)), Any();
        if (x[1].kind() == Kind::None)
            return type_error("instance must not be None"), Any();
        if (!binds(x[0]))
            return not_yet(std::string("a method made of a '") + type_name(x[0]) + "'"), Any();
        return of_class(x[1], x[0]);
    }
    if (name == "wrong_arguments")   // (text, args...): a call whose arguments are not those of the function (Check.wrong_arguments)
        return type_error(str_of(x[0]).view()), Any();
    if (is("setattr") || is("__put__")) {
        if (!only({}) || !arity(3, is("__put__") ? 4 : 3))
            return Any();
        if (x[1].kind() != Kind::Str)
            return type_error(std::string("attribute name must be string, not '") + tp_name(x[1]) + "'"), Any();
        if (npos == 4)   // (__put__(y, name, x, True): x, and what is in it, is to be y's alone: pickle)
            hand_list(nullptr, -100, ctx().level);
        const bool there = object_setattr(x[0], str_of(x[1]).view(), x[2], name == "__put__");
        if (npos == 4)
            snakehead::handed_now = 0;
        if (there)
            return Any();
        if (!has_table(x[0]))   // (as the statement, which says what is wrong)
            return eval(Op::SetAttr, str_of(x[1]).view(), {x[0], x[2]});
        note_fixed(x[0], str_of(x[1]).view());
        return attribute_store_error(x[0], str_of(x[1]).view()), Any();
    }
    if (is("delattr")) {
        if (!only({}) || !arity(2, 2))
            return Any();
        if (x[1].kind() != Kind::Str)
            return type_error(std::string("attribute name must be string, not '") + tp_name(x[1]) + "'"), Any();
        return delete_attribute(x[0], std::string(str_of(x[1]).view())), Any();
    }
    if (is("callable"))
        return Any::of_bool(callable(x[0]));
    if (is("typename"))   // type(x).__name__
        return of_str(str(std::string_view(is_func(x[0]) || is_native_bound(x[0]) ? type_short_name(type_of_value(x[0])) : type_name(x[0]))));
    if (is("dataclass_fields")) {   // the fields of a dataclass or of an object of one: each its name and its options (DataField); None of another
        const Descriptor* d = x[0].kind() == Kind::Type ? x[0].type_value() : x[0].object() != nullptr && !known(x[0]) ? x[0].type() : nullptr;
        for (; d != nullptr; d = d->base)
            if (const ClassTable* t = table_of(d); t != nullptr && (t->generated & data_class) != 0) {
                list<Any> out;
                for (std::uint16_t i = 0; i < t->ndata; i++) {
                    out.append(of_str(str(t->data[i].name)));
                    out.append(Any::of_int(t->data[i].in));
                }
                return list_any(out);
            }
        return Any();
    }
    if (is("fspath"))
        return fspath(x[0]);
    if (is("exact")) {   // x, whose type is the int or the str that the second names, and no Enum's member
        if (x[0].type() == (str_of(x[1]).view() == "int" ? &int_type : &StrObject::descriptor))
            return x[0];
        return type_error("expected " + std::string(str_of(x[1]).view()) + ", got " + type_name(x[0])), Any();
    }
    if (is("typeis"))   // type(x) is T: by the type's name
        return Any::of_bool(std::string_view(type_name(x[0])) == str_of(x[1]).view());
    if (is("isinstance_builtin"))
        return Any::of_bool(is_builtin_instance(x[0], str_of(x[1]).view()));
    if (is("dict_of")) {   // {k: v, ...}: the keys and values in turn
        ADict d;
        d.display(static_cast<std::int64_t>(n / 2), [&](std::int64_t i) { return AnyKey{x[2 * i]}; }, [&](std::int64_t i) { return x[2 * i + 1]; });
        return box_adict(d);
    }
    if (is("dict")) {   // dict(), dict(mapping or pairs), dict(k=v, ...)
        if (npos > 1)
            return type_error("dict expected at most 1 argument, got " + std::to_string(npos)), Any();
        const Any d = box_adict(ADict());
        if (npos == 1)
            (void)dict_method(d, "update", x, 1);
        for (std::size_t i = 0; i < s.nkw && !raised(); i++)
            dict_set(d, of_str(str(s.kw[i])), x[npos + i]);
        return d;
    }
    if (is("set_of") || is("set_ofc")) {   // {a, b, ...}: each added in turn
        SetObj* so = new_set();
        for (std::size_t i = 0; i < n && !raised(); i++)
            set_add(so, x[i]);
        if (is("set_of"))
            return set_any(so);
        // of constants only: CPython makes them a frozenset constant and merges it into set()
        SetObj* r = new_set();
        set_merge(r, so);
        return set_any(r);
    }
    if (is("set")) {   // set(), set(iterable)
        if (s.nkw != 0)
            return type_error("set() takes no keyword arguments"), Any();
        if (n > 1)
            return type_error("set expected at most 1 argument, got " + std::to_string(n)), Any();
        return set_any(n == 0 ? new_set() : set_of(x[0]));
    }
    if (is("frozenset")) {   // frozenset(), frozenset(iterable): a frozenset is itself
        if (!only({}))
            return Any();
        if (n > 1)
            return type_error("frozenset expected at most 1 argument, got " + std::to_string(n)), Any();
        if (n == 1 && is_frozenset(x[0]))
            return x[0];
        return Any::of_object(&frozenset_desc, n == 0 ? new_set() : set_of(x[0]));
    }
    if (is("enum_twin")) {   // (module, Enum, its members here by position): a typed module's (enum_member)
        enum_members_given(enum_twin((str_of(x[0]).text() + "." + str_of(x[1]).text()).c_str()), x[2].object());
        return Any();
    }
    if (is("module_attribute"))   // (m, name): a name that module m does not have
        return raise_built(FaultKind::AttributeError, [&] {
            return "module '" + std::string(str_of(x[0]).view()) + "' has no attribute '" + std::string(str_of(x[1]).view()) + "'";
        }), Any();
    if (is("bytes_like")) {   // a standard module's parameter `data`: the bytes of what holds bytes, as they are now
        const bytes taken = to_bytes_taken(x[0]);
        return raised() ? Any() : box(taken);
    }
    if (is("__clone__")) {
        if (is_bytearray(x[0]))
            return box(bytearray(byte_view(x[0])));
        if (is_array(x[0]))
            return array_slice(x[0], Bound(nullptr), Bound(nullptr), 1);
        if (x[0].type() == &PlainObject::descriptor)
            return Any::of_object(&PlainObject::descriptor, make<PlainObject>());
        if (is_iter(x[0]))
            return type_error(std::string("cannot pickle '") + tp_name(x[0]) + "' object"), Any();
        if (!has_table(x[0]))   // a value, a type, a function
            return x[0];
        const ClassTable* t = table_of(x[0].type());
        const Any made = t == nullptr || t->clone == nullptr ? Any() : t->clone(x[0].object());
        if (made.is_none())
            return not_yet(std::string("a copy of a '") + type_name(x[0]) + "'"), Any();
        if (Any* extras = extras_of(made); extras != nullptr && !extras->is_none())
            *extras = dict_method(*extras, "copy", nullptr, 0);
        return made;
    }
    if (is("__alias__")) {   // (y, name, y1, name1): y's typed list field made y1's list
        const Field* to = find_field(x[0], str_of(x[1]).view());
        const Field* from = find_field(x[2], str_of(x[3]).view());
        return Any::of_bool(to != nullptr && from != nullptr && to->list_held != nullptr && from->list_held != nullptr
                            && to->list_held(x[0].object(), from->list_held(x[2].object(), nullptr, false), false) != nullptr);
    }
    if (is("__fill__")) {   // (y, name, items): the typed list y's field holds given the items
        const Field* f = find_field(x[0], str_of(x[1]).view());
        Object* const o = x[0].object();
        Object* const held = f->list_held(o, nullptr, false);
        f->set(o, x[2]);
        if (raised())
            return Any();   // (each converted)
        Object* const items = f->list_held(o, nullptr, false);
        (void)f->list_held(o, held, false);
        (void)f->list_held(o, items, true);
        return Any();
    }
    if (is("__fields__")) {
        list<Any> names;
        std::vector<const ClassTable*> chain;
        for (const Descriptor* d = x[0].type(); d != nullptr; d = d->base)
            if (const ClassTable* t = table_of(d))
                chain.push_back(t);
        for (auto t = chain.rbegin(); t != chain.rend(); ++t)
            for (std::uint16_t i = 0; i < (*t)->nfields; i++)
                if (!(*t)->fields[i].immutable)
                    names.append(of_str(str((*t)->fields[i].name)));
        if (const Any* extras = extras_of(x[0]); extras != nullptr && !extras->is_none())
            for (const Any& k : dict_list(*extras, 0))
                names.append(k);
        return list_any(names);
    }
    if (is("vars"))   // (a loop's)
        return vars_dict(x[0], npos == 2 ? str_of(x[1]).view() : std::string_view());
    if (is("id")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        if (x[0].object() != nullptr)
            return Any::of_int(id_number(identity(x[0])));
        // a value that is no object: a number of its own, by its hash and its type
        std::int64_t h = 0;
        const char* bad = nullptr;
        (void)hash_of(x[0], &h, &bad);
        if (raised())
            return Any();
        constexpr int top = detail::word_bits == 32 ? 30 : 60;
        return Any::of_int((std::int64_t{1} << top) + (h & ((std::int64_t{1} << (top - 4)) - 1)) * 8 + static_cast<int>(x[0].kind()) % 8);
    }
    if (is("hash")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        std::int64_t h;
        const char* bad = nullptr;
        if (!hash_of(x[0], &h, &bad))
            return type_error(std::string("unhashable type: '") + bad + "'"), Any();
        if (raised())
            return Any();
        return Any::of_int(h);
    }
    if (is("method_held"))   // (dynamic.hpp's, where the place has no Site)
        return has_table(x[0]) || x[0].kind() == Kind::Type ? run(Op::GetAttr, str_of(x[1]).view(), {x[0]})
               : (there(x[0], str_of(x[1]).view()), raised()) ? Any() : native_bound_to(x[0], x[1]);
    if (is("method_there"))
        return there(x[0], str_of(x[1]).view());
    if (is("tuple_of"))   // a list that nothing else has, made a tuple
        return is_list(x[0]) ? tuple_any(list_of(x[0])) : tuple_any(values_of(x[0]));
    if (is("list") || is("tuple")) {
        if (s.nkw != 0)
            return type_error(std::string(name) + "() takes no keyword arguments"), Any();
        if (npos > 1)
            return type_error(std::string(name) + " expected at most 1 argument, got " + std::to_string(npos)), Any();
        if (is("tuple") && npos == 1 && is_plain_tuple(x[0]))
            return x[0];
        const list<Any> items = npos == 0 ? list<Any>() : values_of(x[0]);
        return is("tuple") ? tuple_any(items) : list_any(items);
    }
    if (is("sorted")) {
        if (!only({"reverse", "key"}))
            return Any();
        if (npos != 1)
            return type_error("sorted expected 1 argument, got " + std::to_string(npos)), Any();
        const list<Any> l = values_of(x[0]);
        if (raised())
            return Any();
        const bool down = truth_value(kw("reverse", Any::of_bool(false)));
        if (const Any key = kw("key", Any()); !raised() && !(key.is_none() && sorted_short(l, down)))
            sort_list(l, down, key);
        return list_any(l);
    }
    if (is("sum")) {
        if (!only({"start"}) || !arity(1, 2))
            return Any();
        Any acc = npos == 2 ? x[1] : kw("start", Any::of_int(0));
        if (acc.kind() == Kind::Str)
            return type_error("sum() can't sum strings [use ''.join(seq) instead]"), Any();
        if (is_bytes_like(acc))
            return type_error(std::string("sum() can't sum ") + tp_name(acc) + " [use b''.join(seq) instead]"), Any();
        SumStage stage = acc.type() == &int_type && fits_word(acc) ? SumStage::Ints : acc.type() == &float_type ? SumStage::Floats : SumStage::Others;
        FloatSum floats;   // at Floats: the sum
        if (stage == SumStage::Floats)
            floats.high = acc.float_value();
        if (Any r; items_here(x[0]) && sum_plain(items_in(x[0]), acc, r))
            return r;
        const bool polls = std::exchange(above_rooted, false);
        // (a list that another thread may change, as it is at one moment: T7)
        const Any it = is_own_list(x[0]) ? make_iter(list_any(list_of(x[0]).stable())) : make_iter(x[0]);
        if (raised())
            return Any();
        for (Any v; !raised() && next_of(it, v);) {
            if (polls)
                shadow::safe_point_with(acc, v, it);   // (it: walked()'s list keeps it alive, not in its place)
            if (stage == SumStage::Floats) {
                if (v.type() == &float_type) {
                    floats.add(v.float_value());
                    continue;
                }
                Any whole = v;
                if (!is_intlike(v) && !enum_prim(v, false, whole))
                    whole = v;
                if (is_intlike(whole)) {
                    floats.add(float_of(whole));   // (of an int no float holds: OverflowError)
                    continue;
                }
                acc = Any::of_float(floats.value());
            }
            {
                const Unrooted unrooted;   // (an __add__ may collect: the iterator and what it gave are in no root)
                acc = add(acc, v);
            }
            if (raised())
                return acc;
            if (stage == SumStage::Ints && is_intlike(v) && fits_word(v) && fits_word(acc))
                continue;
            stage = stage == SumStage::Ints && acc.type() == &float_type ? SumStage::Floats : SumStage::Others;
            if (stage == SumStage::Floats)
                floats = {acc.float_value(), 0};
        }
        if (raised())
            return Any();
        return stage == SumStage::Floats ? Any::of_float(floats.value()) : acc;
    }
    if (is("min") || is("max")) {
        if (!only({"default", "key"}))
            return Any();
        if (npos == 0)
            return type_error(std::string(name) + " expected at least 1 argument, got 0"), Any();
        bool has_default = false;
        const Any dflt = kw("default", Any(), &has_default);
        if (npos > 1 && has_default)
            return type_error("Cannot specify a default for " + std::string(name) + "() with multiple positional arguments"), Any();
        list<Any> given;
        for (std::size_t i = 0; npos > 1 && i < npos; i++)
            given.append(x[i]);
        const Any key = kw("key", Any());
        if (Any r; npos == 1 && key.is_none() && least_int(x[0], is("min"), r))
            return r;
        const Any it = npos == 1 ? make_iter(x[0]) : new_iter(given);
        if (raised())
            return Any();
        Any best, best_key;
        bool any = false;
        const bool polls = std::exchange(above_rooted, false) && npos == 1;   // (of several arguments `it` is new, and in no root)
        for (Any v; !raised() && next_of(it, v);) {   // (a step at a time: key may change what is walked)
            if (polls)
                shadow::safe_point_with(best, best_key, v, it, key);
            const Any k = key_of(key, v);
            if (!raised() && (!any || order(is("min") ? Op::Lt : Op::Gt, k, best_key)) && !raised()) {
                best = v;
                best_key = k;
            }
            any = true;
        }
        if (raised())
            return Any();
        if (!any && !has_default)
            return raise_built(FaultKind::ValueError, [&] { return std::string(name) + "() iterable argument is empty"; }), Any();
        return any ? best : dflt;
    }
    if (is("any") || is("all")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        const bool want = is("any");
        if (items_here(x[0])) {   // (a list as it is at each step, which a __bool__ may change)
            for (std::size_t i = 0; items_here(x[0]) && i < items_in(x[0])->items.size(); i++) {
                const Any v = items_in(x[0])->items[i];
                const bool t = truth_value(v);
                if (raised())
                    return Any();
                if (t == want)
                    return Any::of_bool(want);
            }
            if (items_here(x[0]))
                return Any::of_bool(!want);
        }
        const Any it = make_iter(x[0]);
        if (raised())
            return Any();
        for (Any v; !raised() && next_of(it, v);) {   // (a step at a time: it stops at the first)
            const bool t = truth_value(v);
            if (raised())
                break;
            if (t == want)
                return Any::of_bool(want);
        }
        return raised() ? Any() : Any::of_bool(!want);
    }
    if (is("range")) {
        if (!only({}))
            return Any();
        if (npos == 0)
            return type_error("range expected at least 1 argument, got 0"), Any();
        if (npos > 3)
            return type_error("range expected at most 3 arguments, got " + std::to_string(npos)), Any();
        std::int64_t v[3] = {0, 0, 1};
        for (std::size_t i = 0; i < npos; i++) {
            const Any given = need_intlike(x[i]);
            if (raised())
                return Any();
            const Int n = int_val(given);
            if (n != Int(n.clamped()))
                return raise_kind(FaultKind::OverflowError, range_past_64), Any();
            v[npos == 1 ? 1 : i] = n.value();
        }
        if (v[2] == 0)
            return raise_kind(FaultKind::ValueError, "range() arg 3 must not be zero"), Any();
        return new_range(v[0], v[1], v[2]);
    }
    if (is("iter")) {
        if (!only({}))
            return Any();
        if (npos == 0 || npos > 2)
            return type_error("iter expected at " + std::string(npos == 0 ? "least 1 argument, got 0" : "most 2 arguments, got " + std::to_string(npos))), Any();
        if (npos == 2) {
            if (known(x[0]) || !callable(x[0]))
                return type_error("iter(v, w): v must be callable"), Any();
            CallIter* it = make<CallIter>();
            it->f = stored_new(it, x[0]);
            it->sentinel = stored_new(it, x[1]);
            return iter_any(it);
        }
        return make_iter(x[0], false);
    }
    if (is("enumerate")) {
        if (npos + s.nkw > 2)
            return type_error("enumerate() takes at most 2 arguments (" + std::to_string(npos + s.nkw) + " given)"), Any();
        Any given[2] = {Any(), Any::of_int(0)};
        if (!named({"iterable", "start"}, 1, given))
            return Any();
        const Any start = need_intlike(given[1]);
        if (raised())
            return Any();
        const Any src = make_iter(given[0]);
        if (raised())
            return Any();
        EnumIter* e = make<EnumIter>();
        e->it = stored_new(e, src);
        e->n = stored_new(e, Any::of_int(int_val(start)));
        return Any::of_object(&EnumIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(e)));
    }
    if (is("zip")) {
        if (!lengths())
            return Any();
        list<Any> its;
        for (std::size_t i = 0; i < npos; i++) {
            its.append(make_iter(x[i]));
            if (raised())
                return Any();
        }
        ZipIter* z = make<ZipIter>();
        z->its = stored_new(z, list_any(its));
        z->strict = strict;
        return Any::of_object(&ZipIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(z)));
    }
    if (is("map") || is("filter")) {
        if (is("map") ? !lengths() : !only({}))
            return Any();
        if (is("filter") && !arity(2, 2))
            return Any();
        if (npos < 2)
            return type_error("map() must have at least two arguments."), Any();
        if (is("filter")) {
            FilterIter* it = make<FilterIter>();
            it->f = stored_new(it, x[0]);
            it->it = stored_new(it, make_iter(x[1]));
            return iter_any(it);
        }
        list<Any> its;
        for (std::size_t i = 1; i < npos; i++) {
            its.append(make_iter(x[i]));
            if (raised())
                return Any();
        }
        MapIter* it = make<MapIter>();
        it->f = stored_new(it, x[0]);
        it->its = stored_new(it, list_any(its));
        it->strict = strict;
        return iter_any(it);
    }
    if (is("object")) {
        if (!only({}) || !arity(0, 0))
            return Any();
        return Any::of_object(&PlainObject::descriptor, make<PlainObject>());
    }
    if (is("array")) {   // array.array(typecode, items)
        if (s.nkw != 0)
            return type_error("array.array() takes no keyword arguments"), Any();
        if (npos == 0 || npos > 2)
            return type_error(npos == 0 ? "array() takes at least 1 argument (0 given)" : "array() takes at most 2 arguments (" + std::to_string(npos) + " given)"), Any();
        return array_new(x[0], npos == 2 ? &x[1] : nullptr, array_host);
    }
    if (is("bytes") || is("bytearray"))
        return bytes_new(is("bytearray"), x, npos, s.kw.data(), s.nkw, bytes_host);
    if (is("str") && n > 1)
        return str_decoded(x, npos, s.kw.data(), s.nkw);
    if (is("int") && npos == 1 && s.nkw == 1 && s.kw[0] == "base")
        return int_of_base(x[0], x[1]);
    if (is("int") && npos == 2 && s.nkw == 0)
        return int_of_base(x[0], x[1]);
    if (is("int") || is("float") || is("str") || is("bool")) {   // the type called as a value
        if (!only({}) || !arity(0, 1))
            return Any();
        if (npos == 0)
            return is("int") ? Any::of_int(0) : is("float") ? Any::of_float(0.0) : is("str") ? of_str(str("")) : Any::of_bool(false);
        return eval(is("int") ? Op::Int : is("float") ? Op::Float : is("str") ? Op::Str : Op::Truth, "", {x[0]});
    }
    if (is("wraps")) {   // functools.wraps(x[1])(x[0])
        if (is_func(x[0]))
            store(func_obj(x[0])->wrapped, stored<Any>(func_obj(x[0]), x[1]));
        if (const Any theirs = function_dict(x[1], false); !theirs.is_none())   // (its __dict__ too)
            (void)eval(Op::CallMethod, "update", {function_dict(x[0], true), theirs});
        return x[0];
    }
    if (is("typeobj"))   // a built-in type by its name
        return Any::of_type(builtin_type(str_of(x[0]).view()));
    if (is("type")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        return Any::of_type(type_of_value(x[0]));
    }
    if (is("union")) {   // x where a union is expected: its text, and its members' types
        for (std::size_t i = 2; i < n; i++)
            if (instance_of(x[0], x[i].type_value()) || (x[i].type_value() == &float_type && is_intlike(x[0])))
                return x[0];
        return expected(x[0], std::string(str_of(x[1]).view()).c_str()), Any();
    }
    if (is("isinstance")) {
        if (is_tuple(x[1])) {
            for (const Any& t : list_of(x[1])) {
                const Any both[2] = {x[0], t};
                const Any is = builtin(s, both, 2);
                if (raised())
                    return Any();
                if (is.bool_value())
                    return Any::of_bool(true);
            }
            return Any::of_bool(false);
        }
        if (x[1].kind() != Kind::Type)
            return type_error("isinstance() arg 2 must be a type, a tuple of types, or a union"), Any();
        return Any::of_bool(instance_of(x[0], x[1].type_value()));
    }
    if (is("abstract"))   // (a class, the text of the TypeError)
        return note_abstract(x[0].type_value(), str_of(x[1]).view()), Any();
    if (is("copied"))   // (a class, a copy of it)
        return note_copy(x[0].type_value(), x[1].type_value()), Any();
    if (is("protocol"))   // (P, its methods, its other members, whether it is @runtime_checkable)
        return note_protocol(x[0].type_value(), str_of(x[1]).view(), str_of(x[2]).view(), x[3].bool_value(), [](const Any& a, std::string_view name) {
            if (!has_table(a) && has_builtin_method(type_name(a), name))
                return 1;
            if (a.kind() != Kind::Type && !has_table(a) && (name.starts_with("__") || is_func(a) || is_native_bound(a)))
                return 0;
            const Any with[3] = {a, of_str(str(name)), unbound()};
            Spec get;
            get.name = "getattr";
            get.npos = 3;
            const Any v = builtin(get, with, 3);
            return raised() || v.type() == &unbound_desc ? 0 : v.is_none() ? 2 : 1;
        }), Any();
    if (is("issubclass")) {
        if (x[0].kind() != Kind::Type)
            return type_error("issubclass() arg 1 must be a class"), Any();
        if (is_tuple(x[1])) {
            for (const Any& t : list_of(x[1])) {
                const Any both[2] = {x[0], t};
                const Any is = builtin(s, both, 2);
                if (raised())
                    return Any();
                if (is.bool_value())
                    return Any::of_bool(true);
            }
            return Any::of_bool(false);
        }
        if (x[1].kind() != Kind::Type)
            return type_error("issubclass() arg 2 must be a class, a tuple of classes, or a union"), Any();
        const Descriptor* const d = x[0].type_value();
        if (const auto stands = stands_for.load(std::memory_order_relaxed); stands != nullptr && stands(d, x[1].type_value())) [[unlikely]]
            return Any::of_bool(true);
        if (is_protocol(x[1].type_value()) && !subclass_of(d, x[1].type_value()))
            return refusal("issubclass() with a Protocol is not supported in dynamic code yet"), Any();
        return Any::of_bool(subclass_of(d, x[1].type_value()) || (x[1].type_value() == &tuple_type && namedtuple_of(d) != nullptr));
    }
    if (is("reversed")) {
        if (s.nkw != 0)
            return type_error("reversed() takes no keyword arguments"), Any();
        if (npos != 1)
            return type_error("reversed expected 1 argument, got " + std::to_string(npos)), Any();
        if (Any members; enum_members(x[0], members))
            return eval(Op::Builtin, "reversed", {list_any(enum_list(members))});
        if (Any r; dunder(x[0], "__reversed__"_site, nullptr, 0, r))
            return r;
        if (is_range(x[0])) {
            const RangeObj* const r = range_obj(x[0]);
            RangeIter* it = make<RangeIter>();
            it->left = range_len(r);
            it->cur = range_at(r->start, r->step, it->left - 1);
            it->step = static_cast<std::int64_t>(0 - static_cast<std::uint64_t>(r->step));
            return Any::of_object(&RangeIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(it)));
        }
        if (has_method(x[0], "__getitem__"_site) && has_method(x[0], "__len__"_site)) {
            const std::int64_t m = length(x[0]);
            if (raised())
                return Any();
            GetItemIter* it = make<GetItemIter>();
            it->seq = stored_new(it, x[0]);
            it->index = m - 1;
            it->back = true;
            return iter_any(it);
        }
        if (is_seq(x[0]) || is_buffer(x[0])) {
            SeqIter* it = make<SeqIter>();
            it->items = stored_new(it, is_seq(x[0]) && !is_list(x[0]) ? Any::of_object(list_desc(), list_of(x[0]).object()) : x[0]);
            it->index = length(x[0]) - 1;
            it->back = true;
            return iter_any(it);
        }
        if (is_dict(x[0]) || view_kind(x[0]) >= 0) {
            const Any it = make_iter(x[0]);
            if (raised())
                return Any();
            auto* t = static_cast<TableIter*>(dyn_iter(it));
            t->index = dict_places(t->over) - 1;
            t->typed = typed_of(t->over) != nullptr;
            t->back = true;
            return it;
        }
        if (x[0].kind() != Kind::Str && !is_range(x[0]))
            return type_error(quoted(x[0]) + " object is not reversible"), Any();
        const list<Any> l = values_of(x[0]);
        if (raised())
            return Any();
        list<Any> r;
        for (std::int64_t i = l.size().value() - 1; i >= 0; i--)
            r.append(l[Int(i)]);
        return new_iter(r);
    }
    if (is("pow")) {   // pow(b, e) is b ** e; pow(b, e, m) of ints, as CPython's
        Any r, given[3];
        if (!named({"base", "exp", "mod"}, 2, given))
            return Any();
        if (given[2].is_none())
            return arithmetic(Op::Pow, given[0], given[1], false);
        if (dunder(given[0], "__pow__"_site, given + 1, 2, r))
            return r;
        return pow_mod_any(given[0], given[1], given[2]);
    }
    if (is("divmod")) {
        if (!only({}) || !arity(2, 2))
            return Any();
        if (Any r; either_dunder("__divmod__"_site, "__rdivmod__"_site, x[0], x[1], r))
            return r;
        if (!divmod_takes(x[0], x[1]))
            return Any();
        const Any whole = eval(Op::FloorDiv, "", {x[0], x[1]});
        return raised() ? Any() : tuple_any(list<Any>{whole, eval(Op::Mod, "", {x[0], x[1]})});
    }
    if (is("round")) {
        Any both[2];
        if (!named({"number", "ndigits"}, 1, both))
            return Any();
        const bool given = npos + s.nkw == 2;
        const Any &number = both[0], &nd = both[1];
        const Any digits = given ? indexed(nd) : Any();
        if (raised())
            return Any();
        if (Any r; round_any(number, digits, r))
            return r;
        if (Any r; dunder(number, "__round__"_site, &nd, given ? 1 : 0, r))
            return r;
        return type_error(std::string("type ") + tp_name(number) + " doesn't define __round__ method"), Any();
    }
    if (is("format")) {
        if (!only({}) || !arity(1, 2))
            return Any();
        if (npos == 2 && x[1].kind() != Kind::Str)
            return type_error(std::string("format() argument 2 must be str, not ") + tp_name(x[1])), Any();
        return eval(Op::Format, npos == 2 ? std::string(str_of(x[1]).view()) : std::string(), {x[0]});
    }
    if (is("floor") || is("ceil") || is("trunc")) {   // math's
        Any r;
        if (number_whole(x[0], name, r)
            || dunder(x[0], name == "floor" ? "__floor__"_site : name == "ceil" ? "__ceil__"_site : "__trunc__"_site, nullptr, 0, r))
            return r;
        if (is("trunc"))
            return type_error(std::string("type ") + tp_name(x[0]) + " doesn't define __trunc__ method"), Any();
        // (float() reads a str too)
        if (!has_table(x[0]) || (find_member(x[0], "__float__").method == nullptr && find_member(x[0], "__index__").method == nullptr))
            return type_error(std::string("must be real number, not ") + tp_name(x[0])), Any();
        const Any f = eval(Op::Float, "", {x[0]});
        return raised() ? Any() : builtin(s, &f, 1);
    }
    if (is("ord")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        if (Any text; enum_prim(x[0], true, text))
            return builtin(s, &text, 1);
        if (is_bytes_like(x[0])) {
            const std::string_view b = byte_view(x[0]);
            if (b.size() != 1)
                return type_error("ord() expected a character, but string of length " + std::to_string(b.size()) + " found"), Any();
            return Any::of_int(static_cast<std::int64_t>(static_cast<unsigned char>(b[0])));
        }
        if (x[0].kind() != Kind::Str)
            return type_error(std::string("ord() expected string of length 1, but ") + tp_name(x[0]) + " found"), Any();
        return Any::of_int(ord(str_of(x[0])).value());
    }
    if (is("chr")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        const Any code = indexed(x[0]);
        return raised() ? Any() : chr_any(code);
    }
    if (is("getslice") || is("setslice") || is("delslice")) {   // x[0][x[1]:x[2]:x[3]] (= x[4]), where a class of the program takes a slice, which the last one makes
        const Site& name = is("getslice") ? "__getitem__"_site : is("setslice") ? "__setitem__"_site : "__delitem__"_site;
        if (!has_table(x[0]) || !has_method(x[0], name))
            return eval(is("getslice") ? Op::GetSlice : is("setslice") ? Op::SetSlice : Op::DelSlice, "", {x[0], x[1], x[2], x[3], is("setslice") ? x[4] : Any()});
        Any given[2] = {call_value(x[n - 1], "", x + 1, 3), is("setslice") ? x[4] : Any()}, out;
        if (!raised())
            dunder(x[0], name, given, is("setslice") ? 2 : 1, out);
        return raised() || !is("getslice") ? Any() : out;
    }
    if (is("seq_index")) {   // the index of a typed list, tuple or str: (x, "list", "tuple" or "string")
        const Any a = indexed(x[0]);
        if (raised())
            return Any();
        if (!is_intlike(a)) {
            const std::string what(str_of(x[1]).view());
            return type_error(what + (what == "string" ? " indices must be integers, not " + quoted(a) : std::string(" indices must be integers or slices, not ") + tp_name(a))), Any();
        }
        return Any::of_int(int_val(a));
    }
    if (is("slice_bound")) {   // a bound of a slice of a typed value: (x, the bound where x is None)
        if (x[0].kind() == Kind::None)
            return x[1];
        const Any a = indexed(x[0]);
        if (raised())
            return Any();
        if (!is_intlike(a))
            return type_error("slice indices must be integers or None or have an __index__ method"), Any();
        return Any::of_int(int_val(a));
    }
    if (is("real")) {   // a standard module's float parameter: the number x is, or what its __float__ or __index__ gives
        if (x[0].kind() == Kind::Float)
            return x[0];
        if (!is_num(x[0]) && !has_method(x[0], "__float__"_site) && !has_method(x[0], "__index__"_site))
            return type_error("must be real number, not " + std::string(tp_name(x[0]))), Any();
        return eval(Op::Float, "", {x[0]});
    }
    if (is("reals") || is("indexes")) {   // ... each of an iterable's items, a list of them; for an int parameter
        const Any items = eval(Op::Builtin, "list", {x[0]});
        list<Any> out;
        if (!raised())
            for (std::int64_t i = 0; i < list_of(items).size().value(); i++) {
                const Any item = eval(Op::Builtin, is("reals") ? "real" : "index_of", {list_of(items)[i]});
                if (raised())
                    return Any();
                out.append(item);
            }
        return raised() ? Any() : list_any(out);
    }
    if (is("index_of")) {   // a bound of range(), a start of enumerate(): the int x is, or its __index__'s
        const Any a = need_intlike(x[0]);
        return a.kind() == Kind::Bool ? Any::of_int(int_val(a)) : a;
    }
    if (is("hex") || is("oct") || is("bin")) {
        if (!only({}) || !arity(1, 1))
            return Any();
        const Any v = indexed(x[0]);
        return raised() ? Any() : base_text(v, is("hex") ? 'x' : is("oct") ? 'o' : 'b');
    }
    return not_yet("the built-in " + std::string(name) + "() of dynamic code"), Any();
}

}  // namespace

bool is_callable(const Any& a) { return callable(a); }

std::string text(const Any& a, bool as_str)
{
    if (as_str && a.kind() == Kind::Str)
        return std::string(str_of(a).view());
    if (Any r; as_str && dunder(a, "__str__"_site, nullptr, 0, r))
        return raised() ? std::string() : std::string(str_of(r).view());
    if (as_str && any_is_object<BaseException>(a))   // (its message; repr_into's is ValueError('...'))
        return std::string(exception_own_str(static_cast<BaseException*>(a.object())).view());
    std::string out;
    repr_into(out, a);
    return out;
}

namespace {
// how far two names are, as CPython weighs it for its suggestions: 2 a letter, 1 a change of case
std::size_t name_distance(std::string_view a, std::string_view b)
{
    auto cost = [](char x, char y) -> std::size_t {
        auto lower = [](char c) { return c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c; };
        return x == y ? 0 : lower(x) == lower(y) ? 1 : 2;
    };
    std::vector<std::size_t> row(b.size() + 1);
    for (std::size_t j = 0; j <= b.size(); j++)
        row[j] = 2 * j;
    for (std::size_t i = 0; i < a.size(); i++) {
        std::size_t left_up = row[0];
        row[0] = 2 * (i + 1);
        for (std::size_t j = 0; j < b.size(); j++) {
            const std::size_t up = row[j + 1];
            row[j + 1] = std::min({left_up + cost(a[i], b[j]), up + 2, row[j] + 2});
            left_up = up;
        }
    }
    return row[b.size()];
}
}  // namespace

// CPython's message for a keyword argument no parameter takes; names: those that some take
std::string unexpected_keyword_text(std::string_view shown, std::string_view given, const std::vector<std::string_view>& names)
{
    std::string out = std::string(shown) + "() got an unexpected keyword argument '" + std::string(given) + "'";
    std::string_view nearest;
    std::size_t least = std::string_view::npos;
    for (const std::string_view n : names) {
        const std::size_t d = given.size() > 40 || n.size() > 40 ? std::string_view::npos : name_distance(given, n);
        if (d <= (given.size() + n.size() + 3) / 3 && d < least) {
            least = d;
            nearest = n;
        }
    }
    return least == std::string_view::npos ? out : out + ". Did you mean '" + std::string(nearest) + "'?";
}

// ... and for positional-only parameters given by keyword ("a, b")
std::string positional_only_text(std::string_view shown, const std::string& names)
{
    return std::string(shown) + "() got some positional-only arguments passed as keyword arguments: '" + names + "'";
}

// CPython's message for a call with too many positional arguments: `given` of the `lo` to `hi`
// its parameters take, and the keyword-only ones given
std::string too_many_text(std::string_view shown, std::size_t lo, std::size_t hi, std::size_t given, std::size_t kwonly)
{
    std::string out = std::string(shown) + "() takes " + (lo == hi ? "" : "from " + std::to_string(lo) + " to ") + std::to_string(hi)
                      + " positional argument" + (lo == hi && hi == 1 ? "" : "s") + " but " + std::to_string(given);
    if (kwonly != 0)
        out += std::string(" positional argument") + (given == 1 ? "" : "s") + " (and " + std::to_string(kwonly) + " keyword-only argument"
               + (kwonly == 1 ? "" : "s") + ")";
    return out + (given == 1 && kwonly == 0 ? " was given" : " were given");
}

bool is_namedtuple_method(std::string_view name)
{
    return name == "_replace" || name == "_asdict" || name == "index" || name == "count";
}

void no_generator(const Any& a) { return type_error(std::string("expected a generator, got ") + tp_name(a)); }

Any iterator_of(const Any& v) { return make_iter(v, false); }
bool step_iterator(const Any& it, Any& out) { return next_of(it, out); }
Any steps_over(const Any& v) { return is_iter(v) ? v : make_iter(v, true); }

bool has_builtin_method(std::string_view type, std::string_view name)
{
    struct Methods {
        std::string_view type, names;   // (each name between spaces)
    };
    // (the operators and the other names between underscores that a type has beside every object's)
    static constexpr Methods operators[] = {
    {"str", " __add__ __contains__ __ge__ __getitem__ __gt__ __iter__ __le__ __len__ __lt__ __mod__ __mul__ "
        "__rmod__ __rmul__ "},
    {"list", " __add__ __contains__ __delitem__ __ge__ __getitem__ __gt__ __iadd__ __imul__ __iter__ __le__ __len__ "
        "__lt__ __mul__ __reversed__ __rmul__ __setitem__ "},
    {"int", " __abs__ __add__ __and__ __bool__ __ceil__ __divmod__ __float__ __floor__ __floordiv__ __ge__ __gt__ "
        "__index__ __int__ __invert__ __le__ __lshift__ __lt__ __mod__ __mul__ __neg__ __or__ __pos__ __pow__ "
        "__radd__ __rand__ __rdivmod__ __rfloordiv__ __rlshift__ __rmod__ __rmul__ __ror__ __round__ __rpow__ "
        "__rrshift__ __rshift__ __rsub__ __rtruediv__ __rxor__ __sub__ __truediv__ __trunc__ __xor__ "},
    {"float", " __abs__ __add__ __bool__ __ceil__ __divmod__ __float__ __floor__ __floordiv__ __ge__ __getformat__ "
        "__gt__ __int__ __le__ __lt__ __mod__ __mul__ __neg__ __pos__ __pow__ __radd__ __rdivmod__ "
        "__rfloordiv__ __rmod__ __rmul__ __round__ __rpow__ __rsub__ __rtruediv__ __sub__ __truediv__ "
        "__trunc__ "},
    {"dict", " __contains__ __delitem__ __ge__ __getitem__ __gt__ __ior__ __iter__ __le__ __len__ __lt__ __or__ "
        "__reversed__ __ror__ __setitem__ "},
    {"set", " __and__ __contains__ __ge__ __gt__ __iand__ __ior__ __isub__ __iter__ __ixor__ __le__ __len__ __lt__ "
        "__or__ __rand__ __ror__ __rsub__ __rxor__ __sub__ __xor__ "},
    {"frozenset", " __and__ __contains__ __ge__ __gt__ __iter__ __le__ __len__ __lt__ __or__ __rand__ __ror__ __rsub__ "
        "__rxor__ __sub__ __xor__ "},
    {"tuple", " __add__ __contains__ __ge__ __getitem__ __gt__ __iter__ __le__ __len__ __lt__ __mul__ __rmul__ "},
    {"bytes", " __add__ __bytes__ __contains__ __ge__ __getitem__ __gt__ __iter__ __le__ __len__ __lt__ __mod__ "
        "__mul__ __rmod__ __rmul__ "},
    {"array", " __add__ __contains__ __delitem__ __ge__ __getitem__ __gt__ __iadd__ __imul__ __iter__ __le__ __len__ "
        "__lt__ __mul__ __rmul__ __setitem__ "},
    {"bytearray", " __add__ __contains__ __delitem__ __ge__ __getitem__ __gt__ __iadd__ __imul__ __iter__ __le__ __len__ "
        "__lt__ __mod__ __mul__ __rmod__ __rmul__ __setitem__ "},
    {"dict_keys", " __and__ __contains__ __ge__ __gt__ __iter__ __le__ __len__ __lt__ __or__ __rand__ __reversed__ "
        "__ror__ __rsub__ __rxor__ __sub__ __xor__ "},
    {"dict_items", " __and__ __contains__ __ge__ __gt__ __iter__ __le__ __len__ __lt__ __or__ __rand__ __reversed__ "
        "__ror__ __rsub__ __rxor__ __sub__ __xor__ "},
    {"dict_values", " __ge__ __gt__ __iter__ __le__ __len__ __lt__ __reversed__ "},
    {"range", " __bool__ __contains__ __ge__ __getitem__ __gt__ __iter__ __le__ __len__ __lt__ __reversed__ "},
    };
    static constexpr Methods methods[] = {
    {"str", " capitalize casefold center count encode endswith expandtabs find format format_map index "
        "isalnum isalpha isascii isdecimal isdigit isidentifier islower isnumeric isprintable "
        "isspace istitle isupper join ljust lower lstrip maketrans partition removeprefix "
        "removesuffix replace rfind rindex rjust rpartition rsplit rstrip split splitlines "
        "startswith strip swapcase title translate upper zfill "},
    {"list", " append clear copy count extend index insert pop remove reverse sort "},
    {"int", " as_integer_ratio bit_count bit_length conjugate from_bytes is_integer to_bytes "},
    {"bool", " as_integer_ratio bit_count bit_length conjugate from_bytes is_integer to_bytes "},
    {"float", " as_integer_ratio conjugate from_number is_integer "},
    {"dict", " clear copy fromkeys get items keys pop popitem setdefault update values "},
    {"set", " add clear copy difference difference_update discard intersection intersection_update "
        "isdisjoint issubset issuperset pop remove symmetric_difference "
        "symmetric_difference_update union update "},
    {"frozenset", " copy difference intersection isdisjoint issubset issuperset symmetric_difference union "},
    {"tuple", " count index "},
    {"bytes", " capitalize center count decode endswith expandtabs find fromhex hex index isalnum isalpha isascii isdigit "
        "islower isspace istitle isupper join ljust lower lstrip maketrans partition removeprefix removesuffix replace rfind "
        "rindex rjust rpartition rsplit rstrip split splitlines startswith strip swapcase title translate upper zfill "},
    {"array", " __copy__ __deepcopy__ append byteswap clear count extend frombytes fromlist index insert itemsize pop remove reverse tobytes tolist typecode "},
    {"bytearray", " append clear copy extend insert pop remove reverse capitalize center count decode endswith expandtabs find fromhex hex index isalnum isalpha isascii isdigit "
        "islower isspace istitle isupper join ljust lower lstrip maketrans partition removeprefix removesuffix replace rfind "
        "rindex rjust rpartition rsplit rstrip split splitlines startswith strip swapcase title translate upper zfill "},
    };
    auto listed = [&](std::string_view names) {
        for (std::size_t at = names.find(name); at != std::string_view::npos; at = names.find(name, at + 1))
            if (names[at - 1] == ' ' && names[at + name.size()] == ' ')
                return true;
        return false;
    };
    if (name.empty())
        return false;
    if (name.starts_with("__") && listed(" __eq__ __ne__ __str__ __repr__ __hash__ "))
        return true;
    if (name.starts_with("__"))
        for (const Methods& m : operators)
            if (m.type == (type == "bool" ? std::string_view("int") : type) && listed(m.names))
                return true;
    for (const Methods& m : methods)
        if (type == m.type)
            return listed(m.names);
    if (type == "dict_keys" || type == "dict_items")
        return listed(" isdisjoint ");
    if (type == "range")
        return listed(" count index ");
    if ((type == "function" || type == "method" || type == "builtin_function_or_method") && name == "__call__")
        return true;
    if (type == "generator" && listed(" close send throw "))
        return true;
    if (type == "generator" || type.ends_with("iterator") || type == "enumerate" || type == "zip" || type == "reversed")
        return listed(" __iter__ __next__ ");
    return false;
}

const GcType PlainObject::gc_type = heap_type<PlainObject>();
const Descriptor PlainObject::descriptor = detail::runtime_descriptor<PlainObject>("object");

// (its text is its name, as that of list[int])
const Descriptor not_implemented{"NotImplemented", nullptr, nullptr, "builtins", type_id("builtins", "NotImplemented"), Kind::Class, DescFlags::type_form};
const Descriptor not_implemented_type{"NotImplementedType", nullptr, nullptr, "builtins", type_id("builtins", "NotImplementedType"), Kind::Class};
const Descriptor omitted{"<omitted>", nullptr, nullptr, "builtins", type_id("builtins", "<omitted>"), Kind::Class, DescFlags::type_form};

void namedtuple_set_error(std::string_view cls, std::string_view name, bool field, bool method)
{
    const std::string c = "'" + std::string(cls) + "' object ", n = "'" + std::string(name) + "'";
    return raise_built(FaultKind::AttributeError, [&] {
        return field ? "can't set attribute" : method ? c + "attribute " + n + " is read-only"
               : c + "has no attribute " + n + " and no __dict__ for setting new attributes";
    });
}

Any pow_mod(const Any& b, const Any& e, const Any& m)
{
    for (const Any* v : {&b, &e, &m})
        if (!is_intlike(*v))
            return type_error("pow() 3rd argument not allowed unless all arguments are integers"), Any();
    return Any::of_int(snakehead::pow_mod(int_val(b), int_val(e), int_val(m)));
}

// The place in os_error_ of an OSError's own attribute, or of a StopIteration's value and a SystemExit's code; or -1
static int own_value_at(const Object* o, std::string_view name)
{
    if (is_instance(o, &OSError::descriptor)) {
#if defined(_WIN32)
        if (name == "winerror")
            return 4;
#endif
        return name == "errno" ? 0 : name == "strerror" ? 1 : name == "filename" ? 2 : name == "filename2" ? 3 : -1;
    }
    return (name == "value" && is_instance(o, &StopIteration::descriptor)) || (name == "code" && is_instance(o, &SystemExit::descriptor)) ? 0 : -1;
}

bool exception_attr(Object* o, std::string_view name, Any& out)
{
    const tuple_of<Any> args = exception_args(static_cast<BaseException*>(o));
    if (name == "args") {
        out = box(args);
        return true;
    }
    if (name == "value" && is_instance(o, &StopIteration::descriptor)) {
        out = exception_value(static_cast<BaseException*>(o));
        return true;
    }
    if (name == "code" && is_instance(o, &SystemExit::descriptor)) {
        out = args.size().value() == 0 || has_set_value(static_cast<BaseException*>(o)) ? exception_value(static_cast<BaseException*>(o))
            : args.size().value() == 1 ? args[0] : box(args);
        return true;
    }
    if (name == "__cause__" || name == "__context__") {
        const auto* const e = static_cast<const BaseException*>(o);
        out = box(static_cast<const Object*>(name == "__cause__" ? e->cause : e->context));
        return true;
    }
    if (name == "__notes__" && static_cast<BaseException*>(o)->notes_ != nullptr) {   // (the list itself, which add_note() goes on with)
        out = box_list<false>(exception_notes(static_cast<BaseException*>(o)), "list[str]");
        return true;
    }
    if (name == "__suppress_context__") {
        out = Any::of_bool(static_cast<const BaseException*>(o)->suppress_context);
        return true;
    }
    if (name == "__traceback__") {
        out = box(static_cast<const Object*>(static_cast<const BaseException*>(o)->trace()));
        return true;
    }
    const int at = own_value_at(o, name);
    if (at < 0)
        return false;
    out = os_error_attribute(static_cast<BaseException*>(o), at);
    return true;
}

// Whether one of CPython's own classes that o's is below has the attribute itself, beside the dict of the object
bool own_of_exception(const Descriptor* type, std::string_view name)
{
    struct Own {
        const Descriptor* of;
        std::string_view names;   // (with a space around each)
    };
    static constexpr std::string_view of_unicode = " encoding object start end reason ";
    static const Own table[] = {
        {&BaseException::descriptor, " args __cause__ __context__ __suppress_context__ __traceback__ __notes__ __class__ __dict__ "},
        {&StopIteration::descriptor, " value "},
        {&SystemExit::descriptor, " code "},
        {&OSError::descriptor, " errno strerror filename filename2 characters_written "},
        {&ImportError::descriptor, " msg name path name_from "},
        {&NameError::descriptor, " name "},
        {&AttributeError::descriptor, " name obj "},
        {&SyntaxError::descriptor, " msg filename lineno offset text end_lineno end_offset print_file_and_line "},
        {&UnicodeEncodeError::descriptor, of_unicode},
        {&UnicodeDecodeError::descriptor, of_unicode},
        {&UnicodeTranslateError::descriptor, of_unicode},
    };
    const std::string asked = " " + std::string(name) + " ";
    for (const Descriptor* d = type; d != nullptr; d = d->base)
        for (const Own& own : table)
            if (own.of == d && own.names.find(asked) != std::string_view::npos)
                return true;
#if defined(_WIN32)
    for (const Descriptor* d = type; name == "winerror" && d != nullptr; d = d->base)
        if (d == &OSError::descriptor)
            return true;
#endif
    return false;
}

bool set_exception_attr(Object* o, std::string_view name, const Any& v, const Any& items)
{
    if (!own_of_exception(descriptor_of(o), name))
        return false;
    auto* const e = static_cast<BaseException*>(o);
    if (name == "args")
        return exception_set_value(e, Int(-1), tuple_any(list_of(items).copy())), true;
    if (name == "__suppress_context__") {
        if (v.kind() != Kind::Bool)
            return type_error("attribute value type must be bool"), true;
        return exception_set_suppress_context(e, v.bool_value()), true;
    }
    if (name == "__traceback__") {
        Traceback* const tb = traceback_of(v, true);
        if (raised())
            return take_raised(), type_error("__traceback__ must be a traceback or None"), true;
        e->set_trace(tb);
        return true;
    }
    if (const int at = own_value_at(o, name); at >= 0)
        return exception_set_value(e, Int(at), v), true;
    const bool cause = name == "__cause__";
    if (!cause && name != "__context__")
        return type_error("setting '" + std::string(name) + "' of an exception of the class " + type_name(Any::of_object(descriptor_of(o), o)) + " after __init__ is not supported yet: a class above it has it"), true;
    if (!v.is_none() && (v.object() == nullptr || known(v) || !is_instance(v.object(), &BaseException::descriptor)))
        return type_error(std::string("exception ") + (cause ? "cause" : "context") + " must be None or derive from BaseException"), true;
    auto* const other = v.is_none() ? nullptr : static_cast<BaseException*>(v.object());
    return cause ? exception_set_cause(e, other) : exception_set_context(e, other), true;
}

Traceback* traceback_of(const Any& a, bool optional)
{
    if (optional && a.is_none())
        return nullptr;
    if (a.object() == nullptr || known(a) || !is_instance(a.object(), &Traceback::descriptor))
        return expected(a, "traceback"), nullptr;
    return static_cast<Traceback*>(a.object());
}

Any with_traceback_of(const Any& e, const Any& tb)
{
    Traceback* const given = traceback_of(tb, true);
    if (raised())
        return take_raised(), type_error("__traceback__ must be a traceback or None"), Any();
    with_traceback(static_cast<BaseException*>(e.object()), given);
    return e;
}

bool number_attr(const Any& x, std::string_view name, Any& out)
{
    if (x.object() != nullptr && !known(x) && is_instance(x.object(), &Traceback::descriptor)) {
        const auto* const tb = static_cast<const Traceback*>(x.object());
        if (name == "tb_next")
            out = box(static_cast<const Object*>(tb->next));
        else if (name == "tb_lineno")
            out = Any::of_int(Int(tb->line));
        else if (name == "tb_frame" || name == "tb_lasti")
            type_error("the attribute '" + std::string(name) + "' of a traceback is not supported by Snakehead (frames and bytecode cannot be inspected)");
        else if (name.starts_with("__"))
            return false;
        else
            attribute_error(x, name);
        return true;
    }
    if (is_array(x) && name != "__hash__")
        return array_attribute(x, name, out);
    if (is_range(x) && (name == "start" || name == "stop" || name == "step")) {
        const RangeObj* const r = range_obj(x);
        out = Any::of_int(name == "start" ? r->start : name == "stop" ? r->stop : r->step);
        return true;
    }
    if (name == "__hash__")   // (None of a type whose objects cannot be hashed)
        for (const std::string_view n : {"list", "dict", "set", "bytearray", "array", "dict_keys", "dict_items"})
            if (type_name(x) == n)
                return out = Any(), true;
    const bool whole = is_intlike(x);
    if (!whole && x.kind() != Kind::Float)
        return false;
    if (name == "real" || (whole && name == "numerator"))
        out = whole ? Any::of_int(int_val(x)) : x;
    else if (name == "imag")
        out = whole ? Any::of_int(0) : Any::of_float(0.0);
    else if (whole && name == "denominator")
        out = Any::of_int(1);
    else
        return false;
    return true;
}

bool number_method(const Any& x, std::string_view name, NumberResult& out)
{
    const bool whole = is_intlike(x);
    if (!whole && x.kind() != Kind::Float)
        return false;
    const double f = whole ? 0.0 : x.float_value();
    if (name == "is_integer")
        out.value = Any::of_bool(whole || (std::isfinite(f) && std::floor(f) == f));
    else if (name == "conjugate")
        out.value = whole ? Any::of_int(int_val(x)) : x;
    else if (name == "as_integer_ratio") {
        out.pair = true;
        out.second = Any::of_int(1);
        if (whole) {
            out.value = Any::of_int(int_val(x));
            return true;
        }
        if (std::isinf(f))
            return raise_kind(FaultKind::OverflowError, "cannot convert Infinity to integer ratio"), true;
        if (std::isnan(f))
            return raise_kind(FaultKind::ValueError, "cannot convert NaN to integer ratio"), true;
        int exponent = 0;
        double mantissa = std::frexp(f, &exponent);
        for (int i = 0; i < 300 && mantissa != std::floor(mantissa); i++) {
            mantissa *= 2.0;
            exponent--;
        }
#if !SNAKEHEAD_BIGINT
        // (one of the two past an int of a fixed size: not what wraps)
        if (exponent < 0 ? -exponent > detail::word_bits - 2 || !detail::word_holds(mantissa) : !detail::word_holds(f))
            return raise_kind(FaultKind::OverflowError, detail::float_past_int), true;
#endif
        const Any scale = Any::of_int(exponent < 0 ? -exponent : exponent);
        out.value = Any::of_int(snakehead::to_int(mantissa));
        if (exponent > 0)
            (void)binary(Op::LShift, out.value, scale, out.value);
        else
            (void)binary(Op::LShift, out.second, scale, out.second);
    } else if (whole && name == "bit_length")
        out.value = Any::of_int(int_bit_length(int_val(x)));
    else if (whole && name == "bit_count")
        out.value = Any::of_int(int_bit_count(int_val(x)));
    else
        return false;
    return true;
}

bool number_whole(const Any& x, std::string_view name, Any& out)
{
    if (is_intlike(x))
        out = Any::of_int(int_val(x));
    else if (x.kind() == Kind::Float) {
        const double f = x.float_value();
        out = Any::of_int(snakehead::to_int(name == "floor" ? std::floor(f) : name == "ceil" ? std::ceil(f) : std::trunc(f)));
    } else
        return false;
    return true;
}

const Descriptor* builtin_type(std::string_view name)
{
    struct KnownType {
        std::string_view name;
        const Descriptor* type;
    };
    static constexpr KnownType known_types[] = {
        {"NoneType", &none_type}, {"int", &int_type}, {"float", &float_type}, {"bool", &bool_type}, {"str", &StrObject::descriptor},
        {"list", &list_type}, {"dict", &dict_type}, {"set", &set_type}, {"tuple", &tuple_type}, {"type", &type_type},
        {"object", &PlainObject::descriptor}, {"bytes", &BytesObject::descriptor}, {"bytearray", &ByteArrayObject::descriptor}};
    for (const KnownType& t : known_types)
        if (name == t.name)
            return t.type;
    // those with no descriptor every value of theirs shares
    static constexpr auto named = [](const char* n) { return Descriptor{n, nullptr, nullptr, "builtins", type_id("builtins", n), Kind::Class}; };
    static constexpr Descriptor others[] = {
        named("frozenset"), named("range"), named("function"), named("method"),
        named("builtin_function_or_method"), named("generator"), named("dict_keys"), named("dict_values"), named("dict_items"),
        named("enumerate"), named("zip"), named("map"), named("filter"), named("iterator"), named("range_iterator"),
        named("property"), named("module")};
    for (const Descriptor& d : others)
        if (name == d.name)
            return &d;
    return nullptr;
}

namespace {

const Descriptor union_type{"Union", nullptr, nullptr, "typing", type_id("typing", "Union"), Kind::Class};
const Descriptor alias_type{"GenericAlias", nullptr, nullptr, "types", type_id("types", "GenericAlias"), Kind::Class};

struct TypeUnion {
    const Descriptor* form;
    const Descriptor* first;   // the first made of the same types
    std::vector<const Descriptor*> members;
};
// The unions made so far; a job's thread makes them too
struct TypeUnions {
    std::vector<std::unique_ptr<TypeUnion>> made;
    snakehead::os::mutex making;
};
TypeUnions& type_unions()
{
    static TypeUnions all;
    return all;
}
const TypeUnion* union_of(const Descriptor* t)
{
    if ((t->flags & DescFlags::type_form) == 0)
        return nullptr;
    TypeUnions& all = type_unions();
    const std::lock_guard<snakehead::os::mutex> hold(all.making);
    for (const auto& u : all.made)
        if (u->form == t)
            return u.get();
    return nullptr;
}

// a type as an argument of a union or in brackets: None and a TypeVar too; null for another value
const Descriptor* type_argument(const Any& a)
{
    if (a.is_none())
        return &none_type;
    if (a.kind() == Kind::Type)
        return a.type_value() == &not_implemented || a.type_value() == &omitted ? nullptr : a.type_value();
    const Descriptor* const d = a.type();
    if (d != nullptr && d->module != nullptr && std::strcmp(d->module, "typing") == 0 && type_short_name(d) == std::string_view("TypeVar")) {
        const str text(any_repr_text(a));
        return raised() ? nullptr : type_form(text);
    }
    return nullptr;
}

// ... and its text there
std::string type_argument_text(const Descriptor* d)
{
    if (d == &none_type)
        return "None";
    if ((d->flags & DescFlags::type_form) != 0)
        return d->name;
    const bool builtin = d->module == nullptr || std::strcmp(d->module, "builtins") == 0;
    return (builtin ? "" : std::string(d->module) + ".") + type_qual_name(d);
}

}  // namespace

std::string_view container_made(const Descriptor* t)
{
    const std::string_view name = t->name;
    const std::string_view made = name.substr(0, name.find('['));
    if (made.size() == name.size() || (t->flags & DescFlags::type_form) == 0 || union_of(t) != nullptr)
        return {};
    for (const std::string_view c : {"list", "dict", "set", "frozenset", "tuple"})
        if (made == c)
            return c;
    return {};
}

std::string native_method_qualname(const Any& self, std::string_view name)
{
    return std::string(self.kind() == Kind::Type ? type_short_name(self.type_value()) : type_name(self)) + "." + std::string(name);
}

std::string native_method_text(const Any& self, std::string_view name)
{
    static constexpr std::string_view of_class[] = {"from_bytes", "from_number", "fromhex", "fromkeys", "maketrans"};
    const std::string shown(name);
    const bool special = is_special(shown.c_str());
    if (self.kind() == Kind::Type) {
        const std::string of = type_short_name(self.type_value());
        if (std::find(std::begin(of_class), std::end(of_class), name) != std::end(of_class))
            return "<built-in method " + shown + (name == "maketrans" ? ">" : " of type object at " + detail::address_text(self.type_value()) + ">");
        return (special ? "<slot wrapper '" : "<method '") + shown + "' of '" + of + "' objects>";
    }
    return (special ? "<method-wrapper '" + shown + "'" : "<built-in method " + shown) + " of " + type_name(self) + " object at " + detail::address_text(self.object()) + ">";
}

const Descriptor* type_identity(const Descriptor* t)
{
    const TypeUnion* const u = union_of(t);
    return u != nullptr ? u->first : t;
}

const Descriptor* type_union(const Any& a, const Any& b)
{
    if (a.is_none() && b.is_none())
        return nullptr;
    std::vector<const Descriptor*> members;
    for (const Any* const x : {&a, &b}) {
        const Descriptor* const t = type_argument(*x);
        if (t == nullptr)
            return nullptr;
        const TypeUnion* const inner = union_of(t);
        for (const Descriptor* const k : inner != nullptr ? inner->members : std::vector<const Descriptor*>{t})
            if (std::find(members.begin(), members.end(), k) == members.end())
                members.push_back(k);
    }
    if (members.size() == 1)
        return members[0];
    std::string text;
    for (const Descriptor* const k : members)
        text += (text.empty() ? "" : " | ") + type_argument_text(k);
    const Descriptor* const form = type_form(str(text));
    TypeUnions& all = type_unions();
    const std::lock_guard<snakehead::os::mutex> hold(all.making);
    const Descriptor* first = form;
    for (const auto& u : all.made) {
        if (u->form == form)
            return form;
        if (first == form && u->members.size() == members.size()
            && std::all_of(members.begin(), members.end(), [&](const Descriptor* k) { return std::find(u->members.begin(), u->members.end(), k) != u->members.end(); }))
            first = u->first;
    }
    all.made.push_back(std::make_unique<TypeUnion>(TypeUnion{form, first, std::move(members)}));
    return form;
}

const Descriptor* type_subscript(const Any& a, const std::vector<Any>& args)
{
    static constexpr std::string_view generics[] = {"list", "dict", "set", "frozenset", "tuple", "type"};
    if (a.kind() != Kind::Type)
        return nullptr;
    const Descriptor* const t = a.type_value();
    if (std::none_of(std::begin(generics), std::end(generics), [&](std::string_view n) { return builtin_type(n) == t; }))
        return nullptr;
    std::string text;
    for (const Any& x : args) {
        const Descriptor* const k = type_argument(x);
        if (k == nullptr)
            return nullptr;
        text += (text.empty() ? "" : ", ") + type_argument_text(k);
    }
    return type_form(str(std::string(type_short_name(t)) + "[" + (args.empty() ? "()" : text) + "]"));
}

const Descriptor* type_of_value(const Any& a)
{
    if (a.kind() == Kind::Type) {
        const Descriptor* const t = a.type_value();
        if (t == &not_implemented)
            return &not_implemented_type;
        return (t->flags & DescFlags::type_form) == 0 || t == &omitted ? &type_type : union_of(t) != nullptr ? &union_type : &alias_type;
    }
    // (len as a value is a function here, and C.m one looked up by its name)
    if (is_func(a) && shown_name(func_obj(a)->info).data() != func_obj(a)->info->name)
        return builtin_type("builtin_function_or_method");
    if (is_native_bound(a) && native_bound(a)->self.kind() == Kind::Type)
        if (const Descriptor* of; const Method* const m = own_method_of(native_bound(a)->self.type_value(), str_of(native_bound(a)->name).view(), of))
            return builtin_type(m->class_level ? "method" : "function");
    const Descriptor* d = a.type();
    if (known(a) || d == nullptr || d->module == nullptr || std::string_view(d->module) == "builtins")
        if (const Descriptor* t = builtin_type(type_name(a)))
            return t;
    return d;
}

// Whether v is an object of a class derived from `base` of stdlib/_dyn_collections.py
bool collections_class(const Any& v, std::string_view base)
{
    for (const Descriptor* b = v.type(); b != nullptr; b = b->base)
        if (b->module != nullptr && std::strcmp(b->module, "collections") == 0 && type_short_name(b) == base)
            return true;
    return false;
}

// ... and the built-in type that a class is below by one of stdlib/_dyn_bases.py, or null
const Descriptor* built_in_above(const Descriptor* d)
{
    static constexpr std::pair<std::string_view, std::string_view> of[] = {
        {"DictObject", "dict"}, {"ListObject", "list"}, {"SetObject", "set"}, {"FrozenSetObject", "frozenset"},
        {"IntObject", "int"}, {"FloatObject", "float"}, {"StrObject", "str"}, {"BytesObject", "bytes"}, {"TupleObject", "tuple"}};
    for (; d != nullptr; d = d->base)
        if (d->module != nullptr && (std::strcmp(d->module, "_dyn_bases") == 0 || std::strcmp(d->module, "_dyn_values") == 0))
            for (const auto& [name, type] : of)
                if (type_short_name(d) == name)
                    return builtin_type(type);
    return nullptr;
}

// C.n = x where a cached_property n is above C (or of C): an object may hold the value of its own already, which CPython reads first
void over_member(std::string_view name)
{
    raise_built(FaultKind::AttributeError, [&] { return "cannot reassign member '" + std::string(name) + "'"; });
}

void over_cached(const Descriptor* c, std::string_view name)
{
    type_error("setting '" + std::string(name) + "' of the class '" + type_attr_qualname(c).text() + "' over a cached_property is not supported in dynamic code yet");
}

const Descriptor* held_base(const Any& v, const Descriptor* t)
{
    if (v.object() == nullptr || known(v))
        return nullptr;
    const bool dict = t == &dict_type;
    if (!dict && built_in_above(v.type()) != t)
        return nullptr;
    for (const Descriptor* d = v.type(); d != nullptr; d = d->base) {
        const std::string_view module = d->module != nullptr ? d->module : "", name = type_short_name(d);
        if (dict && module == "_dyn_vars")   // (vars(x), whose methods read x)
            return nullptr;
        if (dict ? (module == "_dyn_bases" && name == "DictObject") || (module == "collections" && name == "DictBase")
                 : (module == "_dyn_bases" || module == "_dyn_values") && name.ends_with("Object") && name != "ValueObject")
            return d;
    }
    return nullptr;
}

void about_type(const Any& type, Any& base_out, Any& names_out)
{
    const Descriptor* const d = type.type_value();
    const bool exception = is_subtype(d, &BaseException::descriptor);
    const bool own = d->module != nullptr && std::strcmp(d->module, "builtins") != 0;
    const Descriptor* base = d == &PlainObject::descriptor ? nullptr : &PlainObject::descriptor;
    if (d == &bool_type)
        base = &int_type;
    else if ((own || exception) && d->base != nullptr)
        base = d->base;
    base_out = base == nullptr ? Any() : Any::of_type(base);
    std::string names = own ? "" : builtin_names(type_short_name(d));
    if (exception && !own) {
        names += "__setstate__ add_note with_traceback __cause__ __context__ __dict__ __suppress_context__ __traceback__ args ";
        const auto below = [&](const Descriptor& k, const char* more) { if (is_subtype(d, &k)) names += more; };
        below(OSError::descriptor, "characters_written errno filename filename2 strerror ");
        below(StopIteration::descriptor, "value ");
        below(SystemExit::descriptor, "code ");
        if (const std::string_view n = type_short_name(d); n == "AttributeError")
            names += "name obj ";
        else if (n == "NameError" || n == "UnboundLocalError")
            names += "name ";
        else if (n == "ImportError" || n == "ModuleNotFoundError")
            names += "msg name name_from path ";
        else if (n == "UnicodeEncodeError" || n == "UnicodeDecodeError" || n == "UnicodeTranslateError")
            names += "encoding end object reason start ";
    }
    names_out = own ? Any() : of_str(str(std::string_view(names)));
}
Any about_type(const Any& type)
{
    Any base, names;
    about_type(type, base, names);
    return list_any(list<Any>{base, names});
}

Any function_attributes(const Any& f) { return function_dict(f, true); }

bool own_member_value(const Any& a, Any& out)
{
    if (has_table(a))
        if (const Answer* const n = answer_of("_value_"_site, a); n->type == a.type() && n->field != nullptr && n->what != Answer::OfClass) {
            out = field_get(n->field, a.object_unchecked());
            return true;
        }
    const Field* f = find_field(a, "_value_");
    if (f == nullptr)
        return false;
    out = field_get(f, a.object());
    return true;
}
bool (*enum_member_value)(const Any& a, Any& out) = own_member_value;

bool enum_prim(const Any& a, bool text, Any& out)
{
    if (a.object() == nullptr || known(a))
        return false;
    for (const Descriptor* d = a.type(); d != nullptr; d = d->base)
        if (d->module != nullptr && d->module[0] == '_') {
            if (std::strcmp(d->module, "_enum") == 0 && type_short_name(d) == std::string_view(text ? "StrEnum" : "IntEnum"))
                return enum_member_value(a, out);
            if (!text && std::strcmp(d->module, "_flags") == 0 && type_short_name(d) == std::string_view("IntFlag"))
                return enum_member_value(a, out);
            if (std::strcmp(d->module, "_dyn_values") == 0 && type_short_name(d) == std::string_view(text ? "StrObject" : "IntObject"))
                return enum_member_value(a, out);
        }
    return false;
}

bool plain_value(const Any& a, Any& out)
{
    if (enum_prim(a, false, out) || enum_prim(a, true, out))
        return true;
    return held_value(a, "float", out) || held_value(a, "bytes", out) || held_value(a, "tuple", out);
}

bool held_value(const Any& a, std::string_view type, Any& out)
{
    if (a.object() == nullptr || known(a))
        return false;
    const Descriptor* const t = built_in_above(a.type());
    return t != nullptr && type_short_name(t) == type && enum_member_value(a, out);
}

bool is_sequence(const Any& a)
{
    return is_range(a) || is_array(a) || (a.object() != nullptr && !known(a) && collections_class(a, "deque"));
}

namespace {
// The Protocols noted: a list that only grows, read without a lock
struct NotedProtocol {
    const Descriptor* d;
    std::vector<std::string> methods, others;
    bool checkable;
    int (*has)(const Any& x, std::string_view name);
    const NotedProtocol* next;
};
constinit std::atomic<const NotedProtocol*> noted_protocols{nullptr};
const NotedProtocol* noted_protocol(const Descriptor* d)
{
    for (const NotedProtocol* p = noted_protocols.load(std::memory_order_acquire); p != nullptr; p = p->next)
        if (p->d == d)
            return p;
    return nullptr;
}
std::vector<std::string> words_of(std::string_view s)
{
    std::vector<std::string> out;
    for (std::size_t at = 0; at < s.size();) {
        const std::size_t end = std::min(s.find(' ', at), s.size());
        out.emplace_back(s.substr(at, end - at));
        at = end + 1;
    }
    return out;
}
// (A special method that a Protocol only says is there is no method of its class (Syntax.Dyn_protocols), yet an object of a class
// derived from it has it.)
bool inherits_from_protocol(const Any& a, const std::string& name)
{
    for (const Descriptor* b = type_of_value(a); b != nullptr; b = b->base)
        if (const NotedProtocol* const q = noted_protocol(b); q != nullptr && std::find(q->methods.begin(), q->methods.end(), name) != q->methods.end())
            return true;
    return false;
}
// isinstance(a, the Protocol p), a no object of a class derived from it
// Whether hash() takes [a]: its own __hash__ if it has one; an object's of a class with an __eq__ alone is None
bool has_hash(const Any& a, const NotedProtocol* q)
{
    const std::string_view own = type_name(a);
    for (const std::string_view n : {"list", "dict", "set", "bytearray", "dict_keys", "dict_items", "array", "deque", "defaultdict", "Counter", "OrderedDict", "ChainMap"})
        if (own == n)
            return false;
    if (a.object() == nullptr || known(a) || type_of_value(a) == builtin_type(own))
        return true;
    if (q->has(a, "_snk_no_hash") == 1)   // (__hash__ = None: Syntax.Small_forms)
        return false;
    const int hash = q->has(a, "__hash__");
    return hash == 1 || (hash == 0 && !has_method(a, "__eq__"_site) && q->has(a, "__eq__") == 0);
}

bool conforms(const Any& a, const NotedProtocol* p)
{
    if (!p->checkable)
        return type_error("Instance and class checks can only be used with @runtime_checkable protocols"), false;
    for (const Descriptor* b = p->d; b != nullptr; b = b->base)
        if (const NotedProtocol* const q = noted_protocol(b)) {
            const auto asks = [&](std::string_view name) { return std::find(q->methods.begin(), q->methods.end(), name) != q->methods.end(); };
            // (one of collections.abc's: a class is asked as an object of type, which can be called and hashed and has nothing else)
            if (asks("__subclasshook__") && a.kind() == Kind::Type)
                return q->methods.size() == 2 && (asks("__call__") || asks("__hash__"));
            if (asks("__hash__") && !has_hash(a, q))
                return false;
            for (const std::string& name : q->others)
                if (q->has(a, name) == 0 || raised())
                    return false;
            for (const std::string& name : q->methods)
                if (const int has = name == "__subclasshook__" || name == "__hash__" ? 1 : q->has(a, name);
                    raised() || has == 2
                    || (has == 0 && !inherits_from_protocol(a, name)
                        && !(name == "__reversed__" && asks("__subclasshook__") && has_builtin_method(type_name(a), "index"))))
                    return false;
        }
    return true;
}
}  // namespace

void note_protocol(const Descriptor* d, std::string_view methods, std::string_view others, bool checkable, int (*has)(const Any& x, std::string_view name))
{
    auto* const p = new NotedProtocol{d, words_of(methods), words_of(others), checkable, has, noted_protocols.load(std::memory_order_acquire)};
    while (!noted_protocols.compare_exchange_weak(p->next, p, std::memory_order_acq_rel)) {}
}
namespace {
struct NotedAbstract {
    const Descriptor* d;
    std::string text;
    const NotedAbstract* next;
};
constinit std::atomic<const NotedAbstract*> noted_abstract{nullptr};
}  // namespace
void note_abstract(const Descriptor* d, std::string_view text)
{
    auto* const p = new NotedAbstract{d, std::string(text), noted_abstract.load(std::memory_order_acquire)};
    while (!noted_abstract.compare_exchange_weak(p->next, p, std::memory_order_acq_rel)) {}
}
const std::string* abstract_text(const Descriptor* d)
{
    for (const NotedAbstract* p = noted_abstract.load(std::memory_order_acquire); p != nullptr; p = p->next)
        if (p->d == d)
            return &p->text;
    return nullptr;
}
namespace {
struct NotedCopy {
    const Descriptor *of, *copy;
    const NotedCopy* next;
};
constinit std::atomic<const NotedCopy*> noted_copies{nullptr};
bool below_copy(const Descriptor* d, const Descriptor* t) { return seen_as(d, t) != t; }
}  // namespace
const Descriptor* seen_as(const Descriptor* d, const Descriptor* of)
{
    for (const Descriptor* k = next_copy(of); k != nullptr; k = next_copy(of, k))
        if (is_subtype(d, k))
            return k;
    return of;
}
void note_copy(const Descriptor* of, const Descriptor* copy)
{
    auto* const p = new NotedCopy{of, copy, noted_copies.load(std::memory_order_acquire)};
    while (!noted_copies.compare_exchange_weak(p->next, p, std::memory_order_acq_rel)) {}
}
const Descriptor* next_copy(const Descriptor* of, const Descriptor* after)
{
    for (const NotedCopy* p = noted_copies.load(std::memory_order_acquire); p != nullptr; p = p->next) {
        if (after == nullptr && p->of == of)
            return p->copy;
        if (p->copy == after)
            after = nullptr;
    }
    return nullptr;
}
bool is_protocol(const Descriptor* d) { return noted_protocols.load(std::memory_order_acquire) != nullptr && noted_protocol(d) != nullptr; }

bool instance_of(const Any& a, const Descriptor* t)
{
    if (Any x; (t == &int_type && enum_prim(a, false, x)) || (t == &StrObject::descriptor && enum_prim(a, true, x)))
        return true;
    if (t == &PlainObject::descriptor)
        return true;
    if ((t->flags & DescFlags::type_form) != 0 && t != &not_implemented) {
        const TypeUnion* const u = union_of(t);
        if (u == nullptr)
            return type_error("isinstance() argument 2 cannot be a parameterized generic"), false;
        for (const Descriptor* const k : u->members)
            if (instance_of(a, k) || raised())
                return !raised();
        return false;
    }
    const Descriptor* d = type_of_value(a);
    if (d == t || (d == &bool_type && t == &int_type) || (t == &tuple_type && is_tuple(a)))
        return true;
    // a defaultdict, a Counter, an OrderedDict: a dict's subclasses in CPython
    if (a.object() != nullptr && !known(a) && t == &dict_type && collections_class(a, "DictBase"))
        return true;
    if (a.object() != nullptr && !known(a) && built_in_above(a.type()) == t)
        return true;
    if (a.object() != nullptr && !known(a) && (is_subtype(a.type(), t) || below_copy(a.type(), t)))
        return true;
    if (noted_protocols.load(std::memory_order_relaxed) != nullptr) [[unlikely]]
        if (const NotedProtocol* const p = noted_protocol(t))
            return conforms(a, p);
    if (const auto stands = stands_for.load(std::memory_order_relaxed); stands != nullptr) [[unlikely]]
        return stands(d, t);
    return false;
}

bool of_declining_module(const Descriptor* t)
{
    if (t != nullptr && t->module != nullptr && std::string_view(t->module) == "builtins" && std::string_view(t->name).ends_with("complex"))
        return true;
    static constexpr std::string_view modules[] = {"datetime", "decimal", "fractions", "ipaddress", "pathlib", "statistics"};
    for (; t != nullptr; t = t->base)
        if (t->module != nullptr && std::find(std::begin(modules), std::end(modules), std::string_view(t->module)) != std::end(modules))
            return true;
    return false;
}

bool operand_declined(const Descriptor* t, std::string_view name)
{
    static constexpr std::string_view orders[] = {"__lt__", "__le__", "__gt__", "__ge__", "__divmod__", "__rdivmod__"};
    const BaseException* const e = ctx().raised;
    if (descriptor_of(e) != &TypeError::descriptor || e->args() == nullptr)
        return false;
    const list<Any> args = list<Any>::of_object(static_cast<ListObject<Any>*>(e->args()));
    // (raise_narrowed_type's text)
    if (args.size() != 1 || !is_str(args[0]) || !str_of(args[0]).view().starts_with("expected "))
        return false;
    bool of_operator = std::find(std::begin(orders), std::end(orders), name) != std::end(orders);
    for (const auto& both : binary_sites)
        of_operator = of_operator || name == both[0].name || name == both[1].name;
    if (!of_operator || !of_declining_module(t))
        return false;
    (void)take_raised();
    return true;
}

bool divmod_takes(const Any& a, const Any& b)
{
    const auto number = [](const Any& x) { Any r; return is_num(x) || enum_prim(x, false, r); };
    if (!number(a) || !number(b))
        return type_error("unsupported operand type(s) for divmod(): " + quoted(a) + " and " + quoted(b)), false;
    return true;
}

bool subclass_of(const Descriptor* d, const Descriptor* t)
{
    if ((t->flags & DescFlags::type_form) != 0 && t != &not_implemented) {
        const TypeUnion* const u = union_of(t);
        if (u == nullptr)
            return type_error("issubclass() argument 2 cannot be a parameterized generic"), false;
        for (const Descriptor* const k : u->members)
            if (subclass_of(d, k) || raised())
                return !raised();
        return false;
    }
    if (t == &PlainObject::descriptor || d == t || (d == &bool_type && t == &int_type))
        return true;
    // the classes that CPython derives from a built-in type (instance_of)
    if (built_in_above(d) == t)
        return true;
    for (const Descriptor* b = d; b != nullptr; b = b->base) {
        if (b->module == nullptr)
            continue;
        const std::string_view name = type_short_name(b);
        if (std::strcmp(b->module, "_enum") == 0
            && ((t == &int_type && name == "IntEnum") || (t == &StrObject::descriptor && name == "StrEnum")))
            return true;
        if (t == &int_type && std::strcmp(b->module, "_flags") == 0 && name == "IntFlag")
            return true;
        if (std::strcmp(b->module, "collections") == 0 && name == "DictBase" && t == builtin_type("dict"))
            return true;
    }
    for (const Descriptor* b = d; b != nullptr; b = b->base)   // (a built-in type has no table of its bases)
        if (b == t)
            return true;
    return below_copy(d, t);
}

bool dunder_operation(std::string_view name, std::size_t nargs, Op& op)
{
    struct Entry {
        std::string_view name;
        std::size_t nargs;
        Op op;
    };
    static constexpr Entry entries[] = {
        {"__len__", 0, Op::Len}, {"__iter__", 0, Op::Iter}, {"__next__", 0, Op::Next}, {"__str__", 0, Op::Str},
        {"__repr__", 0, Op::Repr}, {"__contains__", 1, Op::Contains}, {"__getitem__", 1, Op::GetItem},
        {"__delitem__", 1, Op::DelItem}, {"__eq__", 1, Op::Eq}, {"__ne__", 1, Op::Ne}, {"__setitem__", 2, Op::SetItem}};
    for (const Entry& e : entries)
        if (e.name == name && e.nargs == nargs) {
            op = e.op;
            return true;
        }
    return false;
}

namespace {
std::atomic<FuncSlot*> function_slots{nullptr};   // the filled ones: roots
void trace_functions(Tracer& t, void*) noexcept
{
    static_assert(sizeof(std::atomic<FuncObj*>) == sizeof(FuncObj*));   // (the field itself, which a moving collector rewrites)
    for (FuncSlot* s = function_slots.load(std::memory_order_acquire); s != nullptr; s = s->next)
        t.edge(*reinterpret_cast<FuncObj* const*>(&s->value));
}
#if defined(SNAKEHEAD_THREADS)
[[maybe_unused]] const bool functions_rooted = (snakehead::add_module_roots(&trace_functions, nullptr), true);
#else
[[maybe_unused]] const bool functions_rooted = (snakehead::add_root_tracer(&trace_functions, nullptr), true);
#endif
}  // namespace

// The members dynamic code has for typed modules' Enums, by position (any.hpp, enum_twin_): the names'
// numbers are given as they are met, the members as the module that has them runs its top
namespace {
struct EnumTwin {
    std::string name;
    Object* members = nullptr;   // a list[Any]
};
snakehead::os::mutex enum_lock;
std::deque<EnumTwin> enum_table;
void trace_enums(Tracer& t, void*) noexcept
{
    for (const EnumTwin& e : enum_table)
        if (e.members != nullptr)
            t.edge(e.members);
}
[[maybe_unused]] const bool enums_rooted = (snakehead::add_root_tracer(&trace_enums, nullptr), true);
}  // namespace

int enum_twin(const char* name)
{
    const std::lock_guard<snakehead::os::mutex> hold(enum_lock);
    for (std::size_t i = 0; i < enum_table.size(); i++)
        if (enum_table[i].name == name)
            return static_cast<int>(i);
    enum_table.push_back(EnumTwin{name});
    return static_cast<int>(enum_table.size() - 1);
}

void enum_members_given(int twin, Object* members) { enum_table[static_cast<std::size_t>(twin)].members = members; }

Any enum_member(int twin, int position)
{
    Object* o = enum_table[static_cast<std::size_t>(twin)].members;
    return o == nullptr ? Any() : list<Any>::of_object(static_cast<ListObject<Any>*>(o))[Int(position)];
}

int enum_position(int twin, const Any& a)
{
    Object* o = enum_table[static_cast<std::size_t>(twin)].members;
    if (o == nullptr || a.kind() != Kind::Class)
        return -1;
    const list<Any> all = list<Any>::of_object(static_cast<ListObject<Any>*>(o));
    if (a.type() != all[Int(0)].type())
        return -1;
    const Field* place = find_field(a, "_sort_order_");   // (stdlib/_enum.py: its position)
    const Int at = place == nullptr ? Int(-1) : int_val(field_get(place, a.object()));
    return at >= Int(0) && at < all.size() && all[at].object() == a.object() ? static_cast<int>(at.value()) : -1;
}

// (no collection happens in it: `made` needs no root until the slot is listed)
FuncObj* keep_function(FuncSlot& slot, FuncObj* made)
{
    FuncObj* there = nullptr;
    if (!slot.value.compare_exchange_strong(there, stored_global(made), std::memory_order_acq_rel))
        return there;
    slot.next = function_slots.load(std::memory_order_relaxed);
    while (!function_slots.compare_exchange_weak(slot.next, &slot, std::memory_order_acq_rel)) {
    }
    return made;
}

// snakehead::structs::number of an object; what its method raises is left pending, as typed code tests it
Any struct_number(const Any& x, std::int64_t kind)
{
    if (kind == 3)
        return of_str(str(type_name(x)));
    if (kind == 2)
        return Any::of_bool(truth_value(x));
    if (Any r; kind == 1 && dunder(x, "__float__"_site, nullptr, 0, r)) {
        if (!raised() && r.kind() != Kind::Float)
            return type_error(std::string(tp_name(x)) + ".__float__ returned non-float (type " + tp_name(r) + ")"), Any();
        return r;
    }
    return indexed(x);
}
#if defined(SNAKEHEAD_MCU)
// (set by dynamic code's first operation, or a class of its: a static initializer's would link the
// whole of this file, 77 KB, into every program)
static void hook_dynamic()
{
    set_dynamic_repr(repr_dynamic);
    snakehead::structs::number_of_object = &struct_number;
}
#else
[[maybe_unused]] const bool struct_numbers = (snakehead::structs::number_of_object = &struct_number) != nullptr;
static void hook_dynamic() { set_dynamic_repr(repr_dynamic); }
#endif

// (dyn_extras_hook)
static Any attributes_held(const Object* o, const str* name, bool* found)
{
    const Any v = Any::of_object(descriptor_of(o), const_cast<Object*>(o));
    if (name != nullptr) {
        const ClassMember c = find_member(v, name->view());
        *found = c.attr != nullptr && c.attr->set != &property_set;
        return *found ? c.attr->get(v.object()) : Any();
    }
    const Any* slot = extras_of(v);
    return slot == nullptr ? Any() : load(*slot);
}

bool register_class(const ClassTable* t)
{
    dyn_extras_hook.store(attributes_held, std::memory_order_release);
    if ((nclass_tables + 1) * 2 > class_table_slots) {
        const ClassTable** const old = class_tables;
        const std::size_t n = class_table_slots;
        class_table_slots = n == 0 ? 16 : n * 2;
        class_tables = static_cast<const ClassTable**>(std::calloc(class_table_slots, sizeof(const ClassTable*)));
        if (class_tables == nullptr)
            fatal(Fatal::memory, "no memory for the classes of dynamic code");
        for (std::size_t i = 0; i < n; i++)
            if (old[i] != nullptr)
                class_table_slot(old[i]->type) = old[i];
        std::free(old);
    }
    class_table_slot(t->type) = t;
    nclass_tables++;
    hook_dynamic();   // print() of a list holding its objects
    return true;
}

const Kinds* left_of(const Any& a)
{
    if (a.type() == list_desc())
        if (const auto& items = static_cast<const ListObject<Any>*>(a.object())->items; !items.gone())
            return items.left();
    const FieldList* const f = typed_now(a);
    return f == nullptr ? nullptr : f->dynamic ? f->left.load(std::memory_order_relaxed) : f->kind->held != nullptr && f->kind->size(f->of) != 0 ? f->kind->held() : nullptr;
}
void held_others(const char* type)
{
    type_error(std::string("expected ") + type + ", got a list that held values of another type before (list(xs) gives a new list of those that are in it now)");
}
void refuse_field_list(std::string_view what)
{
    return refusal(std::string(what) + " of this list by dynamic code is not supported yet: typed code holds it, and its items are of a type "
                                          "that dynamic code does not make (change it in typed code, or assign a new list)");
}
namespace {
// The header's type of a list that is lent: a list's in all else
struct LentType : GcType {
    const std::string* text;   // (of lent_text)
    std::atomic<const Object*> typed;
    Given how;
    const GcType* plain;   // the type of the list while it is not lent
    LentType* next = nullptr;   // the next free one
};
snakehead::os::mutex lent_guard;
// a text that stays
const std::string* lent_text(std::string_view text)
{
    static auto& texts = *new std::deque<std::string>;   // (each stays where it is, after the program's end too: lists' headers and other threads have them)
    for (const std::string& t : texts)
        if (t == text)
            return &t;
    return &texts.emplace_back(text);
}
// The types of the lists that are lent for a call. One given back is used again and never freed: another
// thread, or the collector, may have read it from a shared list's header.
LentType* free_lent = nullptr;
LentType* new_lent(const GcType& plain, std::string_view text, const Object* typed, Given how)
{
    const std::lock_guard<snakehead::os::mutex> hold(lent_guard);
    const std::string* const t = lent_text(text);
    for (LentType** at = &free_lent; *at != nullptr; at = &(*at)->next)
        if ((*at)->plain == &plain && (*at)->text == t && (*at)->how == how) {   // (the words another thread may read stay)
            LentType* const again = *at;
            *at = again->next;
            again->typed = typed;
            return again;
        }
    auto* const made = new LentType{plain, t, typed, how, &plain};
    made->id = detail::lent_type;
    return made;
}
const LentType* lent(const Object* list)
{
    const GcType* const t = list->type;
    return t->id == detail::lent_type ? static_cast<const LentType*>(t) : nullptr;
}
void refuse_lent(const LentType* t)
{
    const std::string what = t->how == Given::Back ? "typed code changes a copy of this list, " + *t->text + ", at the moment"
                             : t->how == Given::Hold ? "typed code reads a copy of this list, " + *t->text + ", at the moment"
                                                     : "typed code holds a copy of this list, " + *t->text + ", which a change would not reach";
    refusal(what + " (give the variable that hint, or give typed code list(...) of it)");
}
// The type of the copies of lists of dynamic code, as typed code has them: one for each type of list
const CopyType* copy_type_of(const Object* list, const std::string& text)
{
    static snakehead::os::mutex guard;
    static auto& types = *new std::deque<CopyType>;   // (each stays where it is, as lent_text's)
    const std::lock_guard<snakehead::os::mutex> hold(guard);
    const GcType* const plain = list->type;
    for (const CopyType& t : types)
        if (t.plain == plain && t.text == text)
            return &t;
    types.push_back(CopyType{*plain, text, plain});
    types.back().id = detail::copy_type;
    return &types.back();
}
// the types of the lists that are kept, by their text: a program has a few
const LentType* kept_type(const GcType& plain, std::string_view text)
{
    static auto& types = *new std::vector<const LentType*>;   // (never destroyed, as lent_text's)
    {
        const std::lock_guard<snakehead::os::mutex> hold(lent_guard);
        for (const LentType* t : types)
            if (*t->text == text && t->plain == &plain)
                return t;
    }
    const LentType* const made = new_lent(plain, text, nullptr, Given::Keep);
    const std::lock_guard<snakehead::os::mutex> hold(lent_guard);
    types.push_back(made);
    return made;
}
}  // namespace
const GcType* plain_of_lent(const GcType* t) { return static_cast<const LentType*>(t)->plain; }
namespace {
struct Handed {
    const Object* list;
    int levels;
};
constexpr std::uint32_t most_handed = 4;   // (one more is a list like any other)
constinit thread_local Handed handed_lists[most_handed] = {};
constinit thread_local std::int64_t handed_at = 0;
constinit thread_local int handed_inside = -1;   // the levels left of the list whose items are converted, or -1
}  // namespace
void hand_list(const Object* list, int levels, std::int64_t at)
{
    std::uint32_t& n = snakehead::handed_now;
    if (handed_at != at)
        n = 0;
    if (n == most_handed)
        return;
    if (n == 0)
        handed_inside = -1;   // (a raise left it)
    handed_at = at;
    handed_lists[n++] = {list, levels};
}
int is_handed(const Object* list, std::int64_t at)
{
    if (handed_at != at)
        return 0;
    if (handed_inside > 0)
        return handed_inside;
    for (std::uint32_t i = 0; i < snakehead::handed_now; i++) {
        if (handed_lists[i].levels < 0)
            return -handed_lists[i].levels;
        if (handed_lists[i].list == list)
            return handed_lists[i].levels;
    }
    return 0;
}
int is_handed(const Any& a) { return is_handed(a.object(), ctx().level); }
HandedItems::HandedItems(int levels) : before(handed_inside)
{
    if (levels >= 0)
        handed_inside = levels;
}
HandedItems::~HandedItems() { handed_inside = before; }
bool holds_list(Any x, Int items)
{
    switch (items.value()) {
    case 1: return typed_list<Int>(x) != nullptr;
    case 2: return typed_list<double>(x) != nullptr;
    case 3: return typed_list<bool>(x) != nullptr;
    case 4: return typed_list<str>(x) != nullptr;
    default: return false;
    }
}
namespace {
template <class T, class Is, class To>
Any typed_list_by(const Any& x, const char* text, Is is, To to)
{
    const list<Any> from = unbox_list(x);
    for (const Any& v : from)
        if (!is(v))
            return x;
    list<T> made;
    for (const Any& v : from)
        made.append(to(v));
    const list<Any> l;
    FieldList* const f = field_for(l.object(), &list_kind<false, T>, text);
    (void)l.go(list<Any>(), f, made);
    return Any::of_object(&FieldList::descriptor, f);
}
}  // namespace
}  // namespace snakehead::dyn
namespace snakehead {
}  // namespace snakehead
namespace snakehead::dyn {
void set_went_ops();   // (below)
list<Any> own_items(const Any& a)
{
    if (a.type() == list_desc())
        return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
    const auto* const f = static_cast<const FieldList*>(a.object());
    return f->dynamic ? list<Any>::of_object(static_cast<ListObject<Any>*>(f->of)) : shared_list(a);
}
list<Any> shared_list(const Any& a)
{
    if (a.type() == list_desc() || static_cast<const FieldList*>(a.object())->dynamic)
        return own_items(a);
    set_went_ops();
    const list<Any> out;
    (void)out.stand_for(list<Any>(), a.object());
    return out;
}
bool become(const Any& a, const list<Any>& was, const Any& typed, Given how)
{
    set_went_ops();
    static_cast<FieldList*>(typed.object())->state.store(how == Given::Hold || how == Given::Back ? FieldList::hold_one : FieldList::kept, std::memory_order_relaxed);
    return may_become(a) && own_items(a).stand_for(was, typed.object());
}
bool loosen(const Any& a)
{
    FieldList* const f = typed_now(a);
    if (f == nullptr)
        return true;
    std::uint32_t was = 0;
    while (!f->state.compare_exchange_weak(was, FieldList::leaving, std::memory_order_acquire, std::memory_order_relaxed)) {
        if ((was & FieldList::leaving) != 0) {   // (another thread does it)
            for (int tries = 0; typed_now(a) == f; tries++)
                wait_a_little(tries);
            return true;
        }
        if (was >= FieldList::hold_one)   // (typed code holds it)
            return false;
        was = 0;   // (operations under way: short ones)
    }
    f->plain = FieldList::Other;
    const list<Any> items;
    Any x;
    for (std::size_t i = 0; f->kind->read(f->of, i, x); i++)   // (nobody else is at it)
        items.append(x);
    own_items(a).come_back(items, f->left.load(std::memory_order_relaxed));
    return true;
}
// An operation of dynamic code on the typed list f that a is now. One that no typed code holds is a list of Anys again once as many of them
// came as it has items: a loop over it is as fast as of any list then, and the conversion cost no more than they did
void touch(const Any& a)
{
    if (FieldList* const f = typed_now(a); f != nullptr && f->loose() && !detail::shared_now(f) && ++f->touched > f->kind->size(f->of)) [[unlikely]]
        (void)loosen(a);
}
static snakehead::os::mutex inside_guard;   // (FieldList::inside)
void held_with(const Any& a, const list<Any>& lists)
{
    FieldList* const f = typed_now(a);
    if (f == nullptr)
        return;
    for (;;) {   // (nothing is made while the lock is held)
        Object* was;
        {
            const std::lock_guard<snakehead::os::mutex> hold(inside_guard);
            was = f->inside;
        }
        const list<Any> all = lists.copy();
        if (was != nullptr)
            all.extend(list<Any>::of_object(static_cast<ListObject<Any>*>(was)));
        (void)stored(f, static_cast<const Object*>(all.object()));
        const std::lock_guard<snakehead::os::mutex> hold(inside_guard);
        if (f->inside == was) {
            f->inside = all.object();
            return;
        }
    }
}
bool held(const Any& a, Given how)
{
    FieldList* const f = typed_now(a);
    if (f == nullptr)
        return false;
    if (how == Given::Read || how == Given::Inside)
        return true;
    std::uint32_t was = f->state.load(std::memory_order_relaxed);
    do {
        if ((was & FieldList::leaving) != 0)
            return false;
        if ((was & FieldList::kept) != 0)
            return true;
    } while (!f->state.compare_exchange_weak(was, how == Given::Hold || how == Given::Back ? was + FieldList::hold_one : was | FieldList::kept, std::memory_order_acq_rel,
                                             std::memory_order_relaxed));
    if (!detail::shared_now(f))   // (of a shared one nobody asks: plain_is)
        f->plain = FieldList::Other, f->touched = 0;
    return true;
}
void release(const Any& a, const Object* typed)
{
    FieldList* const f = typed_now(a);
    if (f == nullptr || f->of != typed)
        return;
    std::uint32_t was = f->state.load(std::memory_order_relaxed);
    do
        if ((was & FieldList::kept) != 0 || was < FieldList::hold_one)
            return;
    while (!f->state.compare_exchange_weak(was, was - FieldList::hold_one, std::memory_order_acq_rel, std::memory_order_relaxed));
    if (was >= 2 * FieldList::hold_one)
        return;
    if (!detail::shared_now(f))
        f->plain = f->items_are;
    const Object* lists = nullptr;
    if (f->inside != nullptr) {
        const std::lock_guard<snakehead::os::mutex> hold(inside_guard);
        if (f->state.load(std::memory_order_relaxed) < FieldList::hold_one)   // (else another call has it again: at its end)
            lists = std::exchange(f->inside, nullptr);
    }
    if (f->kind->lists)   // (one of them may be one of Anys by the next operation)
        (void)loosen(a);
    if (lists != nullptr)
        for (const Any& x : list<Any>::of_object(static_cast<ListObject<Any>*>(const_cast<Object*>(lists))))
            if (const FieldList* const g = typed_now(x); g != nullptr)
                release(x, g->of);
}
constinit thread_local bool again_ = false, turned_ = false;
FieldList* field_for(Object* of, const ListKind* kind, const char* text)
{
    set_went_ops();
    FieldList* const f = make<FieldList>();
    f->of = stored_new(f, of);
    f->kind = kind;
    f->text = text;
    f->dynamic = true;
    f->state.store(0, std::memory_order_relaxed);
    f->items_are = kind == &list_kind<false, Int> ? FieldList::Ints : kind == &list_kind<false, double> ? FieldList::Floats
        : kind == &list_kind<false, str> ? FieldList::Strs : FieldList::Other;
    f->plain = f->items_are;
    return f;
}
bool may_become(const Any& a)
{
    return !is_lent(own_items(a).object()) || (check_change(own_items(a).object()), false);
}
bool other_items(const list<Any>& items, const ListKind* kind, const char* type)
{
    if (kind->just_one != nullptr)
        for (const Any& x : items)
            if (!kind->just_one(x)) {
                if (!raised())
                    other_found("a '" + (x.is_none() ? std::string("NoneType") : std::string(type_name(x))) + "'", type);
                return true;
            }
    return false;
}
void other_found(const std::string& found, const std::string& type)
{
    type_error("typed code keeps or changes this list as a " + type + ", and it holds " + found
               + " (typed code and dynamic code have one list then, in which no value is converted)");
}
Lends::~Lends()
{
    for (std::size_t i = 0; i < n_; i++) {
        const One& o = i < std::size(first_) ? first_[i] : more_[i - std::size(first_)];
        release(o.a, o.typed);
    }
}
void Lends::add(const Any& a, const Object* typed)
{
    if (!is_list(a))
        return;
    if (n_ < std::size(first_))
        first_[n_] = {a, typed};
    else
        more_.push_back({a, typed});
    n_++;
}
Object* typed_table_in(const Any& x)
{
    const TypedTable* const t = is_dict(x) || is_set(x) ? typed_of(x) : nullptr;
    return t != nullptr ? t->of : nullptr;
}
namespace {
// (each again where the list is one of Anys by then)
std::int64_t went_size(const Object* l) { return seq_size(Any::of_object(list_desc(), const_cast<Object*>(l))); }
bool went_item(const Object* l, std::int64_t at, Any& out)
{
    const Any a = Any::of_object(list_desc(), const_cast<Object*>(l));
    bool there = false;
    if (!typed_read(a, [&](const FieldList* f) {
            const std::int64_t i = at < 0 ? at + static_cast<std::int64_t>(f->kind->size(f->of)) : at;
            there = i >= 0 && f->kind->read(f->of, static_cast<std::size_t>(i), out);
        }))
        return own_items(a).find_shared(at, out);
    return there;
}
void went_copy(const Object* l, const list<Any>& out)
{
    out.extend(list_of(Any::of_object(list_desc(), const_cast<Object*>(l))));
}
void went_append(const Object* l, const Any& x)
{
    if (const Any a = Any::of_object(list_desc(), const_cast<Object*>(l)); !typed_append(a, x))
        own_items(a).append(x);
}
bool went_put(const Object* l, std::int64_t at, const Any& x)
{
    const Any a = Any::of_object(list_desc(), const_cast<Object*>(l));
    const std::int64_t n = seq_size(a), i = at < 0 ? at + n : at;
    if (i < 0 || i >= n)
        return false;
    return typed_store(a, i, x) || own_items(a).store_element(i, x);
}
bool went_take(const Object* l, std::int64_t at, Any* out)
{
    const Any a = Any::of_object(list_desc(), const_cast<Object*>(l));
    bool there = false;
    if (typed_pull(a, at, out, there))
        return there || raised();
    Any was;
    return own_items(a).take_at(at, out != nullptr ? *out : was);
}
bool went_splice(const Object* l, const Bound& lo, const Bound& hi, Int step, const list<Any>& xs, std::int64_t* given, std::int64_t* wanted)
{
    const Any a = Any::of_object(list_desc(), const_cast<Object*>(l));
    return typed_splice(a, lo, hi, step, xs) || own_items(a).replace_slice(lo, hi, step, xs, given, wanted);
}
void went_erase(const Object* l, const Bound& lo, const Bound& hi, Int step)
{
    if (const Any a = Any::of_object(list_desc(), const_cast<Object*>(l)); !typed_erase(a, lo, hi, step))
        own_items(a).erase_stepped(lo, hi, step);
}
bool went_exchange(const Object* l, const list<Any>& was, const list<Any>& now)
{
    const Any a = Any::of_object(list_desc(), const_cast<Object*>(l));
    bool same = true;
    if (typed_exchange(a, was, now, same))
        return same;
    return own_items(a).replace_slice_if([&](const auto& xs) { return static_cast<std::int64_t>(xs.size()) == was.size().value() && just_same_items(was, xs.begin()); }, nullptr, nullptr, 1, now);
}
constexpr WentOps ops_of_went{&went_size, &went_item, &went_copy, &went_append, &went_put, &went_take, &went_splice, &went_erase, &went_exchange};
}  // namespace
void set_went_ops() { went_ops.store(&ops_of_went, std::memory_order_release); }
Any typed_list_of(Any x, Int items)
{
    if (!is_own_list(x) || is_lent(x.object()))
        return x;
    switch (items.value()) {
    case 1: return typed_list_by<Int>(x, "list[int]", [](const Any& v) { return v.type() == &int_type; }, [](const Any& v) { return to_int(v); });
    case 2: return typed_list_by<double>(x, "list[float]", [](const Any& v) { return v.type() == &float_type; }, [](const Any& v) { return to_float(v); });
    case 3: return typed_list_by<bool>(x, "list[bool]", [](const Any& v) { return v.type() == &bool_type; }, [](const Any& v) { return to_bool(v); });
    case 4: return typed_list_by<str>(x, "list[str]", [](const Any& v) { return any_is_str(v); }, [](const Any& v) { return to_str(v); });
    default: return x;
    }
}
Any hand(Any x, Int levels)
{
    if (is_own_list(x))
        hand_list(x.object(), static_cast<int>(levels.value()), ctx().level);
    return x;
}
Any handed_over(Any r)
{
    snakehead::handed_now = 0;
    return r;
}
void check_same_list(const Object* list, const Object* typed)
{
    if (watching_lists)   // (the answer is list_behind's)
        return;
    const LentType* const t = lent(list);
    if (t != nullptr && t->how == Given::Keep && is_copy(typed) && static_cast<const CopyType*>(static_cast<const GcType*>(typed->type))->text == *t->text)
        refusal("`is` of a list of dynamic code and one that typed code made of such a list, " + *t->text
                   + ": they may be one list in CPython (give the variable that hint, or compare with ==)");
}
void refuse_copy(const Object* list)
{
    const std::string what = "typed code made this list, " + static_cast<const CopyType*>(static_cast<const GcType*>(list->type))->text
                             + ", of one of dynamic code, which a change would not reach";
    refusal(what + " (give the variable that hint, or give typed code list(...) of it)");
}
bool watching_lists = false;
#if defined(SNAKEHEAD_VM_LOADING)
namespace {
struct Kept {
    Object* list;
    Object* typed;
    std::size_t item;
    std::string was;   // the bytes of typed's items when it was made (of a long one, its ends)
    std::size_t size;
    bool told = false;   // (check_copies noted it)
};
constexpr std::size_t most_compared = 4096;
struct Pairs {
    std::vector<Kept> all;
    std::unordered_multimap<const Object*, std::size_t> of_list;
    std::unordered_map<const Object*, std::size_t> of_typed;
};
Pairs& kept_pairs()
{
    static Pairs p;
    static const bool rooted = (snakehead::add_root_tracer([](Tracer& t, void* data) noexcept {
        for (const Kept& k : static_cast<Pairs*>(data)->all) {
            t.edge(k.list);
            t.edge(k.typed);
        }
    }, &p), true);
    (void)rooted;
    return p;
}
std::string bytes_of(const Object* typed, std::size_t item, std::size_t* size)
{
    // (every list's items are one kind of vector: its first, and how many)
    const auto& items = static_cast<const ListObject<Any>*>(typed)->items;
    *size = items.size();
    const auto* const at = reinterpret_cast<const char*>(items.begin());
    const std::size_t n = *size * item;
    if (n <= most_compared)
        return std::string(at, n);
    return std::string(at, most_compared / 2) + std::string(at + n - most_compared / 2, most_compared / 2);
}
bool changed(const Kept& k)
{
    std::size_t size = 0;
    const std::string now = bytes_of(k.typed, k.item, &size);
    return size != k.size || now != k.was;
}
void keep_pair(Object* list, const Object* typed, std::size_t item)
{
    if (!watching_lists)
        return;
    Kept k{list, const_cast<Object*>(typed), item, {}, 0};
    k.was = bytes_of(typed, item, &k.size);
    Pairs& p = kept_pairs();
    p.of_list.emplace(list, p.all.size());
    p.of_typed.emplace(typed, p.all.size());
    p.all.push_back(std::move(k));
}
}  // namespace
void watch_lists() { watching_lists = true; }
void check_kept(const Object* list)
{
    if (!watching_lists)
        return;
    const Pairs& p = kept_pairs();
    const auto [from, to] = p.of_list.equal_range(list);
    for (auto i = from; i != to; ++i)
        if (changed(p.all[i->second]))
            return snakehead::loading::note_refused("typed code changed a copy of this list, " + *lent(list)->text
                                                    + ", so what the list holds here is old (read it from the typed code, or give that list(...) of it)");
}
// (after each test) A list that typed code has two copies of, one of them changed: what holds the other sees nothing of it
void check_copies()
{
    if (!watching_lists)
        return;
    Pairs& p = kept_pairs();
    for (Kept& k : p.all)
        if (!k.told && p.of_list.count(k.list) > 1 && changed(k)) {
            k.told = true;
            snakehead::loading::note_refused("typed code keeps this list, " + *lent(k.list)->text
                                             + ", in two places and changed it in one, which has a copy of its own (give the second what the first has, or list(...) of it)");
        }
}
const Object* list_behind(const Object* typed)
{
#if SNAKEHEAD_VM_BORDER
    if (border::hooks.behind != nullptr)
        typed = border::hooks.behind(typed);
#endif
    if (watching_lists)
        if (const auto i = kept_pairs().of_typed.find(typed); i != kept_pairs().of_typed.end())
            return kept_pairs().all[i->second].list;
    return typed;
}
void check_kept_in(const Any* args, std::size_t n)
{
    if (!watching_lists || kept_pairs().all.empty())
        return;
    // (the lists that are kept are looked at first: few operands hold one that is old)
    std::unordered_set<const Object*> old;
    for (const Kept& k : kept_pairs().all)
        if (changed(k))
            old.insert(k.list);
    if (old.empty())
        return;
    std::unordered_set<const Object*> seen;
    std::vector<Any> todo(args, args + n);
    while (!todo.empty()) {
        const Any a = todo.back();
        todo.pop_back();
        if (a.object() == nullptr || !seen.insert(a.object()).second)
            continue;
        if (old.contains(a.object()))
            return check_kept(a.object());
        if (is_own_list(a) || is_plain_tuple(a))
            for (const Any& x : list_of(a))
                todo.push_back(x);
        else if (is_dict(a))
            for (const Any& x : dict_list(a, 1))
                todo.push_back(x);
    }
}
#else
namespace {
void keep_pair(Object*, const Object*, std::size_t) {}
}  // namespace
void watch_lists() {}
void check_kept(const Object*) {}
void check_copies() {}
const Object* list_behind(const Object* typed) { return typed; }
void check_kept_in(const Any*, std::size_t) {}
#endif
// `is` of two values that are held as copies, a tuple's or a frozen dataclass's, which may be of one object in CPython: noted
void check_same_value([[maybe_unused]] const Any& a, [[maybe_unused]] const Any& b)
{
#if defined(SNAKEHEAD_VM_LOADING)
    if (a.object() == nullptr || b.object() == nullptr || a.type() != b.type())
        return;
    const bool value = a.object()->type->id == detail::value_type;
    if (value || (is_plain_tuple(a) && list_of(a).size() == list_of(b).size()))
        snakehead::loading::note_refused("`is` between two values '" + std::string(type_name(a)) + "', which typed code holds by value, so that they may be one object in CPython (compare them with ==)");
#endif
}
bool check_change(const Object* list)
{
    const LentType* const t = lent(list);
    if (t != nullptr)
        refuse_lent(t);
    return t == nullptr;
}
void lend_list(Object* list, const Object* typed, Given how, const char* type, bool same, std::size_t item)
{
    if (how == Given::Read)
        return;
    const LentType* const now = lent(list);
    const GcType& plain = now != nullptr ? *now->plain : *list->type;
    if (now != nullptr && now->how == Given::Back)
        return refusal(std::string("a list that typed code changes is given to it twice, as ") + type + " (give one of them list(...) of it)");
    if (how == Given::Refuse || (how == Given::Back && (now != nullptr || !same)))
        return refusal(std::string("typed code changes this list, which it takes as ") + type + ": it would change a copy (give the variable that hint, or give typed code list(...) of it)");
    // (one that threads share too: a change by another thread meanwhile is an error as this one's is)
    if (how == Given::Keep) {
        if (now == nullptr || now->how != Given::Keep)
            snakehead::gc::replace_type(list->type, kept_type(plain, type));
        if (auto* const copy = const_cast<Object*>(typed); !is_copy(copy))
            snakehead::gc::replace_type(copy->type, copy_type_of(copy, type));
        keep_pair(list, typed, item);
    } else if (now == nullptr)
        snakehead::gc::replace_type(list->type, new_lent(plain, type, typed, how));
}
bool take_back(Object* list, const Object* typed, const GcType* plain, bool* changed)
{
    const LentType* const now = lent(list);
    if (now == nullptr || now->typed != typed)
        return false;
    *changed = now->how == Given::Back;
    snakehead::gc::replace_type(list->type, plain);
    auto* const free = const_cast<LentType*>(now);
    const std::lock_guard<snakehead::os::mutex> hold(lent_guard);
    free->next = free_lent;
    free_lent = free;
    return true;
}
void lend(const Any& a, const Object* typed, Given how, const char* type, bool same, std::size_t item)
{
    if (const FieldList* const f = typed_now(a); f != nullptr) {   // (one of another type; the same: Lending)
        if (how != Given::Read && how != Given::Hold)   // (Inside: as what it is in)
            type_error(std::string("a ") + f->text + " given where typed code keeps or changes a " + type);
        return;
    }
    lend_list(own_items(a).object(), typed, how, type, same, item);
}
void give_back(const Any& a, const Any& typed)
{
    const FieldList* const f = typed_now(typed);
    if (!is_list(a) || f == nullptr)
        return;
    bool changed = false;
    if (!is_field_list(a))   // (a copy: Hold)
        (void)take_back(own_items(a).object(), f->of, &ListObject<Any>::gc_type, &changed);
    else
        release(a, f->of);
}
list<Any> items_given(const Any& a) { return list_of(a); }
bool item_from(const Any& x, Int& out) { return is_intlike(x) && (out = int_val(x), true); }
bool item_from(const Any& x, double& out) { return is_num(x) && (out = to_float(x), true); }
bool item_from(const Any& x, bool& out) { return x.kind() == Kind::Bool && (out = x.bool_value(), true); }
bool item_from(const Any& x, str& out) { return x.kind() == Kind::Str && (out = str_of(x), true); }
bool item_from(const Any& x, bytes& out) { return is_bytes(x) && (out = to_bytes(x), true); }
bool item_from(const Any& x, bytearray& out) { return is_bytearray(x) && (out = to_bytearray(x), true); }
bool changes_list(std::string_view name)
{
    for (const std::string_view m : {"append", "extend", "insert", "remove", "pop", "clear", "sort", "reverse"})
        if (name == m)
            return true;
    return false;
}

bool missing(const Any& a) { return a.type() == &missing_desc; }
int read_variant(const Any* a, Any* given, int n, std::string_view read, std::string_view forms)
{
    const std::size_t width = static_cast<std::size_t>(n), defs = forms.size() / width;
    bool out[16] = {};
    for (std::size_t i = 0; i < width; i++) {
        const Any& x = given[i] = a[i];
        if (read[i] == '.')
            continue;
        const auto some = [&](char form) {
            for (std::size_t d = 0; d < defs; d++)
                if (forms[d * width + i] == form)
                    return true;
            return false;
        };
        char takes = 'l';
        if (missing(x) || x.is_none() || is_list(x))
            ;
        else if (is_any_tuple(x) && some('t'))
            takes = 't';
        else if (read[i] == 'I' || x.kind() == Kind::Str || is_range(x)) {   // (a Sequence is no set)
            const Any it = iterator_of(x);
            if (raised())
                return 0;
            if (read[i] == 'I' && some('i') && it.same_bits(x) && it.type() == x.type())
                takes = 'i';
            else {
                given[i] = box(values_of(it));
                if (raised())
                    return 0;
            }
        }
        for (std::size_t d = 0; d < defs; d++)
            out[d] = out[d] || forms[d * width + i] != takes;
    }
    for (std::size_t d = 0; d < defs; d++)
        if (!out[d])
            return static_cast<int>(d);
    return 0;
}

Iterator<Any>* iterate(const Any& it)
{
    if (!is_iter(it))   // an exception pending from making it
        return iter_list(list<Any>());
    return dyn_iter(it);
}

list<Int> range_list(Int from, Int to, std::int64_t step)
{
    if (!from.is_small() || !to.is_small() || range_count(from.value(), to.value(), step) > 0x200000000000000) [[unlikely]] {   // (2 ** 60 bytes, 8 an item)
        Int count;
        if (!floordiv(to - from + (step > 0 ? Int(step) - Int(1) : Int(step) + Int(1)), Int(step), count))
            return list<Int>();
        if (count > Int(INT64_MAX))
            return raise_text<OverflowError>("Python int too large to convert to C ssize_t", 44), list<Int>();
        if (count > Int(0x200000000000000))
            return snakehead::raise(exception_with<MemoryError>()), list<Int>();
    }
    return snakehead::range_list(from, to, step);
}

// What a loop over pairs is at (loop_pairs): the two lists or tuples, read from a place on, and the pair that it lends
struct PairView : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    PairSource a, b;
    Any pair;
    std::int64_t at = 0, size = 0, a_from = 0, b_from = 0;   // (size: of the slices, those of the two that are)
    bool a_live = false, b_live = false;   // no slice: the list as it is at each step
    bool views = true;   // slices of the program's own lists, not copies
    void trace_fields(Tracer& t) const
    {
        for (const PairSource* const s : {&a, &b}) {
            trace(t, s->any);
            t.edge(s->of);
        }
        trace(t, pair);
    }
};
const GcType PairView::gc_type = heap_type<PairView>();
const Descriptor PairView::descriptor = detail::runtime_descriptor<PairView>("pairs");
// one that no loop has now, for the next, and the one of the loop that gave its pair last
constinit thread_local PairView* spare_view = nullptr;
constinit thread_local PairView* lending_view = nullptr;
[[maybe_unused]] const bool spare_rooted = (add_root_tracer([](Tracer& t, void*) noexcept {
    t.edge(spare_view);
    t.edge(lending_view);
}, nullptr), true);
const Any& view_item(const Any& s, std::int64_t i) { return static_cast<const ListObject<Any>*>(s.object_unchecked())->items.begin()[i]; }
// ... of one of its two lists, which typed code's may be too
Any viewed(const PairSource& s, std::int64_t i)
{
    Any x;
    if (bool there = false; s.of == nullptr) {
        if (typed_item(s.any, i, x, there)) [[unlikely]]   // (typed code was given it meanwhile)
            return x;
        return view_item(s.any, i);
    }
    (void)s.kind->read(s.of, static_cast<std::size_t>(i), x);
    return x;
}
std::int64_t viewed_size(const PairSource& s)
{
    if (std::int64_t n = 0; s.of == nullptr && typed_size(s.any, n)) [[unlikely]]
        return n;
    return static_cast<std::int64_t>(s.of == nullptr ? static_cast<const ListObject<Any>*>(s.any.object_unchecked())->items.size() : s.kind->size(s.of));
}
void see(PairView* v, PairSource& at, const PairSource& s)
{
    at.any = stored(v, s.any);
    at.of = stored(v, s.of);
    at.kind = s.kind;
}
// a typed list as an Any
Any seen_any(const PairSource& s)
{
    if (s.of == nullptr)
        return s.any;
    FieldList* const f = make<FieldList>();
    f->of = stored_new(f, s.of);
    f->kind = s.kind;
    f->text = "list";
    return Any::of_object(&FieldList::descriptor, f);
}

// Before code of the program's runs in such a loop, which may change its lists or keep the key: the key a pair of its own, and copies
Any before_own_code(const Any& key)
{
    PairView* const v = lending_view;
    if (v == nullptr || key.type() != &tuple_type || key.object_unchecked() != v->pair.object_unchecked()) [[likely]]
        return key;
    if (v->views) {
        const auto part = [&](const PairSource& s, std::int64_t from) {
            const Bound lo{Int(from)}, hi{Int(from + v->size)};
            return PairSource{s.of == nullptr ? list_any(list_of(s.any).slice(lo, hi, Int(1))) : s.kind->slice(s.of, lo, hi, Int(1))};
        };
        if (!v->a_live)
            see(v, v->a, part(v->a, v->a_from)), v->a_from = 0;
        if (!v->b_live)
            see(v, v->b, part(v->b, v->b_from)), v->b_from = 0;
        v->views = false;
    }
    return tuple_any(list<Any>{view_item(key, 0), view_item(key, 1)});
}
bool step_pair(PairView* v, Any& out)
{
    if (v->at >= v->size || (v->a_live && v->at >= viewed_size(v->a)) || (v->b_live && v->at >= viewed_size(v->b))) {
        v->a = v->b = PairSource{};
        auto& items = static_cast<ListObject<Any>*>(v->pair.object_unchecked())->items;
        items.in_place(0) = items.in_place(1) = Any();
        spare_view = v;
        lending_view = nullptr;
        return false;
    }
    if (v->views && quick_poll()) [[unlikely]] {   // (a host that is asked at each safe point: it may do anything)
        lending_view = v;
        (void)before_own_code(v->pair);
    }
    auto& items = static_cast<ListObject<Any>*>(v->pair.object_unchecked())->items;
    items.in_place(0) = stored(v->pair.object_unchecked(), viewed(v->a, v->a_from + v->at));
    items.in_place(1) = stored(v->pair.object_unchecked(), viewed(v->b, v->b_from + v->at));
    v->at++;
    lending_view = v;
    out = v->pair;
    return true;
}
const Descriptor* const pairs_type = &PairView::descriptor;
Any pairs_over(const PairSource& a, const PairSource& b, const PairBounds& bounds)
{
    const auto& [a_from, a_to, b_from, b_to] = bounds;
    const auto plain = [](const PairSource& s) {
        const Any& x = s.any;
        return x.type() == &tuple_type || ((s.of != nullptr || (is_own_list(x) && !is_lent(x.object_unchecked()))) && !watching_lists);
    };
    const auto bound = [](const Any& x) { return x.is_none() || two_small(x, x); };
    if (plain(a) && plain(b) && bound(a_from) && bound(a_to) && bound(b_from) && bound(b_to) && !quick_poll()) [[likely]] {
        const auto part = [](const PairSource& s, const Any& from, const Any& to, std::int64_t& at) {
            const std::int64_t n = viewed_size(s);
            const auto place = [n](const Any& x, std::int64_t none) {
                if (x.is_none())
                    return none;
                const std::int64_t i = x.int_value().value();
                return i < 0 ? std::max<std::int64_t>(i + n, 0) : std::min(i, n);
            };
            at = place(from, 0);
            return std::max<std::int64_t>(place(to, n) - at, 0);
        };
        PairView* v = std::exchange(spare_view, nullptr);
        if (v == nullptr) {
            v = make<PairView>();
            v->pair = stored_new(v, tuple_any(list<Any>{Any(), Any()}));
        }
        see(v, v->a, a);
        see(v, v->b, b);
        v->at = 0;
        v->views = true;
        v->a_live = a_from.is_none() && a_to.is_none();
        v->b_live = b_from.is_none() && b_to.is_none();
        const std::int64_t n = part(a, a_from, a_to, v->a_from), m = part(b, b_from, b_to, v->b_from);
        v->size = std::min(v->a_live ? INT64_MAX : n, v->b_live ? INT64_MAX : m);
        return Any::of_object(&PairView::descriptor, v);
    }
    // (as written: each slice, zip() and its iterator)
    Context& c = ctx();
    shadow::Roots<Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    const Any second = seen_any(b);
    shadow::root<1>(roots, second);
    const Any first = seen_any(a);
    shadow::root<0>(roots, first);
    const Any x = a_from.is_none() && a_to.is_none() ? first : getslice(first, a_from, a_to, Any());
    if (raised())
        return Any();
    shadow::root<0>(roots, x);
    const Any y = b_from.is_none() && b_to.is_none() ? second : getslice(second, b_from, b_to, Any());
    if (raised())
        return Any();
    shadow::root<1>(roots, y);
    const Any z = zip_of(x, y);
    return raised() ? Any() : z;   // (an iterator)
}
// An Any of a typed list (a field's, typed_list_of's) that is a list of Anys by now: that one in its place
bool to_loosened(Any& a)
{
    if (a.type() != &FieldList::descriptor || static_cast<const FieldList*>(a.object_unchecked())->now()) [[likely]]
        return false;
    a = list_any(own_items(a));
    return true;
}
Loop loop_other(Any v)
{
    (void)to_loosened(v);
    Loop l;
    if ((is_own_list(v) && !is_lent(v.object_unchecked())) || is_plain_tuple(v)) {
        l.of_ = Loop::Of::sequence;
    } else if (FieldList* const f = typed_now(v); f != nullptr) {
        if (f->loose() && v.type() == list_desc() && !detail::shared_now(f) && loosen(v)) {   // (the loop costs more than that)
            l.of_ = Loop::Of::sequence;
        } else {
            l.of_ = Loop::Of::typed;
            v = Any::of_object(&FieldList::descriptor, f);
        }
    } else if (SetObj* const s = is_set(v) ? set_write(v) : nullptr; s != nullptr && set_len(s) != 0) {
        // (one of dynamic code's own; an empty one's size is asked at each step, as typed code may take it: TableIter)
        l.of_ = Loop::Of::set;
        l.size_ = set_len(s);
    } else if (is_range(v) && range_len(range_obj(v)) <= INT64_MAX) {
        l.of_ = Loop::Of::range;
        l.size_ = static_cast<std::int64_t>(range_len(range_obj(v)));
    } else {
        v = run(Op::Iter, "", {v});
        if (raised())
            return l;
        l.of_ = Loop::Of::iterator;
    }
    l.over_ = v;
    return l;
}
Loop loop_apart(Any v)
{
    Loop l = loop(v);
    if (l.of_ == Loop::Of::iterator && l.over_.type() == &TableIter::descriptor)
        if (const auto* const it = static_cast<TableIter*>(dyn_iter(l.over_)); it->mode == 2) {
            l.of_ = Loop::Of::items;
            l.pair_ = tuple_any(list<Any>{Any(), Any()});
        }
    return l;
}
Any Loop::typed_next()
{
    const auto* const f = static_cast<const FieldList*>(over_.object_unchecked());
    std::int64_t n = 0;
    return plain_length(f, n) && at_ < n ? plain_part(f, at_++) : Any();
}
bool Loop::step(Any& out)
{
    if (of_ == Of::typed) {   // (read as it is now; it may be a list of Anys by now)
        if (bool there = false; !typed_item(over_, at_, out, there)) {
            const std::optional<Any> v = own_items(over_).at_now(at_);
            if (!v)
                return false;
            out = *v;
        } else if (!there) {
            return false;
        }
        at_++;
        return true;
    }
    if (of_ == Of::items)
        return static_cast<TableIter*>(dyn_iter(over_))->next_into(out, &pair_);
    if (of_ == Of::iterator)
        return dyn_iter(over_)->next(out);
    if (of_ == Of::pairs)
        return step_pair(static_cast<PairView*>(over_.object_unchecked()), out);
    if (of_ == Of::range) {
        if (at_ < size_) [[likely]] {
            const RangeObj* const r = range_obj(over_);
            // (in uint64_t: at_ * step may be past the 63 bits that the value fits)
            out = Any::of_int(static_cast<std::int64_t>(static_cast<std::uint64_t>(r->start) + static_cast<std::uint64_t>(at_) * static_cast<std::uint64_t>(r->step)));
            at_++;
            return true;
        }
    } else if (of_ == Of::sequence) {   // (SeqIter::next)
        if (const std::optional<Any> v = list<Any>::of_object(static_cast<ListObject<Any>*>(over_.object())).at_now(at_)) {
            out = *v;
            at_++;
            return true;
        }
        if (over_.type() == list_desc() && is_lent(over_.object()))
            check_kept(over_.object());
    } else if (of_ == Of::set) {
        SetObj* s = set_write(over_);
        if (s == nullptr) {   // (typed code took it since: walked on from the same slot, as typed_iter_next does)
            const TypedTable* const t = typed_of(over_);
            const TableKind& kind = *t->kind;
            {
                const LockedRead hold(over_.object());
                if (size_ != kind.size(t->of)) {
                    size_ = -1;
                } else {
                    const std::int64_t n = kind.places(t->of);
                    Any key;
                    while (at_ < n && !kind.entry(t->of, at_, &key, nullptr))
                        at_++;
                    if (at_++ < n)
                        return out = key, true;
                }
            }
            if (size_ == -1)
                return size_changed(true), false;
            of_ = Of::nothing;
            return false;
        }
        TableStep found = TableStep::ended;
        {
            const LockedRead hold(s);
            if (s->gone_to() == nullptr)
                found = set_step(s, size_, at_, out);
            else
                s = nullptr;
        }
        if (s == nullptr)   // (typed code took it since it was asked)
            return step(out);
        if (found == TableStep::found)
            return true;
        if (found == TableStep::size_changed)
            return size_changed(true), false;
    }
    of_ = Of::nothing;   // (ended: a list appended to stays ended)
    return false;
}

void not_supported(const char* what) { return not_yet(what); }

bool repr_dynamic(std::string& out, const Any& a)
{
    if (a.type() != &DictObject<AnyKey, Any>::descriptor && a.type() != &TypedTable::descriptor && !is_set(a) && view_kind(a) < 0 && !is_range(a) && !is_bound(a) && !is_native_bound(a) && !is_func(a)
        && !has_table(a))
        return false;
    // (an object without a __repr__: object's, which the caller writes)
    if (has_table(a) && find_member(a, "__repr__").method == nullptr && generated_by(a, "__repr__", data_repr) == nullptr)
        return false;
    repr_into(out, a);
    return true;
}

namespace {
bool str_dict(const Any& a, dict<str, Any>& out)
{
    if (own_dict(a))
        return take_strs(a, true, &out);
    if (const auto strs = successor_of(a) != nullptr ? strs_of(a) : std::nullopt) {
        out = *strs;
        return true;
    }
    return false;
}
}  // namespace

// dyn_pairs_hook: with no `pair`, only what the value is
static char pairs_of(const Any& a, DynPair pair, void* data)
{
    if (is_set(a))
        return 's';
    for (const Descriptor* d = a.object() == nullptr || known(a) ? nullptr : a.type(); d != nullptr; d = d->base)
        if (d->module != nullptr && std::strcmp(d->module, "_enum") == 0) {   // (stdlib/_enum.py)
            if (pair != nullptr)
                if (Any name; object_getattr(a, "_name_", name) && !raised())
                    pair(data, of_str(str(std::string(type_name(a)))), name);
            return 'e';
        }
    if (!is_dict(a) || a.type() == &DictObject<str, Any>::descriptor)   // (that one is the caller's)
        return 0;
    if (pair != nullptr) {
        const list<Any> held = dict_list(a, 2);   // (a value's __repr__ may change the dict)
        for (const Any& kv : held) {
            if (raised())
                break;
            const Any k = list_of(kv)[Int(0)];
            if (k.kind() != Kind::Str) {
                raise_built(FaultKind::TypeError, [&] { return std::string("log: a dict's keys must be strs, not ") + tp_name(k); });
                break;
            }
            pair(data, k, list_of(kv)[Int(1)]);
        }
    }
    return 'd';
}

// a is b (dynamic.hpp's is_same, for what is no object of a class)
bool is_same_other(const Any& a, const Any& b)
{
    if (is_native_bound(a) && is_native_bound(b) && native_bound(a)->self.kind() == Kind::Type)   // (C.m, a value of its own at each read)
        return equal(a, b);
    // (numbers by their value, as in PyPy: a float by its bits, and there is one nan, as there is one empty tuple)
    const auto same_value = [&] {
        if (a.kind() != Kind::Float)
            return a.kind() == Kind::None || equal(a, b);
        const double x = a.float_value(), y = b.float_value();
        return std::bit_cast<std::uint64_t>(x) == std::bit_cast<std::uint64_t>(y) || (std::isnan(x) && std::isnan(y));
    };
    const auto empty = [](const Any& v) { return is_plain_tuple(v) && list<Any>::of_object(static_cast<ListObject<Any>*>(v.object())).size() == 0; };
    const Kind kind = a.kind();   // (a dict's and a set's descriptor is that of the form it had)
    const bool same = ((kind == Kind::Dict || kind == Kind::Set || kind == Kind::List) && b.kind() == kind ? identity(a) == identity(b)
                       : a.type() == b.type() && (a.object() != nullptr || b.object() != nullptr ? identity(a) == identity(b) : same_value()))
                      || (empty(a) && empty(b));
    if (!same && watching_lists) [[unlikely]] {
        if (is_list(a) && is_list(b))
            return identity(a) == identity(b);
        check_same_value(a, b);
    }
    if (!same && is_list(a) && is_list(b)) [[unlikely]] {
        const FieldList* const f = typed_now(a);
        const FieldList* const g = typed_now(b);
        if (f != nullptr && g == nullptr)
            check_same_list(own_items(b).object(), f->of);
        else if (f == nullptr && g != nullptr)
            check_same_list(own_items(a).object(), g->of);
    }
    return same;
}

// What the rest of the runtime asks of dynamic code's values: their text, a dict's entries, whether one is an Enum's member. Whichever
// operation is a program's first says it, and all of it: a part alone would keep the others from doing so.
static void hook_values()
{
    hook_dynamic();
    if (dyn_dict_hook.load(std::memory_order_relaxed) == nullptr) [[unlikely]] {
        dyn_pairs_hook.store(pairs_of, std::memory_order_relaxed);
        dyn_dict_hook.store(str_dict, std::memory_order_relaxed);
    }
}

Any eval(Op op, std::string_view name, std::initializer_list<Any> args)
{
    const Any* x = args.begin();
    const std::size_t n = args.size();
    hook_values();   // an exception's args may hold the values made here
    Any r;
    switch (op) {
    case Op::Add: case Op::Sub: case Op::Mul: case Op::MatMul: case Op::TrueDiv: case Op::FloorDiv:
    case Op::Mod: case Op::Pow: case Op::LShift: case Op::RShift: case Op::And: case Op::Or: case Op::Xor:
        return arithmetic(op, x[0], x[1], false);
    case Op::IAdd: case Op::ISub: case Op::IMul: case Op::IMatMul: case Op::ITrueDiv: case Op::IFloorDiv:
    case Op::IMod: case Op::IPow: case Op::ILShift: case Op::IRShift: case Op::IAnd: case Op::IOr: case Op::IXor:
        return inplace(static_cast<Op>(static_cast<int>(op) - static_cast<int>(Op::IAdd)), x[0], x[1]);
    case Op::Is: case Op::IsNot:
        return Any::of_bool(is_same_other(x[0], x[1]) == (op == Op::Is));
    case Op::Eq: case Op::Ne: {
        bool same = false;
        if (is_set(x[0]) && is_set(x[1]) && x[0].object() == x[1].object())   // s == s looks its elements up, as set_richcompare
            return Any::of_bool(set_issubset(set_read(x[0]), x[1]) == (op == Op::Eq));
        if (compare(op, x[0], x[1], same))
            return Any::of_bool(same);
        if (is_tuple(x[0]) && is_tuple(x[1]) && !defines(x[0], "__eq__"_site) && !defines(x[1], "__eq__"_site))
            return Any::of_bool(equal(x[0], x[1]) == (op == Op::Eq));
        if (has_table(x[0]) || has_table(x[1])) {
            if (!compare_dunder_call(op, x[0], x[1], same))   // all declined: by identity
                same = (x[0].type() == x[1].type() && identity(x[0]) == identity(x[1])) == (op == Op::Eq);
            return Any::of_bool(same);
        }
        return Any::of_bool(equal(x[0], x[1]) == (op == Op::Eq));
    }
    case Op::Lt: case Op::Le: case Op::Gt: case Op::Ge:
        return Any::of_bool(order(op, x[0], x[1]));
    case Op::Contains: case Op::NotContains:
        return Any::of_bool(contains_any(x[1], x[0]) == (op == Op::Contains));
    case Op::Neg: case Op::Pos: case Op::Invert: case Op::Abs: {
        if (unary(op, x[0], r))
            return r;
        static constinit const Site names[] = {"__neg__", "__pos__", "__invert__", "__abs__"};
        if (dunder(x[0], names[static_cast<int>(op) - static_cast<int>(Op::Neg)], nullptr, 0, r))
            return r;
        return unary_error(op, x[0]), Any();
    }
    case Op::Truth: return Any::of_bool(truth_value(x[0]));
    case Op::Len: return Any::of_int(length(x[0]));
    case Op::Str: return of_str(str(std::string_view(text(x[0], true))));
    case Op::Repr: return of_str(str(std::string_view(text(x[0], false))));
    case Op::Int:
        if (unary(op, x[0], r))
            return r;
        if (dunder(x[0], "__int__"_site, nullptr, 0, r)) {
            if (!raised() && !is_intlike(r))
                return type_error(std::string("__int__ returned non-int (type ") + tp_name(r) + ")"), Any();
            return r;
        }
        if (has_method(x[0], "__index__"_site))
            return indexed(x[0]);
        if (plain_value(x[0], r))
            return eval(op, name, {r});
        return type_error(std::string("int() argument must be a string, a bytes-like object or a real number, not '") + tp_name(x[0]) + "'"), Any();
    case Op::Float:
        if (unary(op, x[0], r))
            return r;
        if (dunder(x[0], "__float__"_site, nullptr, 0, r)) {
            if (!raised() && r.kind() != Kind::Float)
                return type_error(std::string(tp_name(x[0])) + ".__float__ returned non-float (type " + tp_name(r) + ")"), Any();
            return r;
        }
        if (has_method(x[0], "__index__"_site)) {
            const Any whole = indexed(x[0]);
            return raised() ? Any() : Any::of_float(float_of(whole));
        }
        if (plain_value(x[0], r))
            return eval(op, name, {r});
        return type_error(std::string("float() argument must be a string or a real number, not '") + tp_name(x[0]) + "'"), Any();
    case Op::Format:
        if (format(x[0], name, r))
            return r;
        if (const Any spec = of_str(str(name)); dunder(x[0], "__format__"_site, &spec, 1, r))
            return r;
        if (name.empty())
            return of_str(str(std::string_view(text(x[0], true))));
        return type_error(std::string("unsupported format string passed to ") + tp_name(x[0]) + ".__format__"), Any();
    case Op::GetItem:
        if (Any members; enum_members(x[0], members))
            return eval(Op::GetItem, "", {members, x[1]});
        if (is_array(x[0]))
            return array_getitem(x[0], x[1], array_host);
        if (takes_slice(x[0], x[1]) && dunder(x[1], "_snk_get"_site, x, 1, r))
            return r;
        if (x[0].kind() == Kind::Str || is_bytes_like(x[0])) {
            const Any at = indexed(x[1]);
            if (raised() || getitem(x[0], is_intlike(at) ? at : x[1], r))   // (an error names what was given)
                return r;
        } else if (getitem(x[0], x[1], r)) {
            return r;
        }
        if (is_seq(x[0])) {
            const std::int64_t at_typed = is_field_list(x[0]) ? index_in(x[1], seq_size(x[0]), "list") : -1;   // (an __index__ may end that)
            if (raised())
                return Any();
            if (bool there = false; at_typed >= 0 && typed_item(x[0], at_typed, r, there)) {
                if (!there)
                    raise_kind(FaultKind::IndexError, "list index out of range");
                return r;
            }
            const list<Any> l = list_of(x[0]);
            const std::int64_t at = index_in(x[1], l.size().value(), is_list(x[0]) ? "list" : "tuple");
            if (raised() || !l.item(Int(at), r))   // (an __index__ may have shortened it)
                return Any();
            return r;
        }
        if (is_dict(x[0])) {
            const std::optional<Any> v = dict_find(x[0], x[1]);
            if (raised())
                return Any();
            if (!v)
                return key_error(x[1]), Any();
            return *v;
        }
        if (is_range(x[0])) {
            const RangeObj* rg = range_obj(x[0]);
            const Any at = indexed(x[1]);
            if (raised())
                return Any();
            if (!is_intlike(at))
                return type_error(std::string("range indices must be integers or slices, not ") + tp_name(x[1])), Any();
            Int value;
            if (!range_item(int_val(at), rg->start, rg->step, range_len(rg), value))
                return raise_kind(FaultKind::IndexError, "range object index out of range"), Any();
            return Any::of_int(value);
        }
        if (dunder(x[0], "__getitem__"_site, x + 1, 1, r))
            return r;
        if (x[0].kind() == Kind::Type) {
            std::vector<Any> args{x[1]};
            if (is_tuple(x[1])) {
                args.clear();
                for (const Any& item : list_of(x[1]))
                    args.push_back(item);
            }
            if (const Descriptor* const t = type_subscript(x[0], args); t != nullptr || raised())
                return raised() ? Any() : Any::of_type(t);
        }
        return not_subscriptable(x[0]), Any();
    case Op::SetItem:
        if (takes_slice(x[0], x[1]))
            if (const Any given[2] = {x[0], x[2]}; dunder(x[1], "_snk_set"_site, given, 2, r))
                return Any();
        if (is_list(x[0])) {
            const std::int64_t size = seq_size(x[0]);
            const Any key = indexed(x[1]);
            if (raised())
                return Any();
            if (!is_intlike(key))
                return type_error(std::string("list indices must be integers or slices, not ") + tp_name(key)), Any();
            const std::int64_t at = index_sized(key, true), i = at < 0 ? at + size : at;
            if (raised())
                return Any();
            if (i < 0 || i >= size)
                return raise_kind(FaultKind::IndexError, "list assignment index out of range"), Any();
            if (!typed_store(x[0], i, x[2]))
                own_items(x[0]).set(Int(i), x[2]);
            return Any();
        }
        if (is_dict(x[0])) {
            dict_set(x[0], x[1], x[2]);
            return Any();
        }
        if (is_array(x[0]))
            return array_setitem(x[0], x[1], x[2], array_host), Any();
        if (is_bytes_like(x[0])) {
            bytes_setitem(x[0], x[1], x[2], bytes_host);
            return Any();
        }
        if (dunder(x[0], "__setitem__"_site, x + 1, 2, r))
            return Any();
        return no_item_assignment(x[0]), Any();
    case Op::GetSlice: {
        if (Any text; enum_prim(x[0], true, text))
            return eval(Op::GetSlice, "", {text, x[1], x[2], x[3]});   // (a StrEnum's member's is its str's)
        if (x[0].is_none())   // (before a bound is looked at)
            return not_subscriptable(x[0]), Any();
        // (what has no slices says so before its bounds are looked at)
        if (x[0].kind() != Kind::Str && !is_buffer(x[0]) && !is_list(x[0]) && !is_tuple(x[0]) && !is_range(x[0])) {
            if (!known(x[0]) && !is_dict(x[0]) && !is_set(x[0]) && !has_table(x[0]))
                return not_yet(std::string("a slice of a '") + type_name(x[0]) + "'"), Any();
            return no_slice(x[0], SliceUse::Get, is_dict(x[0]) || has_method(x[0], "__getitem__"_site)), Any();
        }
        const Int step = slice_step(x[3]);
        if (raised())
            return Any();
        Bound lo(nullptr), hi(nullptr);
        if (!slice_bounds(x[1], x[2], lo, hi))
            return Any();
        if (x[0].kind() == Kind::Str)
            return of_str(str_of(x[0]).slice(lo, hi, step));
        if (is_bytes_like(x[0]))
            return bytes_slice(x[0], lo, hi, step);
        if (is_array(x[0]))
            return array_slice(x[0], lo, hi, step);
        if (typed_read(x[0], [&](const FieldList* f) { r = f->kind->slice(f->of, lo, hi, step); }))
            return r;
        if (is_list(x[0]))
            return list_any(own_items(x[0]).slice(lo, hi, step));
        if (is_tuple(x[0]))
            return tuple_slice(x[0], list_of(x[0]).slice(lo, hi, step), step);
        return range_slice(range_obj(x[0]), lo, hi, step);
    }
    case Op::SetSlice: {
        if (is_bytearray(x[0]) || is_array(x[0])) {
            const Int by = slice_step(x[3]);
            if (raised())
                return Any();
            if (Bound lo(nullptr), hi(nullptr); slice_bounds(x[1], x[2], lo, hi))
                is_array(x[0]) ? array_setslice(x[0], lo, hi, by, x[4]) : bytes_setslice(x[0], lo, hi, by, x[4], bytes_host);
            return Any();
        }
        if (!is_list(x[0]))
            return no_slice(x[0], SliceUse::Set, is_dict(x[0]) || has_method(x[0], "__setitem__"_site)), Any();
        const Int step = slice_step(x[3]);
        if (raised())
            return Any();
        Bound lo(nullptr), hi(nullptr);
        if (!slice_bounds(x[1], x[2], lo, hi))
            return Any();
        const list<Any> given = is_seq(x[4]) ? list_of(x[4]).stable() : values_of(x[4], no_slice_items);   // (a list is read where it is)
        if (raised())   // (an __iter__ or a __next__: nothing is replaced)
            return Any();
        if (!typed_splice(x[0], lo, hi, step, given))
            own_items(x[0]).set_slice(lo, hi, step, given);
        return Any();
    }
    case Op::DelSlice: {
        if (is_bytearray(x[0]) || is_array(x[0])) {
            const Int by = slice_step(x[3]);
            if (raised())
                return Any();
            if (Bound lo(nullptr), hi(nullptr); slice_bounds(x[1], x[2], lo, hi))
                is_array(x[0]) ? array_delslice(x[0], lo, hi, by) : bytes_delslice(x[0], lo, hi, by);
            return Any();
        }
        if (!is_list(x[0]))
            return no_slice(x[0], SliceUse::Del, is_dict(x[0]) || has_method(x[0], "__delitem__"_site)), Any();
        const Int step = slice_step(x[3]);
        if (raised())
            return Any();
        Bound lo(nullptr), hi(nullptr);
        if (!slice_bounds(x[1], x[2], lo, hi))
            return Any();
        if (!typed_erase(x[0], lo, hi, step))
            own_items(x[0]).erase_slice(lo, hi, step);
        return Any();
    }
    case Op::DelItem:
        if (takes_slice(x[0], x[1]) && dunder(x[1], "_snk_del"_site, x, 1, r))
            return Any();
        if (is_list(x[0])) {
            const Any key = indexed(x[1]);
            if (raised())
                return Any();
            if (!is_intlike(key))
                return type_error(std::string("list indices must be integers or slices, not ") + tp_name(key)), Any();
            const std::int64_t size = seq_size(x[0]);
            const std::int64_t at = index_sized(key, true), i = at < 0 ? at + size : at;
            if (raised())
                return Any();
            if (i < 0 || i >= size)
                return raise_kind(FaultKind::IndexError, "list assignment index out of range"), Any();
            if (bool there = true; typed_pull(x[0], i, nullptr, there))
                return there || raised() ? void() : raise_kind(FaultKind::IndexError, "list assignment index out of range"), Any();
            own_items(x[0]).erase(Int(i));
            return Any();
        }
        if (is_dict(x[0])) {
            if (!dict_del(x[0], x[1]) && !raised())
                return key_error(x[1]), Any();
            return Any();
        }
        if (is_array(x[0]))
            return array_delitem(x[0], x[1], array_host), Any();
        if (is_bytes_like(x[0])) {
            bytes_delitem(x[0], x[1], bytes_host);
            return Any();
        }
        if (dunder(x[0], "__delitem__"_site, x + 1, 1, r))
            return Any();
        return type_error(quoted(x[0]) + " object " + no_item_deletion(tp_name(x[0]), is_int(x[1]) || any_is_bool(x[1]))), Any();
    case Op::AsList: case Op::BoxList: return list_any(values_of(x[0]));
    case Op::Iter: return make_iter(x[0]);
    case Op::Next: {
        if (has_method(x[0], "__next__"_site)) {
            (void)dunder(x[0], "__next__"_site, nullptr, 0, r);
            if (!raised())
                return r;
            if (n == 2 && raised_is<StopIteration>()) {
                take_raised();
                return x[1];
            }
            return Any();
        }
        if (!is_iter(x[0])) {
            if (known(x[0]) || is_seq(x[0]) || is_dict(x[0]) || is_set(x[0]) || has_table(x[0]))
                return type_error(quoted(x[0]) + " object is not an iterator"), Any();
            return not_yet(std::string("next() of a '") + type_name(x[0]) + "'"), Any();
        }
        if (next_of(x[0], r))
            return r;
        if (raised())
            return Any();
        if (n == 2)
            return x[1];
        raise(detail::stop_iteration(dyn_iter(x[0])->stop_args()));
        return Any();
    }
    case Op::Unpack: {
        const std::size_t star = name.find('*');
        return unpack(x[0], static_cast<std::int64_t>(std::stoll(std::string(name.substr(0, star)))),
                      star == std::string_view::npos ? -1 : static_cast<std::int64_t>(std::stoll(std::string(name.substr(star + 1)))));
    }
    case Op::CallMethod: {
        if (!spreads(name))
            return call_method(x[0], parse_spec(name, n - 1), x + 1, n - 1, false);   // (compiled code's own call)
        list<Any> all;
        const Any* given = nullptr;
        const Spec s = spread_args(name, x + 1, all, given);
        if (raised())
            return Any();
        return call_method(x[0], s, given, s.npos + s.nkw, false);
    }
    case Op::Builtin: {
        if (name == "pow" && (n == 2 || (n == 3 && x[2].is_none())))
            return arithmetic(Op::Pow, x[0], x[1], false);
        if (n != 0 && n <= 2 && name == "range" && two_small(x[0], x[n - 1]))
            return n == 1 ? new_range(0, x[0].int_value().value(), 1) : new_range(x[0].int_value().value(), x[1].int_value().value(), 1);
        if (!spreads(name))
            return builtin(parse_spec(name, n), x, n);
        list<Any> all;
        const Any* given = nullptr;
        const Spec s = spread_args(name, x, all, given);
        if (raised())
            return Any();
        return builtin(s, given, s.npos + s.nkw);
    }
    case Op::GetAttr:
        if (object_getattr(x[0], name, r))
            return r;
        if (x[0].kind() == Kind::Type)
            return note_absent(x[0], name), raise_built(FaultKind::AttributeError, [&] {
                return "type object '" + std::string(type_attr_name(x[0].type_value()).view()) + "' has no attribute '" + std::string(name) + "'";
            }), Any();
        if (is_range(x[0]) && (name == "start" || name == "stop" || name == "step"))
            if (Any out; number_attr(x[0], name, out))
                return out;
        if (is_bound(x[0]) && !name.starts_with("__"))
            return no_method_attribute(name), Any();
        if (has_table(x[0]) || known(x[0]) || is_seq(x[0]) || is_dict(x[0]) || is_set(x[0]) || is_range(x[0]) || (is_func(x[0]) && !name.starts_with("__")))
            return attribute_error(x[0], name), Any();
        if (lacks_attribute(x[0], name))
            return attribute_error(x[0], name), Any();
        return not_yet(std::string("an attribute of a '") + type_name(x[0]) + "'"), Any();
    case Op::SetAttr:
        if (object_setattr(x[0], name, x[1]))
            return Any();
#if defined(SNAKEHEAD_VM_BORDER)
        if (x[0].kind() == Kind::Type && border::hooks.set_of_class != nullptr && border::hooks.set_of_class(x[0].type_value(), name, x[1]))
            return Any();
#endif
        if (x[0].kind() == Kind::Type)   // a class's own variable (Dyn_tables, loaded); a base's stays
            if (const ClassTable* const t = table_of(x[0].type_value()); t != nullptr)
                for (std::uint16_t i = 0; i < t->nattrs; i++)
                    if (name == t->attrs[i].name && t->attrs[i].set != nullptr && t->attrs[i].set != &property_set)
                        return t->attrs[i].set(nullptr, x[1]), Any();
        if (x[0].kind() == Kind::Type)
            return refusal("setting the attribute '" + std::string(name) + "' of the class '" + std::string(type_attr_name(x[0].type_value()).view()) + "' is not supported by Snakehead yet"), Any();
        if (is_bound(x[0]))
            return raise_built(FaultKind::AttributeError, [&] {
                return "'method' object has no attribute '" + std::string(name) + "' and no __dict__ for setting new attributes";
            }), Any();
        if (has_table(x[0]) || is_func(x[0]))
            note_fixed(x[0], name);
        if (has_table(x[0]) || known(x[0]) || is_seq(x[0]) || is_dict(x[0]) || is_set(x[0]) || is_func(x[0]) || of_built_in_type(type_name(x[0])))
            return attribute_store_error(x[0], name), Any();
        return not_yet(std::string("an attribute of a '") + type_name(x[0]) + "'"), Any();
    case Op::Call: {
        if (!spreads(name))
            return call_spec(x[0], parse_spec(name, n - 1), x + 1, false);
        list<Any> all;
        const Any* given = nullptr;
        const Spec s = spread_args(name, x + 1, all, given);
        if (raised())
            return Any();
        return call_spec(x[0], s, given, false);
    }
    default: return not_yet(std::string("the dynamic operation ") + op_symbol(op)), Any();
    }
}

// A call (Call, CallMethod or Builtin) of any number of operands
Any eval_many(Op op, std::string_view name, const Any* x, std::size_t n)
{
    switch (op) {
    case Op::Call: return call_spec(x[0], parse_spec(name, n - 1), x + 1, false);
    case Op::CallMethod: return call_method(x[0], parse_spec(name, n - 1), x + 1, n - 1, false);
    case Op::Builtin: return builtin(parse_spec(name, n), x, n);
    default: return not_yet("an operation of so many operands"), Any();
    }
}

// -- the operations as compiled code calls them (dynamic.hpp) --

namespace {

// The end of an operation that may have run the program's code or allocated any amount: a safe
// point, its result in a root meanwhile. (An exception pending: the caller returns, and its own
// callers have theirs.)
Any settled(Any r)
{
#if !defined(SNAKEHEAD_GC_STRESS)
    if (!snakehead::gc::step_wanted()) [[likely]]
        return r;
#endif
    if (raised())
        return r;
    Context& c = ctx();
    shadow::Roots<Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, r);
    shadow::safe_point();
    return r;
}
void settle() { (void)settled(Any()); }

// A float, or an int that is one exactly
bool exact_double(const Any& a, double& out)
{
    if (a.type() == &float_type) {
        out = a.float_value();
        return true;
    }
    if (!(a.type() == &int_type && a.int_value().is_small()))
        return false;
    const std::int64_t v = a.int_value().value();
    out = static_cast<double>(v);
    return v >= -(std::int64_t{1} << 53) && v <= std::int64_t{1} << 53;
}

// (of a tuple, or of a list that no other thread may change)
const ListObject<Any>* items_in(const Any& a) { return static_cast<const ListObject<Any>*>(a.object_unchecked()); }
bool items_here(const Any& a)
{
    return a.type() == &tuple_type || (is_own_list(a) && !snakehead::detail::shared_now(a.object_unchecked()));
}

// Where o keeps the attributes set after __init__ (None before the first), or null
const Any* extras_at(const Answer* a, const Any& o)
{
    return a->extras < 0 ? nullptr : reinterpret_cast<const Any*>(reinterpret_cast<const char*>(o.object_unchecked()) + a->extras);
}
// the attribute of the name among them, or false (a value read, and no place: another thread may move that)
bool extra_at(const Answer* a, const Site& s, const Any& o, Any& out)
{
#if defined(SNAKEHEAD_VM_BORDER)
    if (a->asks) [[unlikely]]
        return border::hooks.get != nullptr && border::hooks.get(o, std::string_view(s.name, s.size), out);
#endif
    const Any* const slot = extras_at(a, o);
    if (slot == nullptr) [[likely]]
        return false;
    const Any x = load(*slot);
    if (x.is_none()) [[likely]]
        return false;
    out = dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(x.object_unchecked())).get(str::of_literal(s.name, s.size), unbound());
    return out.type() != &unbound_desc;
}

}  // namespace

constinit const Descriptor no_type{"<none>", nullptr, nullptr, nullptr, 0, Kind::Class, 0, 0};
constinit const Answer no_answer{&missing_desc, &missing_desc, &missing_desc, &missing_desc, 0, Answer::Nothing, false, false, false, 0, 0, -1, nullptr, nullptr, nullptr, nullptr, "", nullptr};

namespace {
// a op b by the one dunder method that binary_dunder_call asks: of two objects of one class, or of the one object beside a
// number; `in`: a op= b. False (nothing called) where the method takes its argument in another way, or there is none, and for
// an a with a method for a op= b.
bool by_method(Op op, const Any& a, const Any& b, bool in, Any& out)
{
    const bool left = a.type() == b.type() || is_num(b);
    if (!left && !is_num(a))
        return false;
    const Any &self = left ? a : b, &other = left ? b : a;
    const Answer* const m = answer_of(binary_sites[static_cast<int>(op)][left ? 0 : 1], self);
    if (m->what != Answer::IsMethod || !m->plain || m->nparams != 1)
        return false;
    if (in && left)
        if (const Answer* const own = answer_of(inplace_sites[static_cast<int>(op)], a); own->type != a.type() || own->what != Answer::Nothing)
            return false;
    // (the operands in roots: they are read again where the method declines them)
    Context& c = ctx();
    shadow::Roots<Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, a);
    shadow::root<1>(roots, b);
    Asking asking;
    out = m->call(self.object_unchecked(), &other);
    if (said_no(asking, out) || (raised() && operand_declined(self.type(), binary_sites[static_cast<int>(op)][left ? 0 : 1].name))) [[unlikely]]
        out = settled(arithmetic_declined(op, a, b, in));
    return true;
}
}  // namespace

int quick_same(Any a, Any b)
{
    if (a.type() == &StrObject::descriptor && b.type() == &StrObject::descriptor) [[likely]]
        return a.object_unchecked() == b.object_unchecked() || str_of(a).view() == str_of(b).view();
    const auto plain = [](const Any& x) {
        return x.is_none() || x.type() == &bool_type || x.type() == &StrObject::descriptor || (x.type() == &int_type && x.int_value().is_small()) || x.type() == &float_type;
    };
    if (!plain(a) || !plain(b) || (is_num(a) && is_num(b)))   // (a bool and an int: the general way)
        return -1;
    return a.type() == b.type() && (a.is_none() || str_of(a).view() == str_of(b).view());
}

[[gnu::noinline]] Any arith_rest(Op op, Any a, Any b);
}  // namespace snakehead::dyn

namespace snakehead {
namespace num {
namespace {
// the value of an int that a double holds as it is; false for a larger one
bool plain(const Num& a, double& out)
{
    if (is_float(a))
        return out = float_in(a), true;
    const Int n = int_in(a);
    if (!n.is_small())
        return false;
    const std::int64_t v = n.value();
    return out = static_cast<double>(v), v >= -(std::int64_t{1} << 53) && v <= (std::int64_t{1} << 53);
}
bool two_ints(const Num& a, const Num& b) { return !is_float(a) && !is_float(b); }
}  // namespace

Num read_other(const Any& a)
{
    const char* const name = "float | int";
    return dyn::to_union<Num>(dyn::run(dyn::Op::Builtin, "union", {a, box(str(name)), box(&float_type), box(&int_type)}), name);
}

Num add_ints(Num a, Num b)
{
    double x, y;
    if (!two_ints(a, b) && plain(a, x) && plain(b, y))
        return Num(x + y);
    return of_any(dyn::add(any(a), any(b)));
}
Num sub_ints(Num a, Num b)
{
    double x, y;
    if (!two_ints(a, b) && plain(a, x) && plain(b, y))
        return Num(x - y);
    return of_any(dyn::sub(any(a), any(b)));
}
Num mul_ints(Num a, Num b)
{
    double x, y;
    if (!two_ints(a, b) && plain(a, x) && plain(b, y))
        return Num(x * y);
    return of_any(dyn::mul(any(a), any(b)));
}
double truediv_ints(Num a, Num b)
{
    double x, y;
    if (plain(a, x) && plain(b, y) && y != 0.0)
        return x / y;
    const Any r = dyn::truediv(any(a), any(b));
    return r.type() == &float_type ? r.float_value() : 0.0;   // (an exception is pending)
}
double float_of_int(Int a)
{
    double x;
    return plain(Num(a), x) ? x : dyn::to_float(Any::of_int(a));
}
bool compare_ints(dyn::Op op, Num a, Num b)
{
    double x, y;
    if (plain(a, x) && plain(b, y))
        switch (op) {
        case dyn::Op::Eq: return x == y;
        case dyn::Op::Ne: return x != y;
        case dyn::Op::Lt: return x < y;
        case dyn::Op::Le: return x <= y;
        case dyn::Op::Gt: return x > y;
        case dyn::Op::Ge: return x >= y;
        default: break;
        }
    return dyn::compares(op, any(a), any(b));
}
Num pow_int(Int a, Int b) { return of_any(dyn::arith(dyn::Op::Pow, Any::of_int(a), Any::of_int(b))); }
}  // namespace num
}  // namespace snakehead

namespace snakehead::dyn {
Any arith(Op op, Any a, Any b)
{
    double x, y;
    if ((a.type() == &float_type || b.type() == &float_type) && exact_double(a, x) && exact_double(b, y)) {
        switch (op) {
        case Op::Add: case Op::IAdd: return Any::of_float(x + y);
        case Op::Sub: case Op::ISub: return Any::of_float(x - y);
        case Op::Mul: case Op::IMul: return Any::of_float(x * y);
        default: break;
        }
    }
    return arith_rest(op, a, b);
}
Any arith_rest(Op op, Any a, Any b)
{
    if (Any r; few_result(op, a, b, r))
        return settled(r);
    if ((op == Op::Add || op == Op::IAdd) && a.type() == &StrObject::descriptor && b.type() == &StrObject::descriptor)
        return settled(of_str(str_of(a) + str_of(b)));
    if (op == Op::Add && a.type() == b.type() && ((is_own_list(a) && is_own_list(b)) || a.type() == &tuple_type)) {
        if (const Any* one = a.type() == &tuple_type ? tuple_unchanged(a, b) : nullptr; one != nullptr)
            return settled(*one);
        const list<Any> l = list_of(a).joined(list_of(b));
        return settled(a.type() == &tuple_type ? tuple_any(l) : list_any(l));
    }
    const bool in = op >= Op::IAdd;
    if (is_num(a) && is_num(b)) [[unlikely]] {
        Any r;
        if (binary(in ? static_cast<Op>(static_cast<int>(op) - static_cast<int>(Op::IAdd)) : op, a, b, r, in)) [[likely]]
            return settled(r);   // (else a complex number: arithmetic())
    }
    if (Any r; by_method(in ? static_cast<Op>(static_cast<int>(op) - static_cast<int>(Op::IAdd)) : op, a, b, in, r))
        return r;
    return settled(eval(op, "", {a, b}));
}

Any mul_other(Any a, Any b) { return arith(Op::Mul, a, b); }
Any truediv_other(Any a, Any b)
{
    // (two ints a double holds exactly too: their quotient rounded once, as CPython's)
    if (double x, y; exact_double(a, x) && exact_double(b, y) && y != 0.0)
        return Any::of_float(x / y);
    return arith(Op::TrueDiv, a, b);
}
Any int_of_base(const Any& x, const Any& base)
{
    const Int b = index_value(base);
    if (raised())
        return Any();
    if (x.kind() != Kind::Str && !is_bytes_like(x))
        return type_error("int() can't convert non-string with explicit base"), Any();
    const Int r = parse_int_base(x.kind() == Kind::Str ? str_of(x) : str(byte_view(x)), b);
    return raised() ? Any() : Any::of_int(r);
}

Any ratio_text(const Any& a)
{
    Any r;
    if (!has_table(a) || std::string_view(type_name(a)) == "Fraction" || !dunder(a, "as_integer_ratio"_site, nullptr, 0, r))
        return a;
    if (raised() || !is_tuple(r) || list_of(r).size() != 2)
        return a;
    return of_str(str(text(list_of(r)[0], false) + "/" + text(list_of(r)[1], false)));
}

Any fspath(const Any& a)
{
    if (a.object() == nullptr || known(a) || !has_method(a, "__fspath__"_site))
        return a;
    return eval(Op::CallMethod, "__fspath__", {a});
}

Any floordiv(Any a, Any b)
{
    if (two_small(a, b) && b.int_value() != Int(0))
        return Any::of_int(snakehead::floordiv(a.int_value(), b.int_value()));
    if (double x, y; quick_floats(a, b, x, y) && y != 0.0)
        return Any::of_float(snakehead::floordiv(x, y));
    return arith(Op::FloorDiv, a, b);
}
// format % args of %s, %d and %% alone, with strs and small ints: false for any other (percent() then says what is wrong)
bool plain_percent(const Any& a, const Any& b, Any& out)
{
    const std::string_view format = str_of(a).view();
    const Any* args = &b;
    std::size_t n = 1, at = 0, size = 0;
    if (b.type() == &tuple_type) {
        const auto& items = static_cast<const ListObject<Any>*>(b.object_unchecked())->items;
        args = items.begin();
        n = items.size();
    }
    char room[512];
    const auto put = [&](std::string_view t) {
        if (t.size() > sizeof room - size)
            return false;
        std::memcpy(room + size, t.data(), t.size());
        size += t.size();
        return true;
    };
    for (std::size_t i = 0; i < format.size();) {
        const std::size_t mark = std::min(format.find('%', i), format.size());
        if (!put(format.substr(i, mark - i)))
            return false;
        if (mark == format.size())
            break;
        const char what = mark + 1 < format.size() ? format[mark + 1] : ' ';
        i = mark + 2;
        if (what == '%') {
            if (!put("%"))
                return false;
            continue;
        }
        if ((what != 's' && what != 'd') || at == n)
            return false;
        const Any& x = args[at++];
        if (is_index(x)) {
            char digits[24];
            const auto end = std::to_chars(digits, digits + sizeof digits, x.int_value().value()).ptr;
            if (!put(std::string_view(digits, static_cast<std::size_t>(end - digits))))
                return false;
        } else if (what == 'd' || x.type() != &StrObject::descriptor || !put(str_of(x).view())) {
            return false;
        }
    }
    if (at != n)
        return false;
    out = of_str(str(std::string_view(room, size)));
    return true;
}
Any mod(Any a, Any b)
{
    if (two_small(a, b) && b.int_value() != Int(0))
        return Any::of_int(a.int_value() % b.int_value());
    if (double x, y; quick_floats(a, b, x, y) && y != 0.0)
        return Any::of_float(snakehead::mod(x, y));
    if (Any r; a.type() == &StrObject::descriptor && plain_percent(a, b, r))
        return settled(r);
    return arith(Op::Mod, a, b);
}
Any lshift(Any a, Any b)
{
    if (two_small(a, b) && b.int_value() >= Int(0) && b.int_value() < Int(32)) {
        const std::int64_t x = a.int_value().value();
        if (x >= -(std::int64_t{1} << 28) && x < std::int64_t{1} << 28)
            return Any::of_int(Int(x * (std::int64_t{1} << b.int_value().value())));
    }
    return arith(Op::LShift, a, b);
}
[[gnu::noinline]] bool compares_rest(Op op, Any a, Any b);
bool compares(Op op, Any a, Any b)
{
    // two objects of classes that have no __eq__: the same object or not, with no look for the method
    if ((op == Op::Eq || op == Op::Ne) && a.kind() == Kind::Class && b.kind() == Kind::Class
        && (a.type()->flags & b.type()->flags & DescFlags::identity_eq) != 0)
        return (a.object_unchecked() == b.object_unchecked()) == (op == Op::Eq);
    if (std::uint64_t x, y; op >= Op::Lt && op <= Op::Ge && few_ints(a, b, x, y))
        return order_few(op, x, y);
    // an int that a double holds exactly, and a float: the comparison of the two doubles
    if (double x, y; (a.type() == &float_type || b.type() == &float_type) && exact_double(a, x) && exact_double(b, y)) {
        switch (op) {
        case Op::Eq: return x == y;
        case Op::Ne: return x != y;
        case Op::Lt: return x < y;
        case Op::Le: return x <= y;
        case Op::Gt: return x > y;
        case Op::Ge: return x >= y;
        default: break;
        }
    }
    return compares_rest(op, a, b);
}
bool compares_rest(Op op, Any a, Any b)
{
    if ((op == Op::Eq || op == Op::Ne) && a.type() == &tuple_type && b.type() == &tuple_type)
        if (const int same = plain_same(a, b); same >= 0)
            return (same != 0) == (op == Op::Eq);
    if ((op == Op::Eq || op == Op::Ne) && a.type() == &StrObject::descriptor && b.type() == &StrObject::descriptor)
        return (a.object_unchecked() == b.object_unchecked() || str_of(a).view() == str_of(b).view()) == (op == Op::Eq);
    if (int less; op >= Op::Lt && op <= Op::Ge && a.type() == b.type() && plain_order(a, b, less))
        return op == Op::Lt ? less < 0 : op == Op::Le ? less <= 0 : op == Op::Gt ? less > 0 : less >= 0;
    if ((op == Op::Lt || op == Op::Le || op == Op::Gt || op == Op::Ge) && a.object() != nullptr && b.object() != nullptr && is_set(a) && is_set(b)) {
        const bool r = order_sets(op, a, b);
        settle();
        return r;
    }
    const Any r = eval(op, "", {a, b});
    settle();
    return r.bool_value();
}

bool truth_of(Any a)
{
    if (a.is_none())
        return false;
    if (is_index(a))
        return a.int_value() != Int(0);
    if (a.type() == &float_type)
        return a.float_value() != 0.0;
    if (a.type() == &StrObject::descriptor)
        return !str_of(a).view().empty();
    if (items_here(a))
        return items_in(a)->items.size() != 0;
    if (is_dict(a))
        return dict_len(a) != 0;
    const bool r = truth_value(a);
    settle();
    return r;
}

void undefined_error(const char* name)
{
    const std::string message = std::string("name '") + name + "' is not defined";
    raise_text<NameError>(message.data(), message.size());
}

void unbound_error(const char* name, bool free)
{
    if (free)
        return free_var_unbound(name, false);
    const std::string message = "cannot access local variable '" + std::string(name) + "' where it is not associated with a value";
    raise_text<UnboundLocalError>(message.data(), message.size());
}

str str_to_find(const Any& a)
{
    if (a.kind() != Kind::Str && !is_str(a)) [[unlikely]]
        return type_error(std::string("'in <string>' requires string as left operand, not ") + tp_name(a)), str();
    return to_str(a);
}

double real_value_of(const Any& a)
{
    const Any r = eval(Op::Builtin, "real", {a});
    return raised() ? 0.0 : r.float_value();
}
Any no_exact(const Any& a, const char* type)
{
    type_error("expected " + std::string(type) + ", got " + type_name(a));
    settle();
    return Any();
}

Int index_value(Any a)
{
    if (a.type() == &int_type) [[likely]]
        return a.int_value();
    const Int v = int_val(need_intlike(a));
    settle();
    return v;
}

namespace {
[[gnu::noinline]] Any getattr_by_answer(const Site& s, Any o)
{
    const Answer* const a = answer_of(s, o);
    switch (a->what) {
    case Answer::Slot: case Answer::Fixed: case Answer::ByCall:
        if (a->reads == o.type())
            return load(*reinterpret_cast<const Any*>(reinterpret_cast<const char*>(o.object_unchecked()) + a->offset));
        if (a->field->set == &property_set && has_method(o, "__getattr__"_site))
            break;   // (its AttributeError asks that)
        return settled(a->field->get(o.object_unchecked()));
    default: break;
    }
    if (a->type == o.type()) {
        if (Any x; extra_at(a, s, o, x))
            return x;
        if (a->what == Answer::OfClass && a->field->set != &property_set)
            return of_class(o, a->field->get(o.object_unchecked()));
        // (an attribute that may not be set, which is)
        if (a->what != Answer::OfClass && a->field != nullptr && a->field->set != &property_set && a->field->has != nullptr && a->field->has(o.object_unchecked()))
            return settled(field_get(a->field, o.object_unchecked()));
    }
    return run(Op::GetAttr, std::string_view(s.name, s.size), {o});
}
}  // namespace

Any getattr_of(const Site& s, Any o)
{
    // a class attribute of the class seen last, of an object without attributes of its own
    if (const Answer* const a = s.last.load(std::memory_order_acquire); a->type == o.type() && a->global != nullptr) [[likely]]
        if (const Any* const own = extras_at(a, o); own == nullptr || load(*own).is_none()) [[likely]]
            if (const Any x = load_global(*a->global); !is_func(x)) [[likely]]
                return x;
    return getattr_by_answer(s, o);
}

namespace {
// Whether o, an object of a class with a table, surely has no such attribute
bool surely_absent(const Site& s, const Any& o)
{
    if (!has_table(o))
        return false;
    const Answer* const a = answer_of(s, o);
    if (a->type != o.type() || a->what != Answer::Nothing || a->asks || a->generated || a->of_tuple)
        return false;
    if (const Any* const own = extras_at(a, o); own != nullptr && !load(*own).is_none())
        return false;
    if (has_method(o, "__getattr__"_site))   // (which is asked for what the class lacks)
        return false;
    if (is_instance(o.object_unchecked(), &BaseException::descriptor))   // (args, errno, add_note() ... are in no table)
        return false;
    note_absent(o, std::string_view(s.name, s.size));
    return true;
}
}  // namespace
Any getattr_or(const Site& s, Any o, Any d)
{
    if (const Answer* const a = s.last.load(std::memory_order_acquire); a->reads == o.type() && a->what == Answer::Slot)
        return load(*reinterpret_cast<const Any*>(reinterpret_cast<const char*>(o.object_unchecked()) + a->offset));
    return surely_absent(s, o) ? d : run(Op::Builtin, "getattr", {o, of_str(str::of_literal(s.name, s.size)), d});
}
bool hasattr_of(const Site& s, Any o)
{
    if (const Answer* const a = s.last.load(std::memory_order_acquire); a->type == o.type() && (a->what == Answer::Slot || a->what == Answer::IsMethod))
        return true;
    return !surely_absent(s, o) && as_bool(run(Op::Builtin, "hasattr", {o, of_str(str::of_literal(s.name, s.size))}));
}

Any method_held_of(const Site& s, Any o)
{
    if (has_table(o) || o.kind() == Kind::Type)
        return getattr_of(s, o);
    if (method_there(s, o); raised())
        return Any();
    return native_bound_to(o, of_str(str::of_literal(s.name, s.size)));
}

namespace {
// (a value of the runtime's own whose method CPython has and Snakehead has not: the call says so)
Any there(const Any& o, std::string_view name)
{
    if (!has_table(o) && (name.starts_with("__") || builtin_attribute(o, name)))
        return o;
    if (Any found; has_table(o) || o.kind() == Kind::Type)
        (void)run(Op::GetAttr, name, {o});
    else if (!object_getattr(o, name, found))
        attribute_error(o, name);
    return raised() ? Any() : o;
}
}  // namespace

Any method_there_of(const Site& s, Any o)
{
    if (has_table(o)) {
        if (const Answer::What w = answer_of(s, o)->what; w != Answer::Nothing && w != Answer::Asked) {
            s.found.store(o.type(), std::memory_order_relaxed);
            return o;
        }
    } else if (o.kind() != Kind::Type && has_builtin_method(type_name(o), std::string_view(s.name, s.size))) {
        s.found.store(o.type(), std::memory_order_relaxed);
        return o;
    }
    return there(o, std::string_view(s.name, s.size));
}

namespace {
// what method_kept gives for an attribute that is itself an object of a class with a table: that is no object to call the method of
struct KeptValue : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Any value;
    void trace_fields(Tracer& t) const { trace(t, value); }
};
const GcType KeptValue::gc_type = heap_type<KeptValue>();
const Descriptor KeptValue::descriptor = detail::runtime_descriptor<KeptValue>("object");
}  // namespace

Any method_kept_of(const Site& s, Any o)
{
    if (has_table(o)) {
        const Answer* const a = answer_of(s, o);
        if (Any own; a->what == Answer::IsMethod && !extra_at(a, s, o, own))
            return o;
    }
    const Any value = method_held(s, o);
    if (raised() || !has_table(value))
        return value;
    KeptValue* const k = make<KeptValue>();
    k->value = stored_new(k, value);
    return Any::of_object(&KeptValue::descriptor, k);
}

Any call_kept_of(const Site& s, Any held, std::initializer_list<Any> args)
{
    if (held.type() == &KeptValue::descriptor)
        return call(load(static_cast<KeptValue*>(held.object_unchecked())->value), args);
    if (!has_table(held))
        return call(held, args);
    const Answer* const a = answer_of(s, held);
    if (a->plain && args.size() == a->nparams && !is_special(s.name))
        return a->call(held.object_unchecked(), args.begin());
    return settled(call_bound(held, a->method, args.begin(), args.size(), nullptr, 0, false));
}

void setattr_of(const Site& s, Any o, Any v)
{
    const Answer* const a = answer_of(s, o);
    Object* const p = o.object_unchecked();
    if (a->what == Answer::Slot) {
        store(*reinterpret_cast<Any*>(reinterpret_cast<char*>(p) + a->offset), stored<Any>(p, v));
        return;
    }
    if (a->puts && a->type == o.type()) {
        a->field->put(p, v);
        settle();
        return;
    }
    if ((a->what == Answer::ByCall || (a->what == Answer::Asked && a->field != nullptr)) && a->field->set != nullptr && a->field->set != &property_set) {
        a->field->set(p, v);   // (a typed field: the value converted, or CPython's TypeError)
        settle();
        return;
    }
    if (a->type == o.type() && a->what != Answer::ByCall)
        if (const Any* const slot = extras_at(a, o); slot != nullptr && !load(*slot).is_none()) {
            dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(load(*slot).object_unchecked())).set(str::of_literal(s.name, s.size), v);
            return;
        }
    (void)run(Op::SetAttr, std::string_view(s.name, s.size), {o, v});
}

namespace {
// o.m(a, b, *last), where the arguments are few, last a list or a tuple and m a method of o's class: false where the general
// call decides
bool spread_quick(const Site& s, const Any& o, std::initializer_list<Any> args, Any& out)
{
    constexpr std::size_t most = 12;
    const std::size_t n = args.size() - 1;
    const Any& last = args.begin()[n];
    std::int64_t more = 0;
    const bool typed = typed_size(last, more);   // (a list of typed code's)
    if ((typed || quick_length(last, more)) && n + static_cast<std::size_t>(more) <= most) [[likely]] {
        const std::size_t all = n + static_cast<std::size_t>(more);
        const Answer* a = s.last.load(std::memory_order_acquire);
        if (o.type() != a->type)
            a = find_answer(s, o);
        // (or one whose objects may have attributes of their own, which this one has not)
        const auto its_class_s = [&] {
            if (o.type() != a->type || a->what != Answer::IsMethod || a->asks || s.name[0] == '_')
                return false;
            const Any* const own = extras_at(a, o);
            return own == nullptr || load(*own).is_none();
        };
        if (const bool as_given = a->nparams == all && o.type() == a->calls; as_given || its_class_s()) {
            Any given[most];   // (the method has them in roots of its own before it runs anything)
            std::copy_n(args.begin(), n, given);
            for (std::size_t i = n; i < all; i++) {
                if (bool there = false; !typed)
                    given[i] = quick_part(last, static_cast<std::int64_t>(i - n));
                else if (!typed_item(last, static_cast<std::int64_t>(i - n), given[i], there) || !there)
                    return false;   // (changed meanwhile)
            }
            if (as_given || (a->plain && a->nparams == all))
                return out = a->call(o.object_unchecked(), given), true;
            return out = settled(call_bound(o, a->method, given, all, nullptr, 0, false)), true;   // (one with *args, or defaults)
        }
    }
    return false;
}
}  // namespace
Any callmethod_spread(const Site& s, Any o, std::initializer_list<Any> args)
{
    if (Any r; spread_quick(s, o, args, r)) [[likely]]
        return r;
    Context& c = ctx();
    shadow::Roots<Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, o);
    const Any l = run(Op::Builtin, "list*" + std::string(args.size() - 1, '0') + "1", args);
    if (raised())
        return Any();
    shadow::root<1>(roots, l);
    const Any none = box_adict(ADict());
    return run(Op::CallMethod, std::string(s.name, s.size) + "/*", {o, l, none});
}
// xs.append(v) and xs.pop() of a typed list that an Any holds by reference
template <class T, class V>
static bool plain_append(const FieldList* f, const V& v)
{
    if (plain_list<T>(f) == nullptr)
        return false;
    list<T>::of_object(static_cast<ListObject<T>*>(f->of)).append(v);
    return true;
}
static bool plain_append_any(const FieldList* f, const Any& v)
{
    return v.type() == &int_type ? plain_append<Int>(f, v.int_value()) : v.type() == &float_type ? plain_append<double>(f, v.float_value())
        : v.type() == &StrObject::descriptor && plain_append<str>(f, str::of_object(static_cast<StrObject*>(v.object_unchecked())));
}
void last_out(const Any& a) { note_out(static_cast<FieldList*>(a.object_unchecked()), 0); }
static bool plain_pop(const FieldList* f, Any& out)
{
    std::int64_t n = 0;
    if (!plain_length(f, n) || n == 0)
        return false;
    out = plain_part(f, n - 1);
    if (n == 1) [[unlikely]]
        note_out(const_cast<FieldList*>(f), 0);
    if (const auto* const ints = plain_list<Int>(f))
        (void)list<Int>::of_object(static_cast<ListObject<Int>*>(f->of)).pop();
    else if (const auto* const floats = plain_list<double>(f))
        (void)list<double>::of_object(static_cast<ListObject<double>*>(f->of)).pop();
    else
        (void)list<str>::of_object(static_cast<ListObject<str>*>(f->of)).pop();
    return true;
}
Any callmethod_of(const Site& s, Any o, std::initializer_list<Any> args)
{
    (void)to_loosened(o);
    if (o.type() == &FieldList::descriptor) {
        const auto* const f = static_cast<const FieldList*>(o.object_unchecked());
        if (args.size() == 1 && s.hash == name_hash("append") && std::string_view(s.name, s.size) == "append" && plain_append_any(f, *args.begin()))
            return settled(Any());
        if (Any x; args.size() == 0 && s.hash == name_hash("pop") && std::string_view(s.name, s.size) == "pop" && plain_pop(f, x))
            return x;
    }
#if defined(SNAKEHEAD_VM_BORDER)
    if (const border::Hooks& h = border::hooks; h.module_type != nullptr && o.type() == h.module_type)
        if (const Any* const f = h.callee(o.object_unchecked(), s.name, s.size); f != nullptr)
            return call(*f, args);
#endif
    if (const std::size_t n = args.size(); (n == 1 || n == 2) && s.hash == name_hash("get") && std::string_view(s.name, s.size) == "get"
        && is_dict(o) && !is_iter(*args.begin())) {
        if (const AnyTable* const t = own_table(o)) [[likely]]
            if (const Place p = place_of(*t, *args.begin()); p.at != AnyTable::ask) [[likely]]   // (nothing was made or run)
                return p.at >= 0 ? t->entries[static_cast<std::size_t>(p.at)].value : n == 2 ? args.begin()[1] : Any();
        hook_values();
        const std::optional<Any> v = dict_find(o, *args.begin());
        return settled(v ? *v : n == 2 && !raised() ? args.begin()[1] : Any());   // (it may be held here alone by then)
    }
    if (args.size() == 0 && is_own_list(o) && s.hash == name_hash("pop") && std::string_view(s.name, s.size) == "pop") {
        if (const list<Any> l = own_items(o); l.size() != 0)   // (else its IndexError)
            return settled(l.pop());
    }
    if (args.size() == 1) {   // (the two that loops call most, of types whose methods are the runtime's)
        if (o.type() == list_desc() && s.hash == name_hash("append") && std::string_view(s.name, s.size) == "append") {
            touch(o);
            if (!typed_append(o, *args.begin())) [[likely]]
                own_items(o).append(*args.begin());
            settle();
            return Any();
        }
        if (o.type() == &SetObj::descriptor && s.hash == name_hash("add") && std::string_view(s.name, s.size) == "add") {
            hook_values();
            if (SetObj* const to = set_write(o); to != nullptr) [[likely]]
                set_add(to, *args.begin());
            else
                typed_put(typed_of(o), *args.begin(), Any(), "set element");
            settle();
            return Any();
        }
        const std::string_view name(s.name, s.size);
        if (const Any& it = *args.begin(); is_iter(it) && ((o.type() == list_desc() && name == "extend") || (o.type() == &SetObj::descriptor && name == "update"))) {
            // (each value as it comes, and a safe point after it: what is held is here)
            hook_values();
            if (o.type() == list_desc() && !left_fits(it))
                return settled(Any());
            for (Any v; next_of(it, v);) {
                if (o.type() == list_desc()) {
                    if (!has_gone(o.object_unchecked()) || !typed_append(o, v))
                        own_items(o).append(v);
                } else
                {
                    if (SetObj* const to = set_write(o); to != nullptr) [[likely]]
                        set_add(to, v);
                    else
                        typed_put(typed_of(o), v, Any(), "set element");
                }
                if (raised())
                    break;
                shadow::safe_point_with(o, it);
            }
            return Any();
        }
    }
    const Answer* const a = answer_of(s, o);
    if (Any own; a->what == Answer::IsMethod && !extra_at(a, s, o, own)) {
        // (the arguments are the callee's to keep, as any call's: what is held here is not read again)
        if (a->plain && args.size() == a->nparams && !is_special(s.name))
            return a->call(o.object_unchecked(), args.begin());
        return settled(call_bound(o, a->method, args.begin(), args.size(), nullptr, 0, false));
    }
    Spec spec;
    spec.name = std::string_view(s.name, s.size);
    spec.npos = args.size();
    hook_values();
    return settled(call_method(o, spec, args.begin(), args.size(), false));
}

namespace {
// append(x), pop(), pop(i) and insert(i, x) of a list, and __next__() of an iterator, held as values: false where the general call decides
bool quick_call(const NativeBound* b, const Any* args, std::size_t n, Any& out)
{
    if (b->quick == NativeBound::Next) {
        if (n != 0)
            return false;
        out = eval(Op::Next, "", {b->self});
        return true;
    }
    const list<Any> l = list_of(b->self);
    switch (b->quick) {
    case NativeBound::Append:
        if (n != 1)
            return false;
        l.append(args[0]);
        return true;
    case NativeBound::Pop: {
        if (n > 1 || (n == 1 && !two_small(args[0], args[0])))
            return false;
        const std::int64_t size = l.size().value(), i = n == 0 ? size - 1 : args[0].int_value().value();
        if (i < 0 || i >= size)
            return false;
        out = n == 0 ? l.pop() : l.pop(Int(i));
        return true;
    }
    case NativeBound::Insert:
        if (n != 2 || !two_small(args[0], args[0]))
            return false;
        l.insert(args[0].int_value(), args[1]);
        return true;
    default: return false;
    }
}
[[gnu::noinline]] Any call_other(Any f, std::initializer_list<Any> args)
{
    if (is_native_bound(f) && native_bound(f)->quick != NativeBound::ByName)
        if (Any out; quick_call(native_bound(f), args.begin(), args.size(), out)) {
            settle();
            return out;
        }
    if (const Answer* const m = answer_of("__call__"_site, f); m->plain && args.size() == m->nparams)
        return m->call(f.object_unchecked(), args.begin());
    Spec spec;
    spec.npos = args.size();
    hook_values();
    return settled(call_spec(f, spec, args.begin(), false));
}
}  // namespace

Any call(Any f, std::initializer_list<Any> args)
{
    if (is_func(f))
        if (FuncObj* const fn = func_obj(f); fn->info->plain && args.size() == fn->info->nparams)
            return invoke(fn, args.begin());
    return call_other(f, args);
}

// f(*args, **named), both made for this call, or a function's own *args and **kwargs: a function of the program is called with
// them from here, and all else, and more of them than there is room for, by run()
Any call_spread(Any f, Any args, Any named)
{
    const bool strs = named.type() == &DictObject<str, Any>::descriptor && !snakehead::detail::shared_now(named.object_unchecked());
    const AnyTable* const own = strs ? nullptr : own_table(named);   // (its keys are strs, as keywords_of has seen to)
    if (is_func(f) && items_here(args) && (strs || own != nullptr || named.is_none())) [[likely]] {
        FuncObj* const fn = func_obj(f);
        const auto& items = items_in(args)->items;
        const auto* const t = strs ? &static_cast<const DictObject<str, Any>*>(named.object_unchecked())->table : nullptr;
        const std::size_t npos = items.size(), nkw = static_cast<std::size_t>(t != nullptr ? t->used : own != nullptr ? own->used : 0);
        if (npos + nkw <= max_params) {
            const LargeFrame frame(1);
            if (!frame.in())
                return Any();
            hook_values();
            Any all[max_params];
            std::string_view names[max_params];
            std::copy(items.begin(), items.end(), all);
            const auto take = [&](const auto& entries, const auto& name_of) {
                for (std::size_t i = 0, n = 0; n < nkw; i++)
                    if (const auto& e = entries[i]; e.live) {
                        names[n] = name_of(e.key);   // (the dict, an argument, holds it)
                        all[npos + n++] = e.value;
                    }
            };
            if (own != nullptr)
                take(own->entries, [](const AnyKey& k) { return str_of(k.a).view(); });
            else if (t != nullptr)
                take(t->entries, [](const str& k) { return k.view(); });
            return settled(call_function(fn, all, npos, names, nkw, false));
        }
    }
    return run(Op::Call, "/*", {f, args, named});
}
// **d of a call: a dict of names as it is, which is read at once
Any keywords_of(Any d)
{
    if (d.type() == &DictObject<str, Any>::descriptor) [[likely]]
        return d;
    if (const AnyTable* const t = own_table(d); t != nullptr && names_alone(*t))
        return d;
    return run(Op::Builtin, "kwargs*1", {d});
}
// *xs alone
Any positional_of(Any xs) { return items_here(xs) ? xs : run(Op::Builtin, "args*1", {xs}); }
Any no_arguments() { return tuple_any(list<Any>()); }

Int int_other(Any a) { return as_int(run(Op::Int, "", {a})); }
double float_other(Any a) { return as_float(run(Op::Float, "", {a})); }
bool is_tuple_other(const Any& a) { return is_tuple(a) || instance_of(a, &tuple_type); }
Any abs_other(Any a) { return run(Op::Abs, "", {a}); }
Any neg_other(Any a) { return run(Op::Neg, "", {a}); }

// The commonest containers by their own types first, with an index as it comes: what asks a class for a method or an Enum for
// its value, and what raises, comes after all of them, in a function of its own (this one then saves no register)
[[gnu::noinline]] Any getitem_rest(Any a, Any key);
// The item of an array at i; false where it has none there
static bool array_at(const Any& a, std::int64_t i, Any& out)
{
    const auto* const o = static_cast<const ArrayObject*>(a.object_unchecked());
    if (o->code != 'd')
        return array_read(a, i, out);
    const Locked hold(o);
    if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(o->count()))
        return false;
    double x;
    std::memcpy(&x, o->items.begin() + i * 8, sizeof x);
    out = Any::of_float(x);
    return true;
}
Any getitem_other(Any a, Any key)
{
    if (to_loosened(a)) [[unlikely]]
        return getitem(a, key);
    if (two_small(key, key)) [[likely]] {
        const std::int64_t i = key.int_value().value();
        if (a.type() == &FieldList::descriptor) {   // (past its end: as the rest)
            const auto* const f = static_cast<const FieldList*>(a.object_unchecked());
            bool there = false;
            if (std::int64_t n = 0; plain_length(f, n)) [[likely]] {
                if (const std::int64_t at = i < 0 ? i + n : i; static_cast<std::uint64_t>(at) < static_cast<std::uint64_t>(n)) [[likely]]
                    return plain_part(f, at);
            } else if (Any x; typed_item(a, i, x, there) && there) {
                return x;
            }
        } else if (a.type() == &ArrayObject::descriptor) {
            if (Any x; array_at(a, i, x)) [[likely]]
                return x;
        } else if (a.type() == &tuple_type) {
            const auto& items = static_cast<ListObject<Any>*>(a.object_unchecked())->items;
            if (static_cast<std::uint64_t>(i) < items.size()) [[likely]]
                return items[static_cast<std::size_t>(i)];
        } else if (a.type() == &BytesObject::descriptor) {
            const auto* const b = static_cast<const BytesObject*>(a.object_unchecked());
            if (b != nullptr && static_cast<std::uint64_t>(i) < b->size) [[likely]]   // (null: an empty one)
                return Any::of_int(Int(static_cast<std::int64_t>(b->data()[i])));
        } else if (a.type() == &ByteArrayObject::descriptor) {
            if (const std::int64_t b = bytearray::of_object(static_cast<ByteArrayObject*>(a.object_unchecked())).at_or_none(i); b >= 0) [[likely]]
                return Any::of_int(Int(b));
        }
    }
    // (a slice object: takes_slice)
    if (key.kind() == Kind::Class && (a.type() == list_desc() || a.type() == &tuple_type || a.type() == &StrObject::descriptor)) {
        if (const Answer* const m = answer_of("_snk_get"_site, key); m->plain && m->nparams == 1) {
            Asking asking;
            if (const Any r = m->call(key.object_unchecked(), &a); !said_no(asking, r))
                return r;
        }
    }
    // (an object of a class of the program's own: none of the types that the rest asks for)
    if (a.kind() == Kind::Class) {
        if (const Answer* const m = answer_of("__getitem__"_site, a); m->plain && m->nparams == 1 && !m->of_tuple) {
            Asking asking;
            const Any r = m->call(a.object_unchecked(), &key);
            return said_no(asking, r) ? (not_subscriptable(a), Any()) : r;
        }
    }
    return getitem_rest(a, key);
}
void include_item(const Any& d, const Any& key, const Any& v)
{
    if (AnyTable* const t = own_table(d)) [[likely]]
        if (const Place p = place_of(*t, key); p.at != AnyTable::ask) [[likely]] {
            put_at(*t, p, key, v);
            if (p.at < 0)
                settle();
            return;
        }
    setitem(d, key, v);
}
Any empty_set() { return settled(set_any(new_set())); }
void include(const Any& set, const Any& element) { set_add(static_cast<SetObj*>(set.object_unchecked()), element); }

Any getitem_rest(Any a, Any key)
{
    if (a.type() == &StrObject::descriptor && two_small(key, key)) {
        str c = unfilled<str>();   // (a character past U+00FF is a new str)
        return str_of(a).item(key.int_value(), c) ? settled(of_str(c)) : Any();
    }
    if (const AnyTable* const t = own_table(a)) {
        if (const Place p = place_of(*t, key); p.at >= 0) [[likely]]
            return t->entries[static_cast<std::size_t>(p.at)].value;
        return run(Op::GetItem, "", {a, key});
    }
    if (a.kind() == Kind::Type) {   // Color["RED"], as Op::GetItem has it
        if (Any members; key.type() == &StrObject::descriptor && enum_members(a, members))
            return getitem_rest(members, key);
        return raised() ? Any() : run(Op::GetItem, "", {a, key});
    }
    Any x;
    if (is_index(key) && items_here(a)) {
        const auto& items = items_in(a)->items;
        std::int64_t i = key.int_value().value();
        const auto n = static_cast<std::int64_t>(items.size());
        if (i < 0)
            i += n;
        if (i >= 0 && i < n) [[likely]]
            return items[static_cast<std::size_t>(i)];
    } else if (is_index(key) && is_field_list(a)) {
        touch(a);
        std::int64_t i = key.int_value().value(), n = 0;
        if (i < 0 && typed_size(a, n))
            i += n;
        if (bool there = false; typed_item(a, i, x, there) && there) [[likely]]
            return x;
    } else if (is_dict(a) && key.type() == &StrObject::descriptor) {   // (a key whose hash runs no code of the program's)
        const Any v = on_dict(a, either{[&](const ADict& own) { return own.get(AnyKey{key}, unbound()); },
                                        [&](const dict<str, Any>& strs) { return strs.get(str_of(key), unbound()); },
                                        [&](TypedTable* t) {
                                            Any x;
                                            return t->kind->find(t->of, key, &x) == 1 ? x : unbound();
                                        }});
        if (v.type() != &unbound_desc) [[likely]]
            return v;
    } else if (const Answer* const m = answer_of("__getitem__"_site, a); m->plain && m->nparams == 1 && !m->of_tuple) {
        // (eval's other tests are of the runtime's own types)
        Asking asking;
        const Any r = m->call(a.object_unchecked(), &key);
        return said_no(asking, r) ? (not_subscriptable(a), Any()) : r;
    }
    return run(Op::GetItem, "", {a, key});
}

[[gnu::noinline]] void setitem_rest(Any a, Any key, Any v);
bool setitem_plain(Any a, Any key, Any v)
{
    const auto* const f = static_cast<const FieldList*>(a.object_unchecked());
    if (!two_small(key, key))
        return false;
    const auto i = static_cast<std::uint64_t>(key.int_value().value());
    if (v.type() == &int_type) {
        auto* const ints = plain_list<Int>(f);
        if (ints == nullptr || i >= ints->items.size()) [[unlikely]]
            return false;
        if (two_small(v, v)) [[likely]]   // (no object of the heap)
            return ints->items.in_place(i) = v.int_value(), true;
        return list<Int>::of_object(ints).set(key.int_value(), v.int_value()), true;
    }
    if (v.type() == &float_type) {
        auto* const floats = plain_list<double>(f);
        return floats != nullptr && i < floats->items.size() && (floats->items.in_place(i) = v.float_value(), true);
    }
    auto* const strs = plain_list<str>(f);
    return strs != nullptr && v.type() == &StrObject::descriptor && i < strs->items.size()
        && (list<str>::of_object(strs).set(key.int_value(), str::of_object(static_cast<StrObject*>(v.object_unchecked()))), true);
}
void setitem_other(Any a, Any key, Any v)
{
    if (to_loosened(a)) [[unlikely]]
        return setitem(a, key, v);
    if (a.type() == &DictObject<AnyKey, Any>::descriptor) [[likely]]
        return setitem_rest(a, key, v);
    if (a.type() == &ByteArrayObject::descriptor && two_small(key, v)) [[likely]] {
        const std::int64_t i = key.int_value().value(), b = v.int_value().value();
        if (static_cast<std::uint64_t>(b) < 256 && i >= 0
            && bytearray::of_object(static_cast<ByteArrayObject*>(a.object_unchecked())).set_if_there(i, static_cast<std::uint8_t>(b))) [[likely]]
            return;
    }
    if (a.type() == &ArrayObject::descriptor && is_index(key)) {
        // (a float into an array of 'd', at a place that it has)
        if (auto* const o = static_cast<ArrayObject*>(a.object_unchecked()); v.type() == &float_type && o->code == 'd' && two_small(key, key)) [[likely]]
            if (const LockedWrite hold(o); static_cast<std::uint64_t>(key.int_value().value()) < static_cast<std::uint64_t>(o->count())) [[likely]]
                return detail::array_save(o->items.begin(), o->shift, key.int_value().value(), std::bit_cast<std::uint64_t>(v.float_value()));
        // (... an int that fits into one of up to 32 bits)
        if (auto* const o = static_cast<ArrayObject*>(a.object_unchecked()); two_small(key, v) && o->shift < 3 && std::strchr("bBhHiIlL", o->code) != nullptr) [[likely]] {
            const std::int64_t x = v.int_value().value(), bits = std::int64_t{8} << o->shift;
            const bool is_signed = o->code >= 'a';
            const std::int64_t low = is_signed ? -(std::int64_t{1} << (bits - 1)) : 0, high = is_signed ? -low : std::int64_t{1} << bits;
            if (const LockedWrite hold(o); x >= low && x < high && static_cast<std::uint64_t>(key.int_value().value()) < static_cast<std::uint64_t>(o->count())) [[likely]]
                return detail::array_save(o->items.begin(), o->shift, key.int_value().value(), static_cast<std::uint64_t>(x));
        }
        return array_setitem(a, key, v, array_host);
    }
    return setitem_rest(a, key, v);
}
void setitem_rest(Any a, Any key, Any v)
{
    if (AnyTable* const t = own_table(a)) {
        if (const Place p = place_of(*t, key); p.at != AnyTable::ask) [[likely]] {
            put_at(*t, p, key, v);
            if (p.at < 0)
                settle();   // (the table may have grown)
            return;
        }
        return (void)run(Op::SetItem, "", {a, key, v});
    }
    if (is_index(key) && is_field_list(a)) {
        touch(a);
        const std::int64_t k = key.int_value().value(), n = seq_size(a), i = k < 0 ? k + n : k;
        if (i >= 0 && i < n && typed_store(a, i, v)) [[likely]]
            return;
    }
    if (is_own_list(a) && is_index(key)) {
        const list<Any> l = list_of(a);
        std::int64_t i = key.int_value().value();
        const std::int64_t n = l.size().value();
        if (i < 0)
            i += n;
        if (i >= 0 && i < n) [[likely]] {
            l.set(Int(i), v);
            return;
        }
    }
    (void)run(Op::SetItem, "", {a, key, v});
}

Int len_other(Any a)
{
    if (std::int64_t n = 0; typed_size(a, n))
        return Int(n);
    if (items_here(a))
        return Int::of_size(items_in(a)->items.size());
    if (is_dict(a))
        return Int(dict_len(a));
    if (a.type() == &StrObject::descriptor)
        return str_of(a).size();
    if (a.type() == &BytesObject::descriptor)
        return Int::of_size(byte_view(a).size());
    const std::int64_t n = length(a);
    settle();
    return Int(n);
}

Any unpacked_other(Any v, std::int64_t n)
{
    if (items_here(v) && static_cast<std::int64_t>(items_in(v)->items.size()) == n)
        return v;
    set_dynamic_repr(repr_dynamic);
    return settled(unpack(v, n));
}

void delitem(Any a, Any key)
{
    if (AnyTable* const t = own_table(a))
        if (const Place p = place_of(*t, key); p.at >= 0) [[likely]]
            return t->remove_at(p.at);
    (void)run(Op::DelItem, "", {a, key});
}
Any empty_dict()
{
    hook_values();
    return box_adict(ADict());
}
Any lesser(Any a, Any b)
{
    if (two_small(a, b))
        return b.int_value() < a.int_value() ? b : a;
    if (double x, y; exact_double(a, x) && exact_double(b, y))
        return y < x ? b : a;
    return run(Op::Builtin, "min", {a, b});
}
Any greater(Any a, Any b)
{
    if (two_small(a, b))
        return b.int_value() > a.int_value() ? b : a;
    if (double x, y; exact_double(a, x) && exact_double(b, y))
        return y > x ? b : a;
    return run(Op::Builtin, "max", {a, b});
}

// The bounds and the step of a slice (x[1], x[2], x[3]) where each is None or a small int; false: another, or a step of 0
struct PlainBounds {
    Bound from = nullptr, to = nullptr;
    Int step = 1;
    bool read(const Any* x)
    {
        for (int i = 1; i <= 3; i++)
            if (!x[i].is_none() && !two_small(x[i], x[i]))
                return false;
        if (!x[1].is_none())
            from = Bound(x[1].int_value());
        if (!x[2].is_none())
            to = Bound(x[2].int_value());
        if (!x[3].is_none())
            step = x[3].int_value();
        return step.value() != 0;
    }
};
// x[from:to:step] of a list or a tuple by plain bounds; false: any other slice
bool plain_slice(const Any* x, Any& out)
{
    const bool of_list = is_own_list(x[0]);
    PlainBounds at;
    if (!(of_list || x[0].type() == &tuple_type) || !at.read(x))
        return false;
    const list<Any> l = list_of(x[0]).slice(at.from, at.to, at.step);
    out = of_list ? list_any(l) : tuple_slice(x[0], l, at.step);
    return true;
}
// x[from:to:step] = v, both lists; false: any other
bool plain_set_slice(const Any* x)
{
    PlainBounds at;
    if (!is_own_list(x[0]) || !is_own_list(x[4]) || !at.read(x))
        return false;
    list_of(x[0]).set_slice(at.from, at.to, at.step, list_of(x[4]));
    return true;
}

// list(it), tuple(it), sorted(it) and set(it) of an iterator, with a safe point after each value: all that is held is in roots here,
// as the arguments alone are above it, so that what a long generator drops is collected while it runs. false: another call
bool drained(std::string_view name, const Any& it, Any& out)
{
    const bool set = name == "set";
    if (!set && name != "list" && name != "tuple" && name != "sorted")
        return false;
    hook_values();
    Context& c = ctx();
    shadow::Roots<Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, it);
    out = set ? set_any(new_set()) : list_any(list<Any>());
    shadow::root<1>(roots, out);
    const bool fits = set || left_fits(it);
    for (Any x; fits && next_of(it, x);) {
        if (set)
            set_add(set_write(out), x);
        else
            list_of(out).append(x);
        if (raised())
            break;
        shadow::safe_point();
    }
    if (raised())
        out = Any();
    else if (name == "tuple")
        out = tuple_any(list_of(out));
    else if (name == "sorted")
        out = eval(Op::Builtin, name, {out});
    return true;
}

// a built-in function, or `in`, over an iterator
Any walked(Op op, std::string_view name, std::initializer_list<Any> args)
{
    if (Any r; op == Op::Builtin && args.size() == 1 && drained(name, *args.begin(), r))
        return settled(r);
    const std::string_view of = name.substr(0, name.find('/'));
    if (op == Op::Builtin && of != "sum" && of != "min" && of != "max")
        return settled(eval(op, name, args));
    Context& c = ctx();
    shadow::Roots<Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, list_any(list<Any>(args)));
    above_rooted = true;
    const Any r = eval(op, name, args);
    above_rooted = false;
    return settled(r);
}

namespace {
// The built-ins that take most a list or a tuple alone, of one that no other thread changes; false: the general way
bool of_items(int number, const Any& x, Any& r)
{
    const auto& items = items_in(x)->items;
    switch (number) {
    case Named("tuple").number:
        r = x.type() == &tuple_type ? x : tuple_any(values_of(x));
        return true;
    case Named("list").number: r = list_any(values_of(x)); return true;
    case Named("set").number: hook_values(); r = set_any(set_of(x)); return true;
    case Named("frozenset").number: hook_values(); r = Any::of_object(&frozenset_desc, set_of(x)); return true;
    case Named("sorted").number: {
        const list<Any> l = values_of(x);
        if (!sorted_short(l, false)) {
            hook_values();
            sort_list(l, false);
        }
        r = list_any(l);
        return true;
    }
    case Named("all").number: case Named("any").number: {   // (while no code of the program's runs)
        const bool want = number == Named("any").number;
        for (const Any& v : items) {
            const bool is_bool = v.kind() == Kind::Bool;
            if (!is_bool && !two_small(v, v) && !v.is_none())
                return false;
            if ((is_bool ? v.bool_value() : !v.is_none() && v.int_value().value() != 0) == want)
                return r = Any::of_bool(want), true;
        }
        r = Any::of_bool(!want);
        return true;
    }
    case Named("bytes").number: {
        char text[64];
        const std::size_t n = items.size();
        if (n > sizeof text)
            return false;
        for (std::size_t i = 0; i < n; i++) {
            if (!two_small(items[i], items[i]) || static_cast<std::uint64_t>(items[i].int_value().value()) > 255)
                return false;
            text[i] = static_cast<char>(items[i].int_value().value());
        }
        r = box(bytes(std::string_view(text, n)));
        return true;
    }
    case Named("sum").number: {
        std::int64_t all = 0;
        for (const Any& v : items) {
            if (!two_small(v, v) || all > std::int64_t{1} << 61 || all < -(std::int64_t{1} << 61))
                return false;
            const std::int64_t i = v.int_value().value();
            if (i > std::int64_t{1} << 61 || i < -(std::int64_t{1} << 61))
                return false;
            all += i;
        }
        r = Any::of_int(Int(all));
        return true;
    }
    default: return false;
    }
}
}  // namespace
Any run(Op op, RunName called, std::initializer_list<Any> args)
{
    const std::string_view name = called.text();
    if (op == Op::Builtin && called.number != 0) [[likely]] {   // (a built-in whose arguments are all by position)
        const Any* const x = args.begin();
        const std::size_t n = args.size();
        if (Any r; n == 1 && items_here(x[0]) && of_items(called.number, x[0], r))
            return settled(r);
        if (n == 1 && two_small(x[0], x[0])) {
            if (called.number == Named("hex").number)
                return settled(base_text(x[0], 'x'));
            if (called.number == Named("bin").number || called.number == Named("oct").number)
                return settled(base_text(x[0], called.number == Named("bin").number ? 'b' : 'o'));
        }
        if (n == 1 && called.number == Named("callable").number && is_func(x[0]))
            return Any::of_bool(true);
        if (Any r; n == 2 && called.number == Named("getattr").number && field_named(x[0], x[1], r))
            return settled(r);
        if (n == 2 && called.number == Named("issubclass").number && x[0].kind() == Kind::Type && x[1].kind() == Kind::Type
            && (x[0].type_value() == x[1].type_value() || x[1].type_value() == &PlainObject::descriptor))
            return Any::of_bool(true);
        if (n != 0 && is_iter(x[0]))
            return walked(op, name, args);
        if (Any r; type_question(name, called.number, x, n, r))
            return settled(r);
        hook_values();
        if (called.number == Named("pow").number && (n == 2 || (n == 3 && x[2].is_none())))
            return settled(arithmetic(Op::Pow, x[0], x[1], false));
        if (called.number == Named("range").number && n != 0 && n <= 2 && two_small(x[0], x[n - 1]))
            return settled(n == 1 ? new_range(0, x[0].int_value().value(), 1) : new_range(x[0].int_value().value(), x[1].int_value().value(), 1));
        Spec s;
        s.name = name;
        s.npos = n;
        s.number = called.number;
        return settled(builtin(s, x, n));
    }
    if (op == Op::CallMethod && args.size() == 3 && name.ends_with("/*") && is_dict(args.begin()[2]) && dict_len(args.begin()[2]) == 0)   // (o.m(*xs) of a generator)
        if (const Site* const s = computed_site(name.substr(0, name.size() - 2)); s != nullptr)
            if (Any r; spread_quick(*s, args.begin()[0], {args.begin()[1]}, r))
                return r;
    if (Any r; op == Op::Builtin && args.size() <= 1 && spread_as_given(name, args.begin(), args.size(), r))
        return r;
    if ((op == Op::Builtin && args.size() != 0 && is_iter(*args.begin()))
        || ((op == Op::Contains || op == Op::NotContains) && is_iter(args.begin()[1])))
        return walked(op, name, args);
    if (Any r; op == Op::Builtin && type_question(name, builtin_number(name), args.begin(), args.size(), r))
        return settled(r);
    return settled(eval(op, name, args));
}
Any type_of_other(Any a)
{
    if (is_dict(a))
        return Any::of_type(&dict_type);
    return is_iter(a) ? run(Op::Builtin, "type", {a}) : Any::of_type(type_of_value(a));
}
bool eq_pair(Any a, Any b, Any c)
{
    if (c.type() == &tuple_type) [[likely]] {
        const auto& y = static_cast<const ListObject<Any>*>(c.object_unchecked())->items;
        if (y.size() != 2)
            return false;
        int same = plain_same(a, y[0]);
        if (same == 1)
            same = plain_same(b, y[1]);
        if (same >= 0) [[likely]]
            return same != 0;
    }
    return eq(box(std::pair<Any, Any>{a, b}), c);
}
Any zip_of(Any a, Any b)
{
    const auto plain = [](const Any& x) { return is_own_list(x) || x.type() == &tuple_type; };
    if (!plain(a) || !plain(b))
        return run(Op::Builtin, "zip", {a, b});
    ZipIter* const z = make<ZipIter>();
    z->a = stored_new(z, a);
    z->b = stored_new(z, b);
    return settled(Any::of_object(&ZipIter::descriptor, static_cast<Object*>(static_cast<DynIterator*>(z))));
}
// a key that is to be kept: a pair that a loop lends, copied
static Any key_kept(const Any& key)
{
    const PairView* const v = lending_view;
    if (v == nullptr || key.type() != &tuple_type || key.object_unchecked() != v->pair.object_unchecked()) [[likely]]
        return key;
    return tuple_any(list<Any>{view_item(key, 0), view_item(key, 1)});
}
// d[key] op= v for the dict d in one look, where the value there and v are small ints, or (`counts`) none is there and v is
// one: false is any other case, with nothing done
static bool add_in_place(const Any& d, const Any& key, const Any& v, bool counts)
{
    AnyTable* const t = own_table(d);
    if (t == nullptr || !two_small(v, v))
        return false;
    const Place p = place_of(*t, key);
    if (p.at == AnyTable::ask || (p.at < 0 && !counts))
        return false;
    if (p.at < 0)
        return put_at(*t, p, key_kept(key), v), true;
    const Any was = t->entries[static_cast<std::size_t>(p.at)].value;
    if (!two_small(was, v))
        return false;
    return put_at(*t, p, key, Any::of_int(was.int_value() + v.int_value())), true;
}
void aug_item(Op op, Any o, Any key, Any v)
{
    if (op == Op::IAdd && add_in_place(o, key, v, false)) [[likely]]
        return settle();
    Context& c = ctx();
    shadow::Roots<Any, Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, o);
    shadow::root<1>(roots, v);
    key = before_own_code(key);
    shadow::root<2>(roots, key);
    Any item = getitem(o, key);
    if (raised())
        return;
    item = op == Op::IAdd ? iadd(item, v) : op == Op::ISub ? isub(item, v) : arith(op, item, v);
    if (!raised())
        setitem(o, key, item);
}
// x < y for a heap, in `r`: false where it is asked of the program's code, which may change the heap
SNK_AT_ONCE bool heap_before(const Any& x, const Any& y, bool& r)
{
    if (two_small(x, y)) [[likely]] {
        r = x.int_value().value() < y.int_value().value();
        return true;
    }
    int less = 0;
    if (!plain_order(x, y, less))
        return false;
    r = less < 0;
    return true;
}
// _siftdown() and _siftup() of stdlib/_dyn_heapq.py over a list of dynamic code: false, with nothing done, for another list.
// The item on its way is put down where a comparison runs the program's code, and at the end.
bool heap_down(Any heap, Int start, Int at, bool most)
{
    if (!is_own_list(heap))
        return false;
    const list<Any> l = list_of(heap);
    const Int size = l.size();
    if (at >= size)
        return raise_kind(FaultKind::IndexError, "index out of range"), true;
    std::int64_t pos = at.value();
    Any x = l[Int(pos)];
    bool held = false;
    while (pos > start.value()) {
        const std::int64_t parent = (pos - 1) >> 1;
        Any y = l[Int(parent)];
        bool before = false;
        if (!(most ? heap_before(y, x, before) : heap_before(x, y, before))) {
            if (held)
                l.set(Int(pos), x);
            held = false;
            before = most ? compares(Op::Lt, y, x) : compares(Op::Lt, x, y);
            if (raised())
                return true;
            if (l.size() != size)
                return raise_kind(FaultKind::RuntimeError, "list changed size during iteration"), true;
            x = l[Int(pos)];
            y = l[Int(parent)];
        }
        if (!before)
            break;
        l.set(Int(pos), y);
        held = true;
        pos = parent;
    }
    if (held)
        l.set(Int(pos), x);
    return true;
}
bool heap_up(Any heap, Int at, bool most)
{
    if (!is_own_list(heap))
        return false;
    const list<Any> l = list_of(heap);
    const Int size = l.size();
    if (at >= size)
        return raise_kind(FaultKind::IndexError, "index out of range"), true;
    const std::int64_t end = size.value();
    std::int64_t pos = at.value();
    Any x = l[Int(pos)];
    bool held = false;
    while (pos < end >> 1) {
        // the smaller child (the larger, of a maxheap) goes up
        std::int64_t child = 2 * pos + 1;
        Any y = l[Int(child)];
        if (child + 1 < end) {
            const Any z = l[Int(child + 1)];
            bool first = false;
            if (!(most ? heap_before(z, y, first) : heap_before(y, z, first))) {
                if (held)
                    l.set(Int(pos), x);
                held = false;
                first = most ? compares(Op::Lt, z, y) : compares(Op::Lt, y, z);
                if (raised())
                    return true;
                if (l.size() != size)
                    return raise_kind(FaultKind::RuntimeError, "list changed size during iteration"), true;
                x = l[Int(pos)];
                child += !first;
                y = l[Int(child)];
            } else if (!first) {
                child++;
                y = z;
            }
        }
        l.set(Int(pos), y);
        held = true;
        pos = child;
    }
    if (held)
        l.set(Int(pos), x);
    return heap_down(heap, at, Int(pos), most);
}
namespace {
bool StarIter::next(Any& out)
{
    stop = nullptr;
    Any given;
    if (!next_of(it, given))
        return false;
    if (given.type() == &tuple_type && is_func(f)) [[likely]] {
        const LargeFrame frame(0);
        if (!frame.in())
            return false;
        const auto& items = items_in(given)->items;
        out = call_function(func_obj(f), items.begin(), items.size(), nullptr, 0, true);
        if (raised_is<StopIteration>())
            return detail::function_stopped(this, stop);
        return !raised();
    }
    // (a list may be changed by what is called: its items now)
    const list<Any> own = given.type() == &tuple_type ? list_of(given) : values_of(given);
    if (raised())
        return false;
    Spec s;
    s.npos = own.object()->items.size();
    out = call_spec(f, s, items_of(own));
    if (raised_is<StopIteration>())
        return detail::function_stopped(this, stop);
    return !raised();
}

bool ChainIter::next(Any& out)
{
    while (!its.is_none()) {
        if (now.is_none()) {
            Any x;
            if (!next_of(its, x)) {
                its = Any();
                return false;
            }
            const Any made = make_iter(x);
            if (raised()) {   // (as CPython's, it has ended then)
                its = Any();
                return false;
            }
            now = stored(this, made);
        }
        if (next_of(now, out))
            return true;
        if (raised())
            return false;
        now = Any();
    }
    return false;
}

bool LongestIter::next(Any& out)
{
    if (left == 0)
        return false;
    const list<Any> l = list_of(its);
    list<Any> values;
    const std::int64_t n = l.size().value();
    for (std::int64_t i = 0; i < n; i++) {
        Any v = fill;
        if (const Any it = l[Int(i)]; !it.is_none() && !next_of(it, v)) {
            if (raised()) {
                left = 0;
                return false;
            }
            l.set(Int(i), Any());
            v = fill;
            if (--left == 0)
                return false;
        }
        values.append(v);
    }
    out = tuple_any(values);
    return true;
}
}  // namespace
Any starmap_of(Any f, Any xs)
{
    StarIter* const it = make<StarIter>();
    it->f = stored_new(it, f);
    it->it = stored_new(it, make_iter(xs));
    return settled(raised() ? Any() : iter_any(it));
}
Any chain_of(Any xs)
{
    ChainIter* const it = make<ChainIter>();
    it->its = stored_new(it, make_iter(xs));
    return settled(raised() ? Any() : iter_any(it));
}
Any zip_longest_of(Any xs, Any fill)
{
    list<Any> its;
    for (const Any& x : list_of(xs)) {
        its.append(make_iter(x));
        if (raised())
            return settled(Any());
    }
    LongestIter* const it = make<LongestIter>();
    it->its = stored_new(it, list_any(its));
    it->fill = stored_new(it, fill);
    it->left = its.size().value();
    return settled(iter_any(it));
}
void bump(Any d, Any key, Any v)
{
    if (add_in_place(d, key, v, true)) [[likely]]
        return settle();
    Context& c = ctx();
    shadow::Roots<Any, Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, d);
    shadow::root<1>(roots, v);
    key = before_own_code(key);
    shadow::root<2>(roots, key);
    const std::optional<Any> was = dict_find(d, key);
    if (raised())
        return;
    const Any sum = iadd(was ? *was : Any::of_int(Int(0)), v);
    if (!raised())
        dict_set(d, key, sum);
}
namespace {
constinit thread_local const Descriptor* with_vars[8] = {};
const Descriptor*& vars_place(const Descriptor* d) { return with_vars[(reinterpret_cast<std::uintptr_t>(d) >> 4) % std::size(with_vars)]; }
}  // namespace
bool has_vars(Any x) { return x.kind() == Kind::Class && vars_place(x.type()) == x.type(); }
void note_vars(Any x)
{
    if (x.kind() == Kind::Class)
        vars_place(x.type()) = x.type();
}
namespace {
constinit thread_local const Descriptor* ordered_vars[8] = {};
const Descriptor*& ordered_place(const Descriptor* d) { return ordered_vars[(reinterpret_cast<std::uintptr_t>(d) >> 4) % std::size(ordered_vars)]; }
bool only_fields(const Any& x)   // (an attribute that was set later stands after the fields, wherever it was first set)
{
    if (x.kind() != Kind::Class)
        return false;
    const Any* const extra = extras_of(x);
    return extra == nullptr || extra->is_none();
}
}  // namespace
Any known_vars(Any x)
{
    if (!only_fields(x) || ordered_place(x.type()) != x.type())
        return Any();
    struct To {
        Any dict;
        bool own = false;
    } to{box_adict(ADict())};
    const auto status = reflect::vars_into(x.object(), [](void* p, const str& k, const Any& v) {
        To& t = *static_cast<To*>(p);
        t.own = t.own || k.view().starts_with("_snk_");
        dict_set(t.dict, of_str(k), v);
    }, &to, read_field);
    return status == reflect::Status::ok && !to.own ? to.dict : Any();
}
void note_ordered(Any x)
{
    if (only_fields(x))
        ordered_place(x.type()) = x.type();
}
bool module_is(Any cls, str name)
{
    if (cls.kind() != Kind::Type)
        return false;
    const char* const m = cls.type_value()->module;
    return (m != nullptr ? std::string_view(m) : std::string_view("builtins")) == name.view();
}
bool own_names(Any d)
{
    const AnyTable* const t = own_table(d);
    if (t == nullptr)
        return true;
    for (const auto& e : t->entries)   // (nothing was taken out of it)
        if (e.key.a.type() == &StrObject::descriptor && str_of(e.key.a).view().starts_with("_snk_"))
            return true;
    return false;
}
bool set_vars(Any of, Any d)
{
    Context& c = ctx();
    shadow::Roots<Any, Any, Any> roots{c};
    const shadow::Unlink unlink{c, roots.prev};
    shadow::root<0>(roots, of);
    shadow::root<1>(roots, d);
    if (own_table(d) == nullptr) {   // (another kind of dict, a dict[str, Any] that typed code has)
        const list<Any> keys = dict_list(d, 0);
        const Any held = list_any(keys);
        shadow::root<2>(roots, held);   // (setattr() may collect, and run a setter of the program's)
        // (by index: a collection in a setter may move the list's block, docs/design/moving_young.md)
        const Int n = keys.size();
        for (Int i = 0; i < n; i += 1) {
            const Any k = keys[i];
            const std::optional<Any> value = dict_find(d, k);
            if (value)   // (a setter may have taken it out)
                (void)run(Op::Builtin, "setattr", {of, k, *value});
            if (raised())
                return true;
        }
        return true;
    }
    // (asked anew at each step: a setter of the program's may change it)
    for (std::size_t i = 0;; i++) {
        const AnyTable* const t = own_table(d);
        if (t == nullptr || i >= t->entries.size())
            return true;
        const auto& e = t->entries[i];
        if (!e.live)
            continue;
        const Any key = e.key.a, value = e.value;
        if (key.type() != &StrObject::descriptor || !object_setattr(of, str_of(key).view(), value))
            (void)run(Op::Builtin, "setattr", {of, key, value});
        if (raised())
            return true;
    }
}
// x looked for in c by its table (1: there, 0: not), or -1: by the operation
int in_table(const Any& x, const Any& c)
{
    if (const AnyTable* const t = own_table(c))
        if (const Place p = place_of(*t, x); p.at != AnyTable::ask) [[likely]]
            return p.at >= 0 ? 1 : 0;
    return -1;
}
// ... in a set, a small int or a str, whose hashes run no code of the program's
int in_set(const Any& x, const Any& c)
{
    if (c.type() != &SetObj::descriptor || !(two_small(x, x) || x.type() == &StrObject::descriptor))
        return -1;
    SetObj* const s = set_write(c);
    return s == nullptr ? -1 : set_peek(s, x, py_hash(x, nullptr));
}
bool quick_contains(const Any& x, const Any& c, bool& out)
{
    std::int64_t n, k;
    if (!quick_length(c, n) || !quick_small(x, k))
        return false;
    for (std::int64_t i = 0; i < n; ++i) {
        const Any& v = quick_part(c, i);
        if (std::int64_t w; quick_small(v, w)) [[likely]] {
            if (w == k)
                return out = true;
        } else if (!v.is_none() && v.type() != &StrObject::descriptor) {
            return false;
        }
    }
    out = false;
    return true;
}
bool is_in(Any x, Any c)
{
    if (bool in; quick_contains(x, c, in))
        return in;
    if (const int in = in_table(x, c); in >= 0) [[likely]]
        return in != 0;
    if (const int in = in_set(x, c); in >= 0)
        return in != 0;
    return run(Op::Contains, "", {x, c}).bool_value();
}
bool is_not_in(Any x, Any c)
{
    if (bool in; quick_contains(x, c, in))
        return !in;
    if (const int in = in_table(x, c); in >= 0) [[likely]]
        return in == 0;
    if (const int in = in_set(x, c); in >= 0)
        return in == 0;
    return run(Op::NotContains, "", {x, c}).bool_value();
}
namespace {
Any display_dict(const Any* entries, std::size_t n)
{
    ADict d;
    d.display(static_cast<std::int64_t>(n / 2), [&](std::int64_t i) { return AnyKey{entries[2 * i]}; }, [&](std::int64_t i) { return entries[2 * i + 1]; });
    return box_adict(d);
}
}  // namespace
bool displays::in_display(Display what, Any x, const Any* keys, std::size_t n)
{
    const shadow::Kept<Any> kept_x(x);
    Any c;
    if (what == Display::list) {
        list<Any> made;
        for (std::size_t i = 0; i < n; ++i)
            made.append(keys[i]);
        c = box(made);
    } else if (what == Display::set) {
        SetObj* const made = new_set();
        for (std::size_t i = 0; i < n; ++i)
            set_add(made, keys[i]);
        c = set_any(made);
    } else {
        ADict d;
        for (std::size_t i = 0; i < n; ++i)
            d.set(AnyKey{keys[i]}, Any());
        c = box_adict(d);
    }
    const shadow::Kept<Any> kept(c);
    return is_in(x, c);
}
Any displays::display_item(Any x, const Any* entries, std::size_t n)
{
    const shadow::Kept<Any> kept_x(x);
    const Any d = display_dict(entries, n);
    const shadow::Kept<Any> kept(d);
    return getitem(d, x);
}
Any displays::display_get(Any x, Any otherwise, const Any* entries, std::size_t n)
{
    const shadow::Kept<Any> kept_x(x), kept_other(otherwise);
    const Any d = display_dict(entries, n);
    const shadow::Kept<Any> kept(d);
    const Any args[] = {x, otherwise};
    return dict_method(d, "get", args, 2);
}
Any int_text(const Any& a) { return settled(box(str(to_text(a.int_value())))); }
Any str_text(Any a) { return a.type() == &StrObject::descriptor ? a : is_index(a) ? int_text(a) : run(Op::Str, "", {a}); }
Any plain_text(Any a) { return a.type() == &StrObject::descriptor ? a : is_index(a) ? int_text(a) : run(Op::Format, "", {a}); }
Any repr_text(Any a)
{
    if (a.type() == &StrObject::descriptor)
        return settled(box(repr(str::of_object(static_cast<StrObject*>(a.object_unchecked())))));
    return is_index(a) ? int_text(a) : run(Op::Repr, "", {a});
}
Any id_of(Any a) { return a.object() == nullptr || is_iter(a) ? run(Op::Builtin, "id", {a}) : Any::of_int(id_number(identity(a))); }
Any getslice(Any o, Any from, Any to, Any step)
{
    const Any x[4] = {o, from, to, step};
    if (Any r; plain_slice(x, r)) [[likely]]
        return settled(r);
    return run(Op::GetSlice, "", {o, from, to, step});
}
void setslice(Any o, Any from, Any to, Any step, Any v)
{
    const Any x[5] = {o, from, to, step, v};
    if (plain_set_slice(x)) [[likely]]
        return settle();
    (void)run(Op::SetSlice, "", {o, from, to, step, v});
}

bool as_bool(const Any& a) { return a.kind() == Kind::Bool ? a.bool_value() : truth_value(a); }
Int as_int(const Any& a) { return int_val(a); }
double as_float(const Any& a) { return float_of(a); }
str as_str(const Any& a) { return str_of(a); }

std::pair<Any, Any> as_pair(const Any& a)
{
    if (raised())   // (the unpacking's error: a is no tuple)
        return {};
    const list<Any> items = items_here(a) ? list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())) : list_of(a);
    return {items[Int(0)], items[Int(1)]};
}

Any tuple_sized(const Any& a, std::int64_t n, const char* type)
{
    if (is_tuple(a))
        if (const list<Any> items = list_of(a); items.size().value() == n)
            return tuple_any(items);
    return expected(a, type), Any();
}
bool is_any_tuple(const Any& a) { return is_tuple(a); }

Any item(const Any& a, std::int64_t i)
{
    if (raised())
        return Any();
    return (items_here(a) ? list<Any>::of_object(static_cast<ListObject<Any>*>(a.object_unchecked())) : list_of(a))[Int(i)];
}

Int to_int(const Any& a)
{
    if (Any x; !is_intlike(a) && enum_prim(a, false, x))
        return int_val(x);
    if (!is_intlike(a))
        return expected(a, "int"), Int(0);
    return int_val(a);
}
void note_rounded([[maybe_unused]] Int n, [[maybe_unused]] double x)
{
#if defined(SNAKEHEAD_VM_LOADING)
    if (n.is_small() && std::abs(n.value()) <= std::int64_t{1} << 53) [[likely]]
        return;
    if (raised() || equal(Any::of_int(n), Any::of_float(x)))
        return;
    std::string was, now;
    repr_into(was, Any::of_int(n));
    repr_into(now, Any::of_float(x));
    snakehead::loading::note_refused("the int " + was + " given for a float, which cannot hold it: typed code gets " + now);
#endif
}
double to_float(const Any& a)
{
    if (Any x; !is_num(a) && (enum_prim(a, false, x) || held_value(a, "float", x)))
        return float_of(x);
    if (!is_num(a))
        return expected(a, "float"), 0.0;
    const double x = float_of(a);
    if (a.kind() != Kind::Float)
        note_rounded(int_val(a), x);
    return x;
}
bool to_bool(const Any& a)
{
    if (a.kind() != Kind::Bool)
        return expected(a, "bool"), false;
    return a.bool_value();
}
str to_str(const Any& a)
{
    if (Any x; a.kind() != Kind::Str && enum_prim(a, true, x))
        return str_of(x);
    if (a.kind() != Kind::Str)
        return expected(a, "str"), str();
    return str_of(a);
}
bytes to_bytes(const Any& a)
{
    if (Any x; !is_bytes(a) && held_value(a, "bytes", x))
        return to_bytes(x);
    if (!is_bytes(a))
        return expected(a, "bytes"), bytes();
    return bytes::of_object(static_cast<BytesObject*>(a.object()));
}
bytes to_bytes_taken(const Any& a)
{
    if (is_bytes(a))
        return bytes::of_object(static_cast<BytesObject*>(a.object()));
    if (is_bytearray(a))
        return bytes(byte_view(a));
    if (is_array(a))
        return array_bytes(a);
    return type_error(std::string("a bytes-like object is required, not '") + tp_name(a) + "'"), bytes();
}
bytearray to_bytearray(const Any& a)
{
    if (!is_bytearray(a))
        return expected(a, "bytearray"), bytearray();
    return bytearray::of_object(static_cast<ByteArrayObject*>(a.object()));
}
ArrayObject* to_array_object(const Any& a, bool floats)
{
    auto* const o = is_array(a) ? static_cast<ArrayObject*>(a.object()) : nullptr;
    if (o == nullptr || (o->code == 'f' || o->code == 'd') != floats)
        return expected(a, floats ? "array[float]" : "array[int]"), nullptr;
    return o;
}
void expected(const Any& a, const char* type)
{
    if (raised())   // (a is what an operation that raised gave)
        return;
#if defined(SNAKEHEAD_VM_LOADING)
    snakehead::loading::note_hint(type, type_name(a));
#endif
    detail::raise_narrowed_type(detail::NarrowForm::narrowed, nullptr, type, nullptr, 0, type_name(a));
}

list<Any> to_list(const Any& a)
{
    if (!is_list(a))
        return expected(a, "list[Any]"), list<Any>();
    if (a.type() == &FieldList::descriptor)
        return shared_list(a);
    return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
}
tuple_of<Any> to_tuple(const Any& a)
{
    if (!is_tuple(a))
        return expected(a, "tuple[Any, ...]"), unfilled<tuple_of<Any>>();
    return tuple_of<Any>(list_of(a));
}
template <class T, class F>
list<T> items_copy(const list<Any>& from, const char* type, F convert)
{
    const list<T> out = from.size() == 0 ? list<T>() : list<T>::with_room(static_cast<std::size_t>(from.size().value()));
    for (const Any& x : from) {
        if constexpr (std::is_same_v<T, double>)
            if (x.type() == &float_type) [[likely]] {
                out.append(x.float_value());
                continue;
            }
        if constexpr (std::is_same_v<T, Int>)
            if (two_small(x, x)) [[likely]] {
                out.append(x.int_value());
                continue;
            }
        bool ok = false;
        T v = convert(x, ok);
        if (!ok)
            return expected(list_any(from), type), unfilled<list<T>>();
        if (raised())   // (an int no float holds)
            return unfilled<list<T>>();
        out.append(v);
    }
    return out;
}
// a list of dynamic code where a list[T] is expected: a copy, each element converted
template <class T, class F>
list<T> list_copy(const Any& a, const char* type, F convert)
{
    if (!is_list(a))
        return expected(a, type), unfilled<list<T>>();
    if (Object* const same = typed_list<T>(a); same != nullptr)
        return list<T>::of_object(static_cast<ListObject<T>*>(same));
    if (!kinds_fit<T>(left_of(a))) [[unlikely]]
        return held_others(type), unfilled<list<T>>();
    return items_copy<T>(list_of(a), type, convert);
}

list<Int> to_list_int(const Any& a)
{
    return list_copy<Int>(a, "list[int]", [](const Any& x, bool& ok) { ok = is_intlike(x) && x.kind() != Kind::Bool;   // (a bool is no int here)
        return ok ? int_val(x) : Int(0); });
}
list<double> to_list_float(const Any& a)
{
    return list_copy<double>(a, "list[float]", [](const Any& x, bool& ok) { ok = is_num(x); return ok ? to_float(x) : 0.0; });
}
// list(x) as a list[T]: the items of a list or a tuple from where they are
template <class T, class F>
list<T> items_given(const Any& x, const char* type, F convert)
{
    if (items_here(x) && !is_lent(x.object_unchecked()))
        return items_copy<T>(list<Any>::of_object(static_cast<ListObject<Any>*>(x.object_unchecked())), type, convert);
    const Any made = run(Op::Builtin, "list", {x});
    return raised() ? unfilled<list<T>>() : list_copy<T>(made, type, convert);
}
list<double> given_floats(const Any& x) { return items_given<double>(x, "list[float]", [](const Any& v, bool& ok) { ok = is_num(v); return ok ? to_float(v) : 0.0; }); }
list<Int> given_ints(const Any& x) { return items_given<Int>(x, "list[int]", [](const Any& v, bool& ok) { ok = is_intlike(v); return ok ? int_val(v) : Int(0); }); }
list<str> given_strs(const Any& x) { return items_given<str>(x, "list[str]", [](const Any& v, bool& ok) { ok = v.kind() == Kind::Str; return ok ? str_of(v) : str(); }); }
list<bool> to_list_bool(const Any& a)
{
    return list_copy<bool>(a, "list[bool]", [](const Any& x, bool& ok) { ok = x.kind() == Kind::Bool; return ok && x.bool_value(); });
}
list<str> to_list_str(const Any& a)
{
    return list_copy<str>(a, "list[str]", [](const Any& x, bool& ok) { ok = x.kind() == Kind::Str; return ok ? str_of(x) : str(); });
}

static dict<str, Any> strs_dict(const Any& a, bool take)
{
    if (!own_dict(a)) {   // (asked first: another thread may make it a dict[str, Any] meanwhile, and not the other way)
        if (const auto strs = strs_of(a))
            return *strs;
        return expected(a, "dict[str, Any]"), unfilled<dict<str, Any>>();
    }
    dict<str, Any> out;
    if (Any bad; !take_strs(a, take, &out, &bad))
        detail::raise_narrowed_type(detail::NarrowForm::narrowed, "a key", "str", nullptr, 0, type_name(bad));
    return out;
}
// -- typed dicts and sets --
const GcType TypedTable::gc_type = heap_type<TypedTable>();
const Descriptor TypedTable::descriptor = detail::runtime_descriptor<TypedTable>("dict", Kind::Dict);
// (an object says itself which it is: the VM in a program has it without its Any)
static constexpr GcType table_like(const Descriptor* d)
{
    GcType t = heap_type<TypedTable>();
    t.extension = d;
    return t;
}
static const GcType typed_set_gc = table_like(&TypedTable::set_type), typed_frozenset_gc = table_like(&TypedTable::frozenset_type);
const Descriptor TypedTable::set_type{"set", nullptr, &typed_set_gc, nullptr, 0, Kind::Set, 0, object_offset_of<TypedTable>};
const Descriptor TypedTable::frozenset_type{"frozenset", nullptr, &typed_frozenset_gc, nullptr, 0, Kind::Class, 0, object_offset_of<TypedTable>};
Any typed_table(TableOf what, Object* of, const TableKind* kind, const char* text)
{
    TypedTable* const t = make<TypedTable>();
    t->of = stored_new(t, of);
    t->kind = kind;
    t->text = text;
    const Descriptor* const d = what == TableOf::Dict ? &TypedTable::descriptor : what == TableOf::Set ? &TypedTable::set_type : &TypedTable::frozenset_type;
    t->type = d->type;
    return Any::of_object(d, t);
}
Object* table_of_type(const Any& a, const Descriptor* type, std::uint64_t nones)
{
    const TypedTable* const t = is_dict(a) || is_set(a) ? typed_of(a) : nullptr;
    return t != nullptr && t->kind->type == type && t->kind->nones == nones ? t->of : nullptr;
}
int KeyOf<Int>::of(const Any& x, Int& out)
{
    if (is_intlike(x))
        return out = int_val(x), 1;
    if (x.kind() == Kind::Float) {
        const double v = x.float_value();
        if (!std::isfinite(v) || v != std::floor(v))
            return 0;
        return out = snakehead::to_int(v), 1;
    }
    return known(x) ? 0 : -1;
}
int KeyOf<double>::of(const Any& x, double& out)
{
    if (is_intlike(x)) {   // (an int that no float is equals none)
        out = float_of(x);
        if (raised())
            return take_raised(), 0;
        return std::isfinite(out) && snakehead::to_int(out) == int_val(x) ? 1 : 0;
    }
    if (x.kind() == Kind::Float)
        return out = x.float_value(), 1;
    return known(x) ? 0 : -1;
}
list<Any> parts_of(const Any& a, int what) { return is_dict(a) ? dict_list(a, what) : list_of(a); }
bool is_frozen_set(const Any& a) { return is_set(a) && is_frozenset(a); }
bool dict_given(const Any& a, list<Any>& out)
{
    if (!is_dict(a))
        return false;
    for (const Any& kv : dict_list(a, 2)) {
        out.append(list_of(kv)[Int(0)]);
        out.append(list_of(kv)[Int(1)]);
    }
    return true;
}
bool set_given(const Any& a, bool frozen, list<Any>& out, std::vector<SlotGiven>& slots)
{
    if (!is_set(a) || is_frozenset(a) != frozen)
        return false;
    for (;;) {
        SetObj* const s = set_read(a);
        const LockedRead hold(s);
        if (s->gone_to() != nullptr)   // (typed code took it meanwhile)
            continue;
        for (const SetSlot& e : s->table) {
            slots.push_back({e.hash, e.live() ? 1 : e.empty() ? 0 : 2});
            if (e.live())
                out.append(e.key);
        }
        return true;
    }
}
bool become(const Any& a, const Any& typed, const list<Any>& was, bool same)
{
    auto* const t = static_cast<TypedTable*>(typed.object());
    const TypedTable* const other = typed_of(a);
    if (other != nullptr && other->kind->type == t->kind->type && other->kind->nones == t->kind->nones)
        return false;   // (another thread gave it as the same type meanwhile: the caller finds that one)
    if (other != nullptr || strs_of(a))
        return refusal(std::string("typed code takes this ") + type_name(a) + " as " + t->text + ", and other typed code holds it as " + (other != nullptr ? other->text : "dict[str, Any]")
                       + " (give one of them a copy)"), false;
    if (!same)
        return refusal(std::string("typed code keeps or changes this ") + type_name(a) + " as " + t->text + ", which makes floats of the ints in it (write them as floats, or give it a copy)"), false;
    const auto kept = [&](std::int64_t i, const Any& x) { return i < was.size().value() && was[Int(i)].type() == x.type() && was[Int(i)].same_bits(x); };
    if (is_set(a))
        return on_set(a, either{[&](SetObj* s) {
                                    const LockedWrite hold(s);
                                    std::int64_t i = 0;
                                    for (const SetSlot& e : s->table)
                                        if (e.live() && !kept(i++, e.key))
                                            return false;
                                    if (i != was.size().value() || s->gone_to() != nullptr)
                                        return false;
                                    *t->kind->finger(t->of) = static_cast<std::uint32_t>(s->finger);
                                    s->word().store(stored(s, static_cast<Object*>(t)), std::memory_order_release);
                                    table_reset(s, 8);
                                    s->fill = s->used = 0;
                                    return true;
                                },
                                [](TypedTable*) { return false; }});
    return on_dict(a, either{[&](const ADict& d) {
                                 auto* const old = d.object();
                                 const LockedWrite hold(old);
                                 std::int64_t i = 0;
                                 for (const auto& e : old->table.entries)
                                     if (e.live) {
                                         if (!kept(i, e.key.a) || !kept(i + 1, e.value))
                                             return false;
                                         i += 2;
                                     }
                                 if (i != was.size().value() || old->successor.word().load(std::memory_order_relaxed) != nullptr)
                                     return false;
                                 old->successor.word().store(stored(old, static_cast<Object*>(t)), std::memory_order_release);
                                 old->table.clear();
                                 return true;
                             },
                             [](const dict<str, Any>&) { return false; }, [](TypedTable*) { return false; }});
}
dict<str, Any> to_dict(const Any& a) { return strs_dict(a, true); }
dict<str, Any> to_dict_read(const Any& a) { return strs_dict(a, false); }

}  // namespace snakehead::dyn

namespace snakehead::dyn {

static std::vector<std::pair<const Descriptor*, Any (*)()>>& blanks()
{
    static std::vector<std::pair<const Descriptor*, Any (*)()>> all;
    return all;
}
bool register_blank(const Descriptor* type, Any (*blank)())
{
    blanks().emplace_back(type, blank);
    return true;
}
Any blank_registered(const Descriptor* type)
{
    for (const auto& [t, blank] : blanks())
        if (t == type)
            return blank();
    return Any();
}
static PickledClass* pickled_classes = nullptr;
bool register_pickled(PickledClass* c)
{
    c->next = pickled_classes;
    pickled_classes = c;
    return true;
}

}  // namespace snakehead::dyn

namespace snakehead::pickle {

using namespace dyn;

Any classes()
{
    list<Any> out;
    for (const PickledClass* c = pickled_classes; c != nullptr; c = c->next)
        out.append(Any::of_type(c->table->type));
    return list_any(out);
}

Any blank(const Any& type)
{
    for (const PickledClass* c = pickled_classes; c != nullptr; c = c->next)
        if (type.kind() == Kind::Type && c->table->type == type.type_value())
            return c->blank();
    return Any();
}

Any facts(const Any& type)
{
    if (type.kind() != Kind::Type || table_of(type.type_value()) == nullptr)
        return Any();
    std::vector<const ClassTable*> chain;
    bool exception = false;
    for (const Descriptor* d = type.type_value(); d != nullptr; d = d->base) {
        exception = exception || d == &BaseException::descriptor;
        if (const ClassTable* t = table_of(d))
            chain.push_back(t);
    }
    const std::uint8_t made = chain.front()->generated;
    list<Any> out;
    out.append(of_str(str(std::string_view(exception ? "exception" : (made & data_tuple_bit) != 0 ? "namedtuple" : (made & no_dict) != 0 ? "slots" : type.type_value()->kind == Kind::Value ? "value" : (made & data_frozen) != 0 ? "frozen" : "object"))));
    std::string special;
    for (const ClassTable* t : chain) {
        for (std::uint16_t i = 0; i < t->nmethods; i++)
            if (std::string_view(t->methods[i].name).starts_with("__"))
                special += std::string(t->methods[i].name) + " ";
            else if (std::string_view(t->methods[i].name) == "_snk_make")   // (Syntax.New_method)
                special += "__new__ ";
        for (std::uint16_t i = 0; i < t->nattrs; i++)
            if (std::string_view(t->attrs[i].name) == "__slots__")
                special += "__slots__ ";
            else if (t->attrs[i].set == &property_set)
                special += "=" + std::string(t->attrs[i].name) + " ";
    }
    out.append(of_str(str(std::string_view(special))));
    std::string modules;
    for (const ClassTable* t : chain)
        modules += type_attr_module(t->type).text() + " ";
    out.append(of_str(str(std::string_view(modules))));
    std::string held;
    for (const PickledClass* c = pickled_classes; c != nullptr; c = c->next)
        if (*c->held != 0 && std::find(chain.begin(), chain.end(), c->table) != chain.end())
            held += std::string(c->held) + ";";
    out.append(of_str(str(std::string_view(held))));
    for (auto t = chain.rbegin(); t != chain.rend(); ++t)
        for (std::uint16_t i = 0; i < (*t)->nfields; i++) {
            out.append(of_str(str((*t)->fields[i].name)));
            out.append(Any::of_bool((*t)->fields[i].has == nullptr));
        }
    return list_any(out);
}

// -- plain values (stdlib/pickle.py's _Writer and _Reader do the same for every value, and say what is wrong) --

namespace {
// The library's datetime.date, where the program has it
const Descriptor* date_type()
{
    for (const PickledClass* c = pickled_classes; c != nullptr; c = c->next)
        if (const Descriptor* const d = c->table->type; d->module != nullptr && std::string_view(d->module) == "datetime" && std::string_view(d->name) == "datetime.date")
            return d;
    return nullptr;
}

bool in_program(std::string_view modules, std::string_view module)
{
    for (std::size_t at = 0; at <= modules.size();) {
        const std::size_t end = std::min(modules.find(' ', at), modules.size());
        if (modules.substr(at, end - at) == module)
            return true;
        at = end + 1;
    }
    return false;
}
// A class of the program's modules whose objects are nothing but their attributes: `plain` is false where pickle.py's _Class
// refuses them, or they are written in another way
struct PlainClass {
    const Descriptor* type;
    const PickledClass* made = nullptr;
    bool plain;
    std::string module, name;
    std::vector<const Field*> fields;
    PlainClass(const Descriptor* t, std::string_view modules) : type(t) { plain = look(modules); }

private:
    bool look(std::string_view modules)
    {
        for (const Descriptor* d = type; d != nullptr; d = d->base) {
            if (d == &BaseException::descriptor)
                return false;
            const ClassTable* const t = table_of(d);
            if (t == nullptr)
                continue;
            if ((t->generated & (data_tuple_bit | no_dict)) != 0)
                return false;
            if (const std::string of = type_attr_module(d).text(); of != "abc" && !in_program(modules, of))
                return false;
            for (std::uint16_t i = 0; i < t->nmethods; i++)
                for (const std::string_view special : {"__reduce__", "__reduce_ex__", "__getstate__", "__setstate__", "__getnewargs__", "__getnewargs_ex__", "__getinitargs__",
                                                       "__new__", "__slots__", "__setattr__", "__getattr__", "__getattribute__", "__del__", "__fspath__"})
                    if (special == t->methods[i].name)
                        return false;
            for (std::uint16_t i = 0; i < t->nattrs; i++)
                if (std::string_view(t->attrs[i].name) == "__slots__")
                    return false;
            for (std::uint16_t i = 0; i < t->nfields; i++)
                fields.push_back(&t->fields[i]);
        }
        if (Any members; type->kind == Kind::Value || enum_members(Any::of_type(type), members))
            return false;
        module = type_attr_module(type).text();
        name = type_attr_qualname(type).text();
        if (name.find("<locals>") != std::string::npos)
            return false;
        int named = 0;   // (a class defined again has its name)
        for (const PickledClass* p = pickled_classes; p != nullptr; p = p->next)
            if (p->table->type == type || (type_attr_qualname(p->table->type).view() == name && type_attr_module(p->table->type).view() == module)) {
                named++;
                made = p;
            }
        return named == 1;
    }
};

// A stream of protocol 4 or 5 of a value made of None, bools, ints, floats, strs, bytes, dates, lists, tuples, dicts, sets and objects of
// the program's plain classes. No code of the program's runs, and nothing is collected, so that every object stays where it is and is
// known by its address.
class PlainWriter : public PlainText {
public:
    PlainWriter(int protocol, std::string_view modules) : PlainText(protocol), modules_(modules), date_(date_type()) {}
    bool value(const Any& a, int depth)   // false: a value that it does not take
    {
        if (buf_.size() >= frame_target)
            commit_frame();
        if (a.type() == &StrObject::descriptor) {
            const std::string_view t = str_of(a).view();
            const Object* const o = t.empty() ? empty(0) : a.object();
            if (!known(o)) {
                sized(t, '\x8c', 'X', '\x8d');
                memoize(o);
            }
            return true;
        } else if (a.type() == &int_type) {
            integer(a.int_value());
            return true;
        } else if (a.is_none()) {
            buf_ += 'N';
            return true;
        } else if (a.type() == &bool_type) {
            buf_ += a.bool_value() ? '\x88' : '\x89';
            return true;
        } else if (a.type() == &float_type) {
            const auto bits = std::bit_cast<std::uint64_t>(a.float_value());
            buf_ += 'G';
            for (int i = 56; i >= 0; i -= 8)
                buf_ += static_cast<char>(bits >> i & 0xFF);
            return true;
        } else if (depth == 0) {
            return false;
        } else if (a.type() == &tuple_type) {
            return tuple(a, depth);
        } else if (is_own_list(a)) {
            if (known(a.object()))
                return true;
            const list<Any> items = list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())).stable();
            buf_ += ']';
            memoize(a.object());
            const std::int64_t n = items.size().value();
            return batches(n, 1, 'a', 'e', [&](std::int64_t i) { return value(items[Int(i)], depth - 1); });
        } else if (const AnyTable* const t = own_table(a)) {
            if (known(a.object()))
                return true;
            buf_ += '}';
            memoize(a.object());
            std::size_t at = 0;
            return batches(t->used, 2, 's', 'u', [&](std::int64_t) {
                while (!t->entries[at].live)
                    at++;
                const auto& e = t->entries[at++];
                return value(e.key.a, depth - 1) && value(e.value, depth - 1);
            });
        } else if (a.kind() == Kind::Class) {
            return a.type() == date_ ? date(a, date_) : object(a, depth);
        } else if (is_field_list(a)) {
            if (known(identity(a)))
                return true;
            buf_ += ']';
            memoize(identity(a));
            Any item;
            return batches(seq_size(a), 1, 'a', 'e', [&](std::int64_t i) {
                bool there = false;
                return (typed_item(a, i, item, there) ? there : own_items(a).read_at(i, item)) && !raised() && value(item, depth - 1);
            });
        } else if (a.type() == &TypedTable::descriptor) {
            const TypedTable* const t = static_cast<const TypedTable*>(a.object());
            if (known(identity(a)))
                return true;
            buf_ += '}';
            memoize(identity(a));
            std::int64_t at = 0;
            return batches(t->kind->size(t->of), 2, 's', 'u', [&](std::int64_t) {
                Any key, v;
                const std::int64_t places = t->kind->places(t->of);
                while (at < places && !t->kind->entry(t->of, at, &key, &v))
                    at++;
                return at++ < places && !raised() && value(key, depth - 1) && value(v, depth - 1);
            });
        } else if (is_set(a)) {
            return set(a, depth);
        } else if (a.type() == &BytesObject::descriptor) {
            const std::string_view t = byte_view(a);
            const Object* const o = t.empty() ? empty(1) : a.object();
            if (!known(o)) {
                sized(t, 'C', 'B', '\x8e');
                memoize(o);
            }
            return true;
        }
        return false;
    }
private:
    bool tuple(const Any& a, int depth)
    {
        const auto& items = static_cast<const ListObject<Any>*>(a.object())->items;
        const std::size_t n = items.size();
        if (n == 0) {
            buf_ += ')';
            return true;
        }
        if (known(a.object()))
            return true;
        if (n > 3)
            buf_ += '(';
        for (std::size_t i = 0; i < n; i++)
            if (!value(items[i], depth - 1))
                return false;
        if (find(a.object()) >= 0)   // (it holds itself)
            return false;
        buf_ += n > 3 ? 't' : static_cast<char>(0x84 + n);
        memoize(a.object());
        return true;
    }

    bool set(const Any& a, int depth)
    {
        if (known(identity(a)))
            return true;
        const list<Any> items = values_of(a);
        const std::int64_t n = items.size().value();
        const auto each = [&](std::int64_t i) { return value(items[Int(i)], depth - 1); };
        if (raised())
            return false;
        if (is_frozenset(a)) {
            buf_ += '(';
            for (std::int64_t i = 0; i < n; i++)
                if (!each(i))
                    return false;
            if (find(identity(a)) >= 0)   // (it holds itself)
                return false;
            buf_ += '\x91';
            memoize(identity(a));
            return true;
        }
        buf_ += '\x8f';
        memoize(identity(a));
        if (n == 0)
            return true;
        std::int64_t i = 0;
        for (bool full = true; full;) {   // (after a full one another, of none at the end)
            const std::int64_t end = std::min(i + batch, n);
            full = end - i == batch;
            buf_ += '(';
            for (; i < end; i++)
                if (!each(i))
                    return false;
            buf_ += '\x90';
        }
        return true;
    }

    // -- objects of the program's classes, as object.__reduce_ex__() has them: the class, no arguments, and the attributes --
    // One address for each name, as CPython's interned strs of attributes, classes and modules
    const Object* name_key(std::string_view name)
    {
        for (const auto& n : names_)
            if (n->text == name)
                return reinterpret_cast<const Object*>(n.get());
        names_.push_back(std::make_unique<Name>(Name{std::string(name)}));
        return reinterpret_cast<const Object*>(names_.back().get());
    }
    void name(std::string_view text)
    {
        if (buf_.size() >= frame_target)
            commit_frame();
        const Object* const o = text.empty() ? empty(0) : name_key(text);
        if (!known(o)) {
            sized(text, '\x8c', 'X', '\x8d');
            memoize(o);
        }
    }
    const PlainClass& class_of(const Descriptor* type)
    {
        for (const auto& c : classes_)
            if (c->type == type)
                return *c;
        classes_.push_back(std::make_unique<PlainClass>(type, modules_));
        return *classes_.back();
    }
    bool object(const Any& a, int depth)
    {
        const PlainClass& c = class_of(a.type());
        if (!c.plain || raised())
            return false;
        if (known(a.object()))
            return true;
        // (a refusal of its attributes is pickle.py's to say)
        const Any state = vars_dict(a, {});
        if (raised()) {
            (void)take_raised();
            return false;
        }
        const AnyTable* const t = own_table(state);
        if (t == nullptr)
            return false;
        if (const auto* const cls = reinterpret_cast<const Object*>(c.type); !known(cls)) {
            name(c.module);
            name(c.name);
            buf_ += '\x93';
            memoize(cls);
        }
        buf_ += ")\x81";
        memoize(a.object());
        if (t->used == 0)
            return true;
        if (buf_.size() >= frame_target)
            commit_frame();
        buf_ += '}';
        memoize(nullptr);
        std::size_t at = 0;
        const bool written = batches(t->used, 2, 's', 'u', [&](std::int64_t) {
            while (!t->entries[at].live)
                at++;
            const auto& e = t->entries[at++];
            const std::string_view attribute = str_of(e.key.a).view();
            if (attribute.starts_with("_snk_") || find_field(a, attribute) == nullptr)
                return false;
            name(attribute);
            return value(e.value, depth - 1);
        });
        buf_ += 'b';
        return written;
    }

    // datetime.date, called with its four bytes
    bool date(const Any& a, const Descriptor* d)
    {
        if (known(a.object()))
            return true;
        const Unrooted held;
        const Any fields[3] = {getattr("year"_site, a), getattr("month"_site, a), getattr("day"_site, a)};
        std::int64_t of[3];
        for (int i = 0; i < 3; i++) {
            if (!is_index(fields[i]))
                return false;
            of[i] = fields[i].int_value().value();
        }
        const auto* const cls = reinterpret_cast<const Object*>(d);
        if (!known(cls)) {
            for (const std::string_view name : {std::string_view("datetime"), std::string_view("date")}) {
                sized(name, '\x8c', 'X', '\x8d');
                memoize(nullptr);
            }
            buf_ += '\x93';
            memoize(cls);
        }
        const char four[4] = {static_cast<char>(of[0] >> 8), static_cast<char>(of[0]), static_cast<char>(of[1]), static_cast<char>(of[2])};
        sized(std::string_view(four, 4), 'C', 'B', '\x8e');
        memoize(nullptr);
        buf_ += '\x85';
        memoize(nullptr);
        buf_ += 'R';
        memoize(a.object());
        return true;
    }

    struct alignas(16) Name {
        std::string text;
    };
    std::vector<std::unique_ptr<Name>> names_;
    std::vector<std::unique_ptr<PlainClass>> classes_;
    std::string_view modules_;
    const Descriptor* date_;
};

// The value of such a stream (and of protocols 2 and 3), with the opcodes that CPython writes for it; an empty optional where
// it has another opcode or is not well formed, which pickle.py then reads from the start
std::optional<Any> plain_read(std::string_view data, std::string_view modules)
{
    const Unrooted held;   // (a date's __init__ runs, and what is made is in these alone)
    std::vector<Any> stack, memo;
    std::vector<std::size_t> marks;
    stack.reserve(64);
    memo.reserve(64);
    std::vector<std::unique_ptr<PlainClass>> classes;
    std::vector<const Object*> open;   // the objects made that have no attributes yet: the last ones first
    // A list, a dict, a set or a tuple that the stream refers to again, and one that went into an attribute whose hint gives
    // its items' types: one that is both may have to be two, which is pickle.py's to say (docs/design/pickle.md, "One object in two places")
    std::unordered_set<const Object*> again, taken;
    const auto holds = [](const Any& v) {
        return v.type() == &ListObject<Any>::descriptor || v.type() == &tuple_type || v.type() == &DictObject<AnyKey, Any>::descriptor || v.kind() == Kind::Set;
    };
    // v goes into such an attribute: false where a part of it is elsewhere too
    const auto take = [&](const Any& v) {
        if (!holds(v))
            return true;
        std::vector<Any> todo{v};
        while (!todo.empty()) {
            const Any x = todo.back();
            todo.pop_back();
            if (!holds(x))
                continue;
            if (again.contains(x.object()) || !taken.insert(x.object()).second)
                return false;
            if (const AnyTable* const t = own_table(x)) {
                for (std::size_t i = 0, n = static_cast<std::size_t>(t->used); n != 0; i++)
                    if (t->entries[i].live)
                        todo.push_back(t->entries[i].value), n--;
            } else if (x.type() == &ListObject<Any>::descriptor || x.type() == &tuple_type) {
                for (const Any& y : list_of(x))
                    todo.push_back(y);
            }
        }
        return true;
    };
    const char* p = data.data();
    const char* const end = p + data.size();
    const auto left = [&] { return static_cast<std::uint64_t>(end - p); };
    const auto floor = [&] { return marks.empty() ? std::size_t{0} : marks.back(); };   // (what is above the last mark)
    const auto tuple_of_top = [&](std::size_t n) {
        const Any t = tuple_any(list<Any>());
        if (n != 0)
            static_cast<ListObject<Any>*>(t.object())->items.assign(stack.data() + (stack.size() - n), stack.data() + stack.size());
        stack.resize(stack.size() - n);
        stack.push_back(t);
    };
    const auto is_key = [](const Any& k) {
        std::int64_t h;
        return k.is_none() || k.type() == &bool_type || k.type() == &float_type || plain_hash(k, h);
    };
    while (p != end) {
        const auto op = static_cast<unsigned char>(*p++);
        switch (op) {
        case 0x80:   // PROTO
            if (left() < 1 || static_cast<unsigned char>(*p++) > 5)
                return std::nullopt;
            break;
        case 0x95:   // FRAME
            if (left() < 8 || number_at(p, 8) > left() - 8)
                return std::nullopt;
            p += 8;
            break;
        case 0x94:   // MEMOIZE
            if (stack.size() <= floor())
                return std::nullopt;
            memo.push_back(stack.back());
            break;
        case 'q': case 'r': {   // BINPUT, LONG_BINPUT
            const int n = op == 'q' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || stack.size() <= floor() || number_at(p, n) != memo.size())
                return std::nullopt;
            p += n;
            memo.push_back(stack.back());
            break;
        }
        case 'h': case 'j': {   // BINGET, LONG_BINGET
            const int n = op == 'h' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || number_at(p, n) >= memo.size())
                return std::nullopt;
            stack.push_back(memo[number_at(p, n)]);
            p += n;
            if (holds(stack.back())) {
                if (taken.contains(stack.back().object()))
                    return std::nullopt;
                again.insert(stack.back().object());
            }
            break;
        }
        case 'K': case 'M': case 'J': {   // BININT1, BININT2, BININT
            const int n = op == 'K' ? 1 : op == 'M' ? 2 : 4;
            if (left() < static_cast<std::uint64_t>(n))
                return std::nullopt;
            const std::uint64_t v = number_at(p, n);
            p += n;
            stack.push_back(Any::of_int(Int(op == 'J' ? static_cast<std::int64_t>(static_cast<std::int32_t>(v)) : static_cast<std::int64_t>(v))));
            break;
        }
        case 0x8a: {   // LONG1
            if (left() < 1 || left() - 1 < static_cast<unsigned char>(*p))
                return std::nullopt;
            const auto n = static_cast<unsigned char>(*p++);
            stack.push_back(Any::of_int(n == 0 ? Int(0) : int_from_bytes(ByteView{reinterpret_cast<const unsigned char*>(p), n}, "little", true)));
            p += n;
            break;
        }
        case 'G': {   // BINFLOAT
            if (left() < 8)
                return std::nullopt;
            std::uint64_t bits = 0;
            for (int i = 0; i < 8; i++)
                bits = bits << 8 | static_cast<unsigned char>(*p++);
            stack.push_back(Any::of_float(std::bit_cast<double>(bits)));
            break;
        }
        case 'N': stack.push_back(Any()); break;
        case 0x88: case 0x89: stack.push_back(Any::of_bool(op == 0x88)); break;
        case 0x8c: case 'X': case 'C': case 'B': {   // SHORT_BINUNICODE, BINUNICODE, SHORT_BINBYTES, BINBYTES
            const int n = op == 0x8c || op == 'C' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || number_at(p, n) > left() - static_cast<std::uint64_t>(n))
                return std::nullopt;
            const std::string_view t(p + n, static_cast<std::size_t>(number_at(p, n)));
            p += static_cast<std::size_t>(n) + t.size();
            if (op == 'C' || op == 'B') {
                if (p == end)   // (nothing is left for STOP: pickle.py's to say)
                    return std::nullopt;
                stack.push_back(box(bytes(t)));
            } else {
                if (!utf8_or_surrogates(t))
                    return std::nullopt;
                stack.push_back(box(str(t)));
            }
            break;
        }
        case ']': stack.push_back(list_any(list<Any>())); break;
        case '}': stack.push_back(box_adict(ADict())); break;
        case ')': tuple_of_top(0); break;
        case '(': marks.push_back(stack.size()); break;
        case 0x85: case 0x86: case 0x87:   // TUPLE1, TUPLE2, TUPLE3
            if (stack.size() < floor() + (op - 0x84u))
                return std::nullopt;
            tuple_of_top(op - 0x84u);
            break;
        case 't': case 'e': case 'u': case 'a': case 's': {   // TUPLE, APPENDS, SETITEMS, APPEND, SETITEM
            const bool marked = op == 't' || op == 'e' || op == 'u';
            if (marked && marks.empty())
                return std::nullopt;
            const std::size_t from = marked ? marks.back() : stack.size() - (op == 'a' ? 1 : 2);
            if (marked)
                marks.pop_back();
            if (op == 't') {
                tuple_of_top(stack.size() - from);
                break;
            }
            if (from > stack.size() || from <= floor())
                return std::nullopt;
            const Any to = stack[from - 1];
            if (op == 'e' || op == 'a') {
                if (to.type() != &ListObject<Any>::descriptor)
                    return std::nullopt;
                const list<Any> items = list<Any>::of_object(static_cast<ListObject<Any>*>(to.object()));
                for (std::size_t i = from; i < stack.size(); i++)
                    items.append(stack[i]);
            } else {
                if (to.type() != &DictObject<AnyKey, Any>::descriptor || (stack.size() - from) % 2 != 0)
                    return std::nullopt;
                for (std::size_t i = from; i < stack.size(); i += 2) {
                    if (!is_key(stack[i]))
                        return std::nullopt;
                    dict_set(to, stack[i], stack[i + 1]);
                }
            }
            stack.resize(from);
            break;
        }
        case 0x93: {   // STACK_GLOBAL
            if (stack.size() < floor() + 2)
                return std::nullopt;
            const Any module = stack[stack.size() - 2], name = stack.back();
            const Descriptor* const d = module.type() == &StrObject::descriptor && name.type() == &StrObject::descriptor
                                                && str_of(module).view() == "datetime" && str_of(name).view() == "date" ? date_type() : nullptr;
            if (d != nullptr) {
                stack.resize(stack.size() - 2);
                stack.push_back(Any::of_type(d));
                break;
            }
            if (module.type() != &StrObject::descriptor || name.type() != &StrObject::descriptor)
                return std::nullopt;
            const PickledClass* found = nullptr;
            for (const PickledClass* c = pickled_classes; c != nullptr && found == nullptr; c = c->next)
                if (type_attr_qualname(c->table->type).view() == str_of(name).view() && type_attr_module(c->table->type).view() == str_of(module).view())
                    found = c;
            if (found == nullptr)
                return std::nullopt;
            if (std::none_of(classes.begin(), classes.end(), [&](const auto& c) { return c->type == found->table->type; }))
                classes.push_back(std::make_unique<PlainClass>(found->table->type, modules));
            stack.resize(stack.size() - 2);
            stack.push_back(Any::of_type(found->table->type));
            break;
        }
        case 0x81: {   // NEWOBJ: of a plain class, whose objects take no arguments
            if (stack.size() < floor() + 2)
                return std::nullopt;
            const Any cls = stack[stack.size() - 2], given = stack.back();
            const auto c = std::find_if(classes.begin(), classes.end(), [&](const auto& k) { return cls.kind() == Kind::Type && k->type == cls.type_value(); });
            if (c == classes.end() || !(*c)->plain || given.type() != &tuple_type || list_of(given).size() != 0)
                return std::nullopt;
            const Any made = (*c)->made->blank();
            if (raised() || made.kind() != Kind::Class)
                return std::nullopt;
            open.push_back(made.object());
            stack.resize(stack.size() - 2);
            stack.push_back(made);
            break;
        }
        case 'b': {   // BUILD: the attributes of an object that has none yet, each a field of its class and no field left out
            if (stack.size() < floor() + 2)
                return std::nullopt;
            const Any state = stack.back(), x = stack[stack.size() - 2];
            const AnyTable* const t = own_table(state);
            const auto at = std::find(open.rbegin(), open.rend(), x.object());
            if (t == nullptr || x.kind() != Kind::Class || at == open.rend())
                return std::nullopt;
            open.erase(std::next(at).base());
            const PlainClass& c = **std::find_if(classes.begin(), classes.end(), [&](const auto& k) { return k->type == x.type(); });
            std::size_t set = 0;
            for (std::size_t i = 0, n = static_cast<std::size_t>(t->used); n != 0; i++) {
                const auto& e = t->entries[i];
                if (!e.live)
                    continue;
                n--;
                if (e.key.a.type() != &StrObject::descriptor)
                    return std::nullopt;
                const std::string_view name = str_of(e.key.a).view();
                auto f = c.fields.begin() + static_cast<std::ptrdiff_t>(std::min(i, c.fields.size()));   // (most are in the fields' order)
                if (f == c.fields.end() || name != (*f)->name)
                    f = std::find_if(c.fields.begin(), c.fields.end(), [&](const Field* k) { return name == k->name; });
                if (f == c.fields.end() || name.starts_with("_snk_") || ((*f)->set == nullptr && (*f)->slot == nullptr))
                    return std::nullopt;
                if ((*f)->slot == nullptr && !take(e.value))
                    return std::nullopt;
                if (holds(e.value))
                    hand_list(nullptr, -100, ctx().level);
                field_set(*f, x.object(), e.value);
                snakehead::handed_now = 0;
                if (raised()) {   // (a value that the hint does not take)
                    (void)take_raised();
                    return std::nullopt;
                }
                set += (*f)->has == nullptr;
            }
            if (set != static_cast<std::size_t>(std::count_if(c.fields.begin(), c.fields.end(), [](const Field* k) { return k->has == nullptr; })))
                return std::nullopt;
            stack.pop_back();
            break;
        }
        case 'R': {   // REDUCE
            if (stack.size() < floor() + 2)
                return std::nullopt;
            const Any func = stack[stack.size() - 2], given = stack.back();
            if (func.kind() != Kind::Type || func.type_value() != date_type() || given.type() != &tuple_type || list_of(given).size() != 1)
                return std::nullopt;
            const Any four = list_of(given)[Int(0)];
            if (four.type() != &BytesObject::descriptor || byte_view(four).size() != 4)
                return std::nullopt;
            const auto* const b = reinterpret_cast<const unsigned char*>(byte_view(four).data());
            const int year = b[0] << 8 | b[1], month = b[2], day = b[3];
            if (year < 1 || year > 9999 || month < 1 || month > 12 || day < 1 || day > 28)   // (another day: pickle.py's to ask)
                return std::nullopt;
            const Any args[3] = {Any::of_int(year), Any::of_int(month), Any::of_int(day)};
            const Any made = call_value(func, "", args, 3);
            if (raised())
                return std::nullopt;
            stack.resize(stack.size() - 2);
            stack.push_back(made);
            break;
        }
        case '.':
            if (stack.size() <= floor() || !open.empty())
                return std::nullopt;
            return stack.back();
        default: return std::nullopt;
        }
    }
    return std::nullopt;
}
}  // namespace

Any plain_dumps(const Any& v, const Int& protocol, const str& modules)
{
    const Unrooted held;   // (what an object's attributes are read into is new)
    PlainWriter w(static_cast<int>(protocol.value()), modules.view());
    return w.value(v, deepest) ? settled(box(bytes(w.finish()))) : Any();
}
Any plain_loads(const bytes& data, const str& modules)
{
    const std::optional<Any> v = plain_read(data.view(), modules.view());
    return v && !raised() ? settled(list_any(list<Any>{*v})) : Any();
}

}  // namespace snakehead::pickle

namespace snakehead::detail {

bool exit_suppresses(BaseException* e, const Any& result) { return e != nullptr && dyn::as_bool(result); }

}  // namespace snakehead::detail

// -- a program's functions and classes by name (program.hpp) ----------------------------------

namespace snakehead::registry {

namespace {

// The arguments in one array, those given by name last, as dynamic code's calls have them
struct Given {
    Any values[dyn::max_params];
    std::string_view names[dyn::max_params];
    std::size_t npos = 0, nnamed = 0;
    Given(Args args, NamedArgs named)
    {
        if (args.size() + named.size() > dyn::max_params) {
            dyn::type_error("a host's call gives at most 16 arguments");
            return;
        }
        for (const Any& a : args)
            values[npos++] = a;
        for (const Named& n : named) {
            names[nnamed] = n.name;
            values[npos + nnamed++] = n.value;
        }
    }
};

// Whether a start() has run: before it the modules' variables hold nothing yet
std::atomic<bool> started = false;
bool check_started()
{
    if (!started.load(std::memory_order_relaxed)) [[unlikely]]
        return raise_kind(FaultKind::RuntimeError, "a host starts a program (snakehead::registry::start) before it calls it by name"), false;
    return true;
}

void refuse(const std::string& what, const char* why)
{
    dyn::type_error(what + " cannot be reached by name: " + (why != nullptr ? why : "it has none"));
}

// The registered class of o's or the nearest above it with a member `name`, and which it is
struct Found {
    const Class* c = nullptr;
    int method = -1, field = -1, property = -1;
};
Found find(const Program& p, const Any& v, std::string_view name)
{
    for (const Descriptor* d = v.object() != nullptr ? v.type() : nullptr; d != nullptr; d = d->base) {
        const Class* c = p.class_of(d);
        if (c == nullptr || c->table == nullptr)
            continue;
        const dyn::ClassTable& t = *c->table;
        for (int i = 0; i < t.nmethods; i++)
            if (name == t.methods[i].name)
                return {c, i, -1, -1};
        for (int i = 0; i < t.nfields; i++)
            if (name == t.fields[i].name)
                return {c, -1, i, -1};
        for (int i = 0; i < t.nattrs; i++)
            if (name == t.attrs[i].name)
                return {c, -1, -1, i};
    }
    return {};
}
void no_attribute(const Any& v, std::string_view name)
{
    raise_built(FaultKind::AttributeError, [&] {
        return std::string("'") + type_attr_name(v.type()).text() + "' object has no attribute '" + std::string(name) + "'";
    });
}
std::string member_name(const Found& f, std::string_view name) { return std::string(f.c->name) + "." + std::string(name); }

// The class whose name is the part of `name` after its module's
template <class T>
const T* find_in(const T* of, std::uint16_t n, std::string_view name)
{
    for (std::uint16_t i = 0; i < n; i++)
        if (name == of[i].name)
            return &of[i];
    return nullptr;
}
// "a.b.C" as the module "a.b" and "C"
struct Dotted {
    std::string_view module, name;
    explicit Dotted(std::string_view s)
    {
        const std::size_t k = s.rfind('.');
        if (k != std::string_view::npos)
            module = s.substr(0, k), name = s.substr(k + 1);
    }
};

}  // namespace

std::string Program::misfit() const
{
    if (version != registry::version)
        return "the program's record is of version " + std::to_string(version) + ", this host's of version " + std::to_string(registry::version);
    static constexpr const char* names[] = {"Program", "Module", "Class", "Function", "ClassTable", "Method", "Field", "Param", "Any"};
    for (std::size_t i = 0; i < std::size(names); i++)
        if (sizes[i] != record_sizes[i])
            return std::string("the program's ") + names[i] + " record has " + std::to_string(sizes[i]) + " bytes, this host's " + std::to_string(record_sizes[i]);
    return {};
}

const Module* Program::find_module(std::string_view name) const
{
    for (std::uint16_t i = 0; i < nmodules; i++)
        if (name == modules[i]->name)
            return modules[i];
    return nullptr;
}
const Class* Program::find_class(std::string_view name) const
{
    const Dotted d(name);
    const Module* m = find_module(d.module);
    return m == nullptr ? nullptr : find_in(m->classes, m->nclasses, d.name);
}
const Function* Program::find_function(std::string_view name) const
{
    const Dotted d(name);
    const Module* m = find_module(d.module);
    return m == nullptr ? nullptr : find_in(m->functions, m->nfunctions, d.name);
}
const Class* Program::class_of(const Descriptor* d) const
{
    for (std::uint16_t i = 0; i < nmodules; i++)
        for (std::uint16_t k = 0; k < modules[i]->nclasses; k++)
            if (modules[i]->classes[k].type == d && d != nullptr)
                return &modules[i]->classes[k];
    return nullptr;
}
const Class* Program::class_of(const Object* o) const { return class_of(descriptor_of(o)); }

Outcome start(const Program& p)
{
    return enter([&] {
        started.store(true, std::memory_order_relaxed);
        for (std::uint16_t i = 0; i < p.nmodules; i++) {
            if (p.modules[i]->start != nullptr)
                p.modules[i]->start();
            if (raised())
                return;
        }
    });
}

Result call(const Function& f, Args args, NamedArgs named)
{
    Result r;
    r.outcome = enter([&] {
        if (f.call == nullptr)
            return refuse(std::string(f.name) + "()", f.refused);
        const Given g(args, named);
        if (raised() || !check_started())
            return;
        const recursion_guard depth;   // (a call from inside a script's call of the host counts as one)
        if (!depth)
            return;
        Any bound[dyn::max_params];
        dyn::bind_args(f.name, f.params, f.nparams, 0, g.values, g.npos, g.names, g.nnamed, bound);
        if (raised())
            return;
        const Any v = f.call(bound);
        if (!raised())
            r.value = v;
    });
    return r;
}

Result make(const Class& c, Args args, NamedArgs named)
{
    Result r;
    r.outcome = enter([&] {
        if (c.refused != nullptr && std::string_view(c.refused).starts_with("Can't instantiate"))   // (CPython's text)
            return dyn::type_error(c.refused);
        if (c.table == nullptr || c.table->make == nullptr)
            return refuse(std::string("making a ") + c.name, c.refused);
        const Given g(args, named);
        if (raised() || !check_started())
            return;
        const recursion_guard depth;   // (a call from inside a script's call of the host counts as one)
        if (!depth)
            return;
        const dyn::ClassTable& t = *c.table;
        const std::string shown = t.init_name;
        if (g.nnamed == 0 && g.npos != 0 && dyn::keeps_arguments(t)) {
            if (const Any v = dyn::exception_of(t, g.values, g.npos); !raised())
                r.value = v;
            return;
        }
        if (g.npos + g.nnamed != 0 && t.ninit == 0 && !shown.ends_with("__"))
            return dyn::type_error(shown + "() takes no arguments");
        Any bound[dyn::max_params];
        dyn::bind_args(shown, t.init_params, t.ninit, 1, g.values, g.npos, g.names, g.nnamed, bound);
        if (raised())
            return;
        const Any v = t.make(bound);
        if (!raised())
            r.value = v;
    });
    return r;
}

Result call_method(const Program& p, const Self& self, std::string_view name, Args args, NamedArgs named)
{
    Result r;
    r.outcome = enter([&] {
        const Found f = find(p, self.value, name);
        if (f.c == nullptr)
            return no_attribute(self.value, name);
        if (f.method < 0)
            return dyn::type_error(member_name(f, name) + " is no method");
        const dyn::Method& m = f.c->table->methods[f.method];
        if (m.call == nullptr)
            return refuse(member_name(f, name) + "()", f.c->method_refused[f.method]);
        const Given g(args, named);
        if (raised() || !check_started())
            return;
        const recursion_guard depth;   // (a call from inside a script's call of the host counts as one)
        if (!depth)
            return;
        Any bound[dyn::max_params];
        dyn::bind_args(member_name(f, name), m.params, m.nparams, 1, g.values, g.npos, g.names, g.nnamed, bound, m.class_level);
        if (raised())
            return;
        const Any v = m.call(self.value.object(), bound);
        if (!raised())
            r.value = v;
    });
    return r;
}

Result get(const Program& p, const Self& self, std::string_view name)
{
    Result r;
    r.outcome = enter([&] {
        const Found f = find(p, self.value, name);
        if (f.c == nullptr)
            return no_attribute(self.value, name);
        if (f.method >= 0)
            return dyn::type_error(member_name(f, name) + " is a method: a host calls it (call_method)");
        const dyn::Field& a = f.field >= 0 ? f.c->table->fields[f.field] : f.c->table->attrs[f.property];
        const recursion_guard depth;
        if (!depth)
            return;
        if (const char* why = f.field >= 0 ? f.c->field_refused[f.field] : f.c->property_refused[f.property]; why != nullptr)
            return refuse(member_name(f, name), why);
        if (a.has != nullptr && !a.has(self.value.object()))
            return no_attribute(self.value, name);
        const Any v = dyn::field_get(&a, self.value.object());
        if (!raised())
            r.value = v;
    });
    return r;
}

Outcome set(const Program& p, const Self& self, std::string_view name, const Any& value)
{
    return enter([&] {
        const Found f = find(p, self.value, name);
        if (f.c == nullptr)
            return no_attribute(self.value, name);
        if (f.field < 0)
            return dyn::type_error(member_name(f, name) + " is no field: it cannot be set by name");
        const dyn::Field& a = f.c->table->fields[f.field];
        if (a.set == nullptr && a.slot == nullptr)
            return refuse(member_name(f, name), f.c->field_refused[f.field] != nullptr ? f.c->field_refused[f.field] : "its type is only read by name yet");
        dyn::field_set(&a, self.value.object(), value);
    });
}

}  // namespace snakehead::registry

#if defined(SNAKEHEAD_VM_BORDER)   // (a program that holds the VM)
#include "../vm/border_runtime.inc"
#endif
