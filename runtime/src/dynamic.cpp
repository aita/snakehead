// SPDX-License-Identifier: MIT
// Dynamic code's operations on the values every engine shares (snakehead/dynamic.hpp).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/dynamic.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>

#include "snakehead/builtins.hpp"
#include "snakehead/modules.hpp"
#endif

namespace snakehead {
std::string any_repr_text(const Any& a);   // errors.cpp
}

namespace snakehead::dyn {

namespace {

bool is_num(const Any& a) { const Kind k = a.kind(); return k == Kind::Int || k == Kind::Bool || k == Kind::Float; }
bool is_intlike(const Any& a) { const Kind k = a.kind(); return k == Kind::Int || k == Kind::Bool; }
std::int64_t int_of(const Any& a) { return a.kind() == Kind::Bool ? (a.bool_value() ? 1 : 0) : a.int_value(); }
double float_of(const Any& a) { return a.kind() == Kind::Float ? a.float_value() : static_cast<double>(int_of(a)); }
str str_of(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }
Any of_str(const str& s) { return box(s); }

[[noreturn]] void type_error(std::string message)
{
    fault_built(FaultKind::TypeError, [&] { return message; });
}

std::string quoted(const Any& a) { return std::string("'") + type_name(a) + "'"; }

// int ** int: an int for a non-negative exponent (wrapped as every product is), a float for a
// negative one, as in CPython
Any int_pow(std::int64_t a, std::int64_t n)
{
    if (n < 0)
        return Any::of_float(fpow(static_cast<double>(a), static_cast<double>(n)));
    return Any::of_int(ipow(Int(a), n).value());
}

bool int_binary(Op op, std::int64_t x, std::int64_t y, bool both_bool, Any& out)
{
    const Int a(x), b(y);
    switch (op) {
    case Op::Add: out = Any::of_int((a + b).value()); return true;
    case Op::Sub: out = Any::of_int((a - b).value()); return true;
    case Op::Mul: out = Any::of_int((a * b).value()); return true;
    case Op::TrueDiv: out = Any::of_float(truediv(a, b)); return true;
    case Op::FloorDiv: out = Any::of_int(floordiv(a, b).value()); return true;
    case Op::Mod: out = Any::of_int((a % b).value()); return true;
    case Op::Pow: out = int_pow(x, y); return true;
    case Op::LShift: out = Any::of_int(lshift(a, b).value()); return true;
    case Op::RShift: out = Any::of_int(rshift(a, b).value()); return true;
    // & | ^ of two bools is a bool (True & False is False), as in CPython
    case Op::And: out = both_bool ? Any::of_bool((x & y) != 0) : Any::of_int(x & y); return true;
    case Op::Or: out = both_bool ? Any::of_bool((x | y) != 0) : Any::of_int(x | y); return true;
    case Op::Xor: out = both_bool ? Any::of_bool((x ^ y) != 0) : Any::of_int(x ^ y); return true;
    default: return false;
    }
}

bool float_binary(Op op, double a, double b, Any& out)
{
    switch (op) {
    case Op::Add: out = Any::of_float(a + b); return true;
    case Op::Sub: out = Any::of_float(a - b); return true;
    case Op::Mul: out = Any::of_float(a * b); return true;
    case Op::TrueDiv: out = Any::of_float(div(a, b)); return true;
    case Op::FloorDiv: out = Any::of_float(floordiv(a, b)); return true;
    case Op::Mod: out = Any::of_float(mod(a, b)); return true;
    case Op::Pow: out = Any::of_float(fpow(a, b)); return true;
    default: return false;
    }
}

// -1, 0, 1 for two numbers, 2 when unordered (a nan)
int num_cmp(const Any& a, const Any& b)
{
    if (is_intlike(a) && is_intlike(b)) {
        const std::int64_t x = int_of(a), y = int_of(b);
        return x < y ? -1 : (x > y ? 1 : 0);
    }
    if (is_intlike(a))
        return cmp3_(Int(int_of(a)), b.float_value());
    if (is_intlike(b))
        return cmp3_(a.float_value(), Int(int_of(b)));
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
    default: return type_short_name(a.type());
    }
}

bool known(const Any& a)
{
    const Kind k = a.kind();
    return k == Kind::None || k == Kind::Bool || k == Kind::Int || k == Kind::Float || k == Kind::Str;
}

bool binary(Op op, const Any& a, const Any& b, Any& out)
{
    if (is_num(a) && is_num(b)) {
        if (op == Op::MatMul)
            binary_error(op, a, b);
        if (is_intlike(a) && is_intlike(b)) {
            if (int_binary(op, int_of(a), int_of(b), a.kind() == Kind::Bool && b.kind() == Kind::Bool, out))
                return true;
        }
        else if (float_binary(op, float_of(a), float_of(b), out))
            return true;
        binary_error(op, a, b);
    }
    const bool sa = a.kind() == Kind::Str, sb = b.kind() == Kind::Str;
    if (sa && sb && op == Op::Add) {
        out = of_str(str_of(a) + str_of(b));
        return true;
    }
    if (op == Op::Mul && ((sa && is_intlike(b)) || (sb && is_intlike(a)))) {
        out = of_str(sa ? str_of(a) * Int(int_of(b)) : str_of(b) * Int(int_of(a)));
        return true;
    }
    if (op == Op::Mul && (sa || sb) && known(sa ? b : a))
        type_error(std::string("can't multiply sequence by non-int of type '") + type_name(sa ? b : a) + "'");
    if (sa && op == Op::Add)
        type_error(std::string("can only concatenate str (not \"") + type_name(b) + "\") to str");
    if (sa && op == Op::Mod) {
        if (!known(b))
            return false;   // a tuple of the engine's: it calls percent() with its values
        out = of_str(percent(str_of(a).view(), 1, [&](std::size_t) { return b; },
                             [](std::size_t, bool) { return std::string(); }));
        return true;
    }
    if (!known(a) || !known(b))
        return false;
    binary_error(op, a, b);
}

bool compare(Op op, const Any& a, const Any& b, bool& out)
{
    if (is_num(a) && is_num(b)) {
        out = from_cmp(op, num_cmp(a, b));
        return true;
    }
    if (a.kind() == Kind::Str && b.kind() == Kind::Str) {
        const std::string_view x = str_of(a).view(), y = str_of(b).view();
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
    compare_error(op, a, b);
}

void compare_error(Op op, const Any& a, const Any& b)
{
    type_error(std::string("'") + op_symbol(op) + "' not supported between instances of " + quoted(a) + " and " + quoted(b));
}

bool unary(Op op, const Any& a, Any& out)
{
    const Kind k = a.kind();
    if (!known(a))
        return false;
    switch (op) {
    case Op::Truth:
        out = Any::of_bool(k == Kind::None ? false
                           : k == Kind::Float ? a.float_value() != 0.0
                           : k == Kind::Str ? str_of(a).size().value() != 0
                           : int_of(a) != 0);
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
        type_error(std::string("object of type ") + quoted(a) + " has no len()");
    case Op::Int:
        if (is_intlike(a))
            out = Any::of_int(int_of(a));
        else if (k == Kind::Float)
            out = Any::of_int(snakehead::to_int(a.float_value()).value());
        else if (k == Kind::Str)
            out = Any::of_int(parse_int(str_of(a)).value());
        else
            type_error(std::string("int() argument must be a string, a bytes-like object or a real number, not ") + quoted(a));
        return true;
    case Op::Float:
        if (is_num(a))
            out = Any::of_float(float_of(a));
        else if (k == Kind::Str)
            out = Any::of_float(parse_float(str_of(a)));
        else
            type_error(std::string("float() argument must be a string or a real number, not ") + quoted(a));
        return true;
    case Op::Neg:
    case Op::Pos:
    case Op::Abs:
        if (is_intlike(a)) {
            const Int v(int_of(a));
            out = Any::of_int(op == Op::Neg ? (-v).value() : op == Op::Abs ? abs_int(v).value() : v.value());
            return true;
        }
        if (k == Kind::Float) {
            const double v = a.float_value();
            out = Any::of_float(op == Op::Neg ? -v : op == Op::Abs ? std::fabs(v) : v);
            return true;
        }
        unary_error(op, a);
    case Op::Invert:
        if (is_intlike(a)) {
            out = Any::of_int(~int_of(a));
            return true;
        }
        unary_error(op, a);
    default:
        return false;
    }
}

bool format(const Any& a, std::string_view spec, Any& out)
{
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
        fault(FaultKind::TypeError, "unsupported format string passed to NoneType.__format__");
    default: return false;
    }
}

str percent(std::string_view fmt, std::size_t n, const std::function<Any(std::size_t)>& arg,
            const std::function<std::string(std::size_t, bool)>& text)
{
    std::string out;
    std::size_t next = 0;
    auto take = [&]() -> std::size_t {
        if (next >= n)
            type_error("not enough arguments for format string");
        return next++;
    };
    auto incomplete = [] { fault(FaultKind::ValueError, "incomplete format"); };
    const std::size_t size = fmt.size();
    for (std::size_t i = 0; i < size;) {
        if (fmt[i] != '%') {
            out += fmt[i++];
            continue;
        }
        const std::size_t start = i++;
        if (i >= size)
            incomplete();
        if (fmt[i] == '(')
            type_error("format requires a mapping");
        std::string flags;
        while (i < size && std::string_view("-+ #0").find(fmt[i]) != std::string_view::npos)
            flags += fmt[i++];
        bool left = flags.find('-') != std::string::npos;
        auto number = [&](const char* what) -> std::int64_t {
            if (i < size && fmt[i] == '*') {
                i++;
                const Any w = arg(take());
                if (!is_intlike(w))
                    type_error("* wants int");
                (void)what;
                return int_of(w);
            }
            std::int64_t v = 0;
            bool any = false;
            while (i < size && fmt[i] >= '0' && fmt[i] <= '9') {
                v = v * 10 + (fmt[i++] - '0');
                any = true;
            }
            return any ? v : -1;
        };
        std::int64_t width = number("width");
        if (width < -1 || (width < 0 && i > 0 && fmt[i - 1] == '*')) {
            left = true;
            width = -width;
        }
        std::int64_t prec = -1;
        if (i < size && fmt[i] == '.') {
            i++;
            prec = number("precision");
            if (prec < 0)
                prec = 0;
        }
        while (i < size && (fmt[i] == 'h' || fmt[i] == 'l' || fmt[i] == 'L'))
            i++;
        if (i >= size)
            incomplete();
        const char conv = fmt[i++];
        if (conv == '%') {
            out += '%';
            continue;
        }
        const std::size_t k = take();
        const Any v = arg(k);
        std::string body;
        const auto pad = [&](std::string s) {
            const std::int64_t len = str(std::string_view(s)).size().value();
            if (width > len) {
                const std::string fill(static_cast<std::size_t>(width - len), ' ');
                s = left ? s + fill : fill + s;
            }
            return s;
        };
        auto numeric_spec = [&](char type) {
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
            if (prec >= 0 && std::string_view("eEfFgG").find(type) != std::string_view::npos)
                spec += "." + std::to_string(prec);
            spec += type;
            return spec;
        };
        switch (conv) {
        case 's':
        case 'r':
        case 'a': {
            std::string t;
            if (known(v)) {
                Any r;
                unary(conv == 's' ? Op::Str : Op::Repr, v, r);
                t = std::string(str_of(r).view());
            } else {
                t = text(k, conv != 's');
            }
            if (prec >= 0)
                t = std::string(str(std::string_view(t)).slice(nullptr, Bound(prec), Int(1)).view());
            out += pad(t);
            break;
        }
        case 'd':
        case 'i':
        case 'u': {
            std::int64_t x = 0;
            if (is_intlike(v))
                x = int_of(v);
            else if (v.kind() == Kind::Float) {
                const double f = v.float_value();
                if (std::isnan(f))
                    fault(FaultKind::ValueError, "cannot convert float NaN to integer");
                if (std::isinf(f))
                    fault(FaultKind::OverflowError, "cannot convert float infinity to integer");
                x = static_cast<std::int64_t>(f);
            } else
                type_error(std::string("%") + conv + " format: a real number is required, not " + type_name(v));
            out += std::string(format_int(Int(x), numeric_spec('d')).view());
            break;
        }
        case 'x':
        case 'X':
        case 'o':
            if (!is_intlike(v))
                type_error(std::string("%") + conv + " format: an integer is required, not " + type_name(v));
            out += std::string(format_int(Int(int_of(v)), numeric_spec(conv)).view());
            break;
        case 'e':
        case 'E':
        case 'f':
        case 'F':
        case 'g':
        case 'G':
            if (!is_intlike(v) && v.kind() != Kind::Float)
                type_error(std::string("%") + conv + " format: a real number is required, not " + type_name(v));
            out += std::string(format_float(float_of(v), numeric_spec(conv)).view());
            break;
        case 'c':
            if (is_intlike(v)) {
                const std::int64_t c = int_of(v);
                if (c < 0 || c > 0x10FFFF)
                    fault(FaultKind::OverflowError, "%c arg not in range(0x110000)");
                out += pad(std::string(chr(Int(c)).view()));
            } else if (v.kind() == Kind::Str && str_of(v).size().value() == 1)
                out += pad(std::string(str_of(v).view()));
            else
                type_error(std::string("%c requires an int or a unicode character, not ") + type_name(v));
            break;
        default: {
            char buf[96];
            std::snprintf(buf, sizeof buf, "unsupported format character '%c' (0x%x) at index %zu", conv,
                          static_cast<unsigned>(static_cast<unsigned char>(conv)), i - 1);
            (void)start;
            fault_message(FaultKind::ValueError, buf, std::strlen(buf));
        }
        }
    }
    if (next < n)
        type_error("not all arguments converted during string formatting");
    return str(std::string_view(out));
}

bool getitem(const Any& a, const Any& key, Any& out)
{
    if (a.kind() == Kind::Str) {
        if (!is_intlike(key))
            type_error(std::string("string indices must be integers, not ") + quoted(key));
        out = of_str(str_of(a)[Int(int_of(key))]);
        return true;
    }
    if (!known(a))
        return false;
    not_subscriptable(a);
}

bool contains(const Any& a, const Any& x, bool& out)
{
    if (a.kind() == Kind::Str) {
        if (x.kind() != Kind::Str)
            type_error(std::string("'in <string>' requires string as left operand, not ") + type_name(x));
        out = str_of(a).contains(str_of(x));
        return true;
    }
    if (!known(a))
        return false;
    not_container(a);
}

void binary_error(Op op, const Any& a, const Any& b)
{
    type_error(std::string("unsupported operand type(s) for ") + op_symbol(op) + ": " + quoted(a) + " and " + quoted(b));
}

void unary_error(Op op, const Any& a)
{
    if (op == Op::Abs)
        type_error(std::string("bad operand type for abs(): ") + quoted(a));
    type_error(std::string("bad operand type for ") + op_symbol(op) + ": " + quoted(a));
}

void attribute_error(const Any& a, std::string_view name)
{
    fault_built(FaultKind::AttributeError, [&] {
        return quoted(a) + " object has no attribute '" + std::string(name) + "'";
    });
}

void not_callable(const Any& a) { type_error(quoted(a) + " object is not callable"); }
void not_subscriptable(const Any& a) { type_error(quoted(a) + " object is not subscriptable"); }
void no_item_assignment(const Any& a) { type_error(quoted(a) + " object does not support item assignment"); }
void not_iterable(const Any& a) { type_error(quoted(a) + " object is not iterable"); }
void not_container(const Any& a) { type_error("argument of type " + quoted(a) + " is not a container or iterable"); }


// -- the C++ path's engine ------------------------------------------------------------------

namespace {

const Descriptor* list_desc() { return &ListObject<Any>::descriptor; }
const Descriptor* dict_desc() { return &DictObject<str, Any>::descriptor; }
bool is_list(const Any& a) { return a.type() == list_desc(); }
bool is_dict(const Any& a) { return a.type() == dict_desc(); }
list<Any> list_of(const Any& a) { return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())); }
dict<str, Any> dict_of(const Any& a) { return dict<str, Any>::of_object(static_cast<DictObject<str, Any>*>(a.object())); }

[[noreturn]] void not_yet(std::string what)
{
    type_error(what + " does not run on the C++ path yet (snakehead vm runs it)");
}

[[noreturn]] void expected(const Any& a, const char* type)
{
    detail::narrowed_type_fault(detail::NarrowForm::narrowed, nullptr, type, nullptr, 0, type_name(a));
}

bool equal(const Any& a, const Any& b)
{
    bool r = false;
    if (compare(Op::Eq, a, b, r))
        return r;
    if (is_list(a) && is_list(b)) {
        const list<Any> x = list_of(a), y = list_of(b);
        if (x.size() != y.size())
            return false;
        for (std::int64_t i = 0; i < x.size().value(); i++)
            if (!equal(x[Int(i)], y[Int(i)]))
                return false;
        return true;
    }
    if (is_dict(a) && is_dict(b)) {
        const dict<str, Any> x = dict_of(a), y = dict_of(b);
        if (x.size() != y.size())
            return false;
        for (auto [k, v] : x.items()) {
            const Any* w = y.find(k);
            if (w == nullptr || !equal(v, *w))
                return false;
        }
        return true;
    }
    return a.type() == b.type() && a.object() == b.object();   // by identity
}

bool truth(const Any& a)
{
    Any r;
    if (unary(Op::Truth, a, r))
        return r.bool_value();
    if (is_list(a))
        return list_of(a).size() != 0;
    if (is_dict(a))
        return dict_of(a).size() != 0;
    return true;
}

std::int64_t index_in(const Any& key, std::int64_t n, const char* what)
{
    if (!is_intlike(key))
        type_error(std::string(what) + " indices must be integers or slices, not " + type_name(key));
    std::int64_t i = int_of(key);
    if (i < 0)
        i += n;
    if (i < 0 || i >= n)
        fault(FaultKind::IndexError, "list index out of range");
    return i;
}

str key_str(const Any& key)
{
    if (key.kind() != Kind::Str)
        not_yet(std::string("a dict key of type '") + type_name(key) + "'");
    return str_of(key);
}

Any list_any(const list<Any>& l) { return box(l); }

// a slice's start or stop (None: the end), and its step (None: 1), as CPython takes them
Bound slice_bound(const Any& a)
{
    if (a.is_none())
        return nullptr;
    if (!is_intlike(a))
        type_error("slice indices must be integers or None or have an __index__ method");
    return Bound(int_of(a));
}

Int slice_step(const Any& a)
{
    const Int st(a.is_none() ? 1 : slice_bound(a).value);
    if (st.value() == 0)
        fault(FaultKind::ValueError, "slice step cannot be zero");
    return st;
}

// s.name(args...) of a str
bool str_method(const str& s, std::string_view name, const Any* args, std::size_t n, Any& out)
{
    auto arg_str = [&](std::size_t i) {
        if (args[i].kind() != Kind::Str)
            type_error(std::string("must be str, not ") + type_name(args[i]));
        return str_of(args[i]);
    };
    auto strs = [&](const list<str>& l) {
        list<Any> r;
        for (const str& x : l)
            r.append(box(x));
        return list_any(r);
    };
    if (n == 0) {
        if (name == "upper") { out = of_str(s.upper()); return true; }
        if (name == "lower") { out = of_str(s.lower()); return true; }
        if (name == "strip") { out = of_str(s.strip()); return true; }
        if (name == "lstrip") { out = of_str(s.lstrip()); return true; }
        if (name == "rstrip") { out = of_str(s.rstrip()); return true; }
        if (name == "title") { out = of_str(s.title()); return true; }
        if (name == "capitalize") { out = of_str(s.capitalize()); return true; }
        if (name == "swapcase") { out = of_str(s.swapcase()); return true; }
        if (name == "split") { out = strs(s.split()); return true; }
        if (name == "isdigit") { out = Any::of_bool(s.isdigit_()); return true; }
        if (name == "isalpha") { out = Any::of_bool(s.isalpha_()); return true; }
        if (name == "isalnum") { out = Any::of_bool(s.isalnum_()); return true; }
        if (name == "isspace") { out = Any::of_bool(s.isspace_()); return true; }
        if (name == "isupper") { out = Any::of_bool(s.isupper_()); return true; }
        if (name == "islower") { out = Any::of_bool(s.islower_()); return true; }
    }
    if (n == 1) {
        if (name == "split") { out = strs(s.split(arg_str(0))); return true; }
        if (name == "strip") { out = of_str(s.strip(arg_str(0))); return true; }
        if (name == "startswith") { out = Any::of_bool(s.startswith(arg_str(0))); return true; }
        if (name == "endswith") { out = Any::of_bool(s.endswith(arg_str(0))); return true; }
        if (name == "find") { out = Any::of_int(s.find(arg_str(0)).value()); return true; }
        if (name == "count") { out = Any::of_int(s.count(arg_str(0)).value()); return true; }
        if (name == "zfill" && is_intlike(args[0])) { out = of_str(s.zfill(Int(int_of(args[0])))); return true; }
        if (name == "ljust" && is_intlike(args[0])) { out = of_str(s.ljust(Int(int_of(args[0])))); return true; }
        if (name == "rjust" && is_intlike(args[0])) { out = of_str(s.rjust(Int(int_of(args[0])))); return true; }
        if (name == "center" && is_intlike(args[0])) { out = of_str(s.center(Int(int_of(args[0])))); return true; }
        if (name == "join") {
            list<str> parts;
            if (is_list(args[0])) {
                for (const Any& x : list_of(args[0])) {
                    if (x.kind() != Kind::Str)
                        type_error(std::string("sequence item: expected str instance, ") + type_name(x) + " found");
                    parts.append(str_of(x));
                }
            } else if (args[0].kind() == Kind::Str) {
                const str t = str_of(args[0]);
                for (std::int64_t i = 0; i < t.size().value(); i++)
                    parts.append(t[Int(i)]);
            } else {
                not_yet(std::string("str.join() of a '") + type_name(args[0]) + "'");
            }
            out = of_str(s.join(parts));
            return true;
        }
    }
    if (n == 2 && name == "replace") {
        out = of_str(s.replace(arg_str(0), arg_str(1)));
        return true;
    }
    return false;
}

Any call_method(const Any& self, std::string_view name, const Any* args, std::size_t n)
{
    Any out;
    if (name.find('/') != std::string_view::npos)
        not_yet("a method call with keyword arguments");
    if (self.kind() == Kind::Str && str_method(str_of(self), name, args, n, out))
        return out;
    if (is_list(self)) {
        list<Any> l = list_of(self);
        if (name == "append" && n == 1) { l.append(args[0]); return Any(); }
        if (name == "pop" && n == 0) {
            if (l.size() == 0)
                fault(FaultKind::IndexError, "pop from empty list");
            return l.pop();
        }
        if (name == "insert" && n == 2 && is_intlike(args[0])) { l.insert(Int(int_of(args[0])), args[1]); return Any(); }
        if (name == "clear" && n == 0) { l.clear(); return Any(); }
        if (name == "count" && n == 1) {
            std::int64_t c = 0;
            for (const Any& x : l)
                c += equal(x, args[0]) ? 1 : 0;
            return Any::of_int(c);
        }
        if (name == "index" && n == 1) {
            for (std::int64_t i = 0; i < l.size().value(); i++)
                if (equal(l[Int(i)], args[0]))
                    return Any::of_int(i);
            fault_built(FaultKind::ValueError, [&] { return text(args[0], false) + " is not in list"; });
        }
        if (name == "extend" && n == 1 && is_list(args[0])) {
            const list<Any> other = list_of(args[0]);
            const std::int64_t m = other.size().value();
            for (std::int64_t i = 0; i < m; i++)
                l.append(other[Int(i)]);
            return Any();
        }
    }
    if (is_dict(self)) {
        dict<str, Any> d = dict_of(self);
        if (name == "get" && (n == 1 || n == 2)) {
            const Any* v = args[0].kind() == Kind::Str ? d.find(str_of(args[0])) : nullptr;
            return v != nullptr ? *v : (n == 2 ? args[1] : Any());
        }
        if ((name == "keys" || name == "values" || name == "items") && n == 0)
            not_yet("dict." + std::string(name) + "()");
    }
    if (!known(self) && !is_list(self) && !is_dict(self))
        not_yet(std::string("a method of a '") + type_name(self) + "'");
    attribute_error(self, name);
}

Any builtin(std::string_view name, const Any* x, std::size_t n)
{
    if (name == "unbound")   // a local before its first assignment: None here (the VM checks it)
        return Any();
    if (name == "bound")
        return x[0];
    if (name == "typename")
        return of_str(str(std::string_view(type_name(x[0]))));
    if (name == "typeis")
        return Any::of_bool(std::string_view(type_name(x[0])) == str_of(x[1]).view());
    if (name == "isinstance_builtin" && n == 2 && str_of(x[1]).view() == "object")
        return Any::of_bool(true);
    std::string_view kws;   // "name/k1,k2": the last values are those keywords'
    if (const std::size_t slash = name.find('/'); slash != std::string_view::npos) {
        kws = name.substr(slash + 1);
        name = name.substr(0, slash);
    }
    const std::size_t nkw = kws.empty() ? 0 : static_cast<std::size_t>(std::count(kws.begin(), kws.end(), ',')) + 1;
    const std::size_t npos = n - nkw;
    auto values = [&](const Any& a) { return list_of(eval(Op::AsList, "", {a})); };
    if (name == "dict_of" || (name == "dict" && npos <= 1)) {   // {k: v, ...}, dict(), dict(d), dict(k=v)
        dict<str, Any> d;
        if (name == "dict_of") {
            for (std::size_t i = 0; i + 1 < n; i += 2)
                d.set(key_str(x[i]), x[i + 1]);
            return box(d);
        }
        if (npos == 1) {
            if (!is_dict(x[0]))
                not_yet(std::string("dict() of a '") + type_name(x[0]) + "'");
            for (auto [k, v] : dict_of(x[0]).items())
                d.set(k, v);
        }
        std::size_t i = npos;
        for (std::size_t at = 0; at <= kws.size() && i < n; i++) {
            const std::size_t comma = std::min(kws.find(',', at), kws.size());
            d.set(str(kws.substr(at, comma - at)), x[i]);
            at = comma + 1;
        }
        return box(d);
    }
    if (nkw != 0)
        not_yet("the built-in " + std::string(name) + "() with keyword arguments");
    if (name == "list" && n <= 1)
        return n == 0 ? box(list<Any>()) : eval(Op::AsList, "", {x[0]});
    if (name == "sorted" && n == 1) {
        // a merge sort (stable, as CPython's), from runs of one up: no C++ container, as a
        // fault's longjmp would leak it
        list<Any> a = values(x[0]), b;
        const std::int64_t m = a.size().value();
        for (std::int64_t i = 0; i < m; i++)
            b.append(a[Int(i)]);
        for (std::int64_t width = 1; width < m; width *= 2) {
            for (std::int64_t lo = 0; lo < m; lo += 2 * width) {
                const std::int64_t mid = std::min(lo + width, m), hi = std::min(lo + 2 * width, m);
                std::int64_t i = lo, j = mid, k = lo;
                while (i < mid || j < hi) {
                    bool take_right = false;
                    if (i < mid && j < hi) {   // right before left only when strictly less
                        if (!compare(Op::Lt, a[Int(j)], a[Int(i)], take_right))
                            compare_error(Op::Lt, a[Int(j)], a[Int(i)]);
                    } else
                        take_right = i >= mid;
                    b[Int(k++)] = take_right ? a[Int(j++)] : a[Int(i++)];
                }
            }
            std::swap(a, b);
        }
        return box(a);
    }
    if (name == "sum" && (n == 1 || n == 2)) {
        Any acc = n == 2 ? x[1] : Any::of_int(0);
        for (const Any& a : values(x[0]))
            acc = eval(Op::Add, "", {acc, a});
        return acc;
    }
    if ((name == "min" || name == "max") && n >= 1) {
        list<Any> l;
        if (n == 1)
            l = values(x[0]);
        else
            for (std::size_t i = 0; i < n; i++)
                l.append(x[i]);
        if (l.size() == 0)
            fault_built(FaultKind::ValueError, [&] { return std::string(name) + "() iterable argument is empty"; });
        Any best = l[Int(0)];
        for (std::int64_t i = 1; i < l.size().value(); i++) {
            bool better = false;
            if (!compare(name == "min" ? Op::Lt : Op::Gt, l[Int(i)], best, better))
                compare_error(name == "min" ? Op::Lt : Op::Gt, l[Int(i)], best);
            if (better)
                best = l[Int(i)];
        }
        return best;
    }
    if ((name == "any" || name == "all") && n == 1) {
        const bool want = name == "any";
        for (const Any& a : values(x[0]))
            if (truth(a) == want)
                return Any::of_bool(want);
        return Any::of_bool(!want);
    }
    if (name == "ord" && n == 1 && x[0].kind() == Kind::Str)
        return Any::of_int(ord(str_of(x[0])).value());
    if (name == "chr" && n == 1 && is_intlike(x[0]))
        return of_str(chr(Int(int_of(x[0]))));
    if ((name == "hex" || name == "oct" || name == "bin") && n == 1) {
        if (!is_intlike(x[0]))
            type_error(quoted(x[0]) + " object cannot be interpreted as an integer");
        const std::int64_t v = int_of(x[0]);
        const unsigned base = name == "hex" ? 16 : name == "oct" ? 8 : 2;
        std::uint64_t m = v < 0 ? 0 - static_cast<std::uint64_t>(v) : static_cast<std::uint64_t>(v);
        std::string digits;
        do {
            digits.insert(digits.begin(), "0123456789abcdef"[m % base]);
            m /= base;
        } while (m != 0);
        return of_str(str(std::string_view(std::string(v < 0 ? "-" : "") + "0" + (base == 16 ? "x" : base == 8 ? "o" : "b") + digits)));
    }
    not_yet("the built-in " + std::string(name) + "() of dynamic code");
}

}  // namespace

std::string text(const Any& a, bool as_str)
{
    if (as_str && a.kind() == Kind::Str)
        return std::string(str_of(a).view());
    return any_repr_text(a);
}

Any eval(Op op, std::string_view name, std::initializer_list<Any> args)
{
    const Any* x = args.begin();
    const std::size_t n = args.size();
    Any r;
    bool b = false;
    switch (op) {
    case Op::Add: case Op::Sub: case Op::Mul: case Op::MatMul: case Op::TrueDiv: case Op::FloorDiv:
    case Op::Mod: case Op::Pow: case Op::LShift: case Op::RShift: case Op::And: case Op::Or: case Op::Xor:
    case Op::IAdd: {
        const Op o = op == Op::IAdd ? Op::Add : op;
        if (op == Op::IAdd && is_list(x[0])) {   // x += v: the list extended in place, by any iterable
            const Any items = eval(Op::AsList, "", {x[1]});
            call_method(x[0], "extend", &items, 1);
            return x[0];
        }
        if (o == Op::Mod && x[0].kind() == Kind::Str) {
            const bool tup = false;   // tuples of dynamic code: stage 2
            (void)tup;
            return of_str(percent(str_of(x[0]).view(), 1, [&](std::size_t) { return x[1]; },
                                  [&](std::size_t, bool rp) { return text(x[1], !rp); }));
        }
        if (binary(o, x[0], x[1], r))
            return r;
        if (o == Op::Add && is_list(x[0]) && is_list(x[1])) {
            list<Any> l;
            for (const Any& v : list_of(x[0]))
                l.append(v);
            for (const Any& v : list_of(x[1]))
                l.append(v);
            return list_any(l);
        }
        if (o == Op::Add && is_list(x[0]))
            type_error(std::string("can only concatenate list (not \"") + type_name(x[1]) + "\") to list");
        if (o == Op::Mul && (is_list(x[0]) || is_list(x[1]))) {
            const Any& l = is_list(x[0]) ? x[0] : x[1];
            const Any& k = is_list(x[0]) ? x[1] : x[0];
            if (!is_intlike(k))
                type_error(std::string("can't multiply sequence by non-int of type '") + type_name(k) + "'");
            list<Any> out;
            for (std::int64_t t = 0; t < int_of(k); t++)
                for (const Any& v : list_of(l))
                    out.append(v);
            return list_any(out);
        }
        binary_error(o, x[0], x[1]);
    }
    case Op::Is: case Op::IsNot: {
        const bool same = x[0].kind() == x[1].kind()
                          && (x[0].object() != nullptr ? x[0].object() == x[1].object()
                              : x[0].kind() == Kind::None || equal(x[0], x[1]));
        return Any::of_bool(same == (op == Op::Is));
    }
    case Op::Eq: case Op::Ne:
        return Any::of_bool(equal(x[0], x[1]) == (op == Op::Eq));
    case Op::Lt: case Op::Le: case Op::Gt: case Op::Ge:
        if (compare(op, x[0], x[1], b))
            return Any::of_bool(b);
        compare_error(op, x[0], x[1]);
    case Op::Contains: case Op::NotContains: {
        const Any& c = x[1];
        bool in = false;
        if (contains(c, x[0], in)) {
        } else if (is_list(c)) {
            for (const Any& v : list_of(c))
                if (equal(v, x[0])) {
                    in = true;
                    break;
                }
        } else if (is_dict(c)) {
            in = x[0].kind() == Kind::Str && dict_of(c).find(str_of(x[0])) != nullptr;
        } else {
            not_container(c);
        }
        return Any::of_bool(in == (op == Op::Contains));
    }
    case Op::Neg: case Op::Pos: case Op::Invert: case Op::Abs:
        if (unary(op, x[0], r))
            return r;
        unary_error(op, x[0]);
    case Op::Truth: return Any::of_bool(truth(x[0]));
    case Op::Len:
        if (is_list(x[0]))
            return Any::of_int(list_of(x[0]).size().value());
        if (is_dict(x[0]))
            return Any::of_int(dict_of(x[0]).size().value());
        if (unary(op, x[0], r))
            return r;
        type_error(std::string("object of type '") + type_name(x[0]) + "' has no len()");
    case Op::Str: return of_str(str(std::string_view(text(x[0], true))));
    case Op::Repr: return of_str(str(std::string_view(text(x[0], false))));
    case Op::Int:
        if (unary(op, x[0], r))
            return r;
        type_error(std::string("int() argument must be a string, a bytes-like object or a real number, not '") + type_name(x[0]) + "'");
    case Op::Float:
        if (unary(op, x[0], r))
            return r;
        type_error(std::string("float() argument must be a string or a real number, not '") + type_name(x[0]) + "'");
    case Op::Format:
        if (format(x[0], name, r))
            return r;
        if (name.empty())
            return of_str(str(std::string_view(text(x[0], true))));
        type_error(std::string("unsupported format string passed to ") + type_name(x[0]) + ".__format__");
    case Op::GetItem:
        if (getitem(x[0], x[1], r))
            return r;
        if (is_list(x[0])) {
            const list<Any> l = list_of(x[0]);
            return l[Int(index_in(x[1], l.size().value(), "list"))];
        }
        if (is_dict(x[0])) {
            const Any* v = dict_of(x[0]).find(key_str(x[1]));
            if (v == nullptr)
                detail::fault_key(x[1]);
            return *v;
        }
        not_subscriptable(x[0]);
    case Op::SetItem:
        if (is_list(x[0])) {
            list<Any> l = list_of(x[0]);
            l[Int(index_in(x[1], l.size().value(), "list"))] = x[2];
            return Any();
        }
        if (is_dict(x[0])) {
            dict_of(x[0]).set(key_str(x[1]), x[2]);
            return Any();
        }
        no_item_assignment(x[0]);
    case Op::GetSlice: {
        const Int step = slice_step(x[3]);
        const Bound lo = slice_bound(x[1]), hi = slice_bound(x[2]);
        if (x[0].kind() == Kind::Str)
            return of_str(str_of(x[0]).slice(lo, hi, step));
        if (is_list(x[0]))
            return list_any(list_of(x[0]).slice(lo, hi, step));
        if (known(x[0]) || is_dict(x[0]))
            not_subscriptable(x[0]);
        not_yet(std::string("a slice of a '") + type_name(x[0]) + "'");
    }
    case Op::SetSlice: {
        if (!is_list(x[0])) {
            if (x[0].kind() == Kind::Str)
                no_item_assignment(x[0]);
            type_error(quoted(x[0]) + " object does not support slice assignment");
        }
        const Int step = slice_step(x[3]);
        const Bound lo = slice_bound(x[1]), hi = slice_bound(x[2]);
        list_of(x[0]).set_slice(lo, hi, step, list_of(eval(Op::AsList, "", {x[4]})));
        return Any();
    }
    case Op::DelSlice: {
        if (!is_list(x[0]))
            type_error(quoted(x[0]) + " object does not support item deletion");
        const Int step = slice_step(x[3]);
        list_of(x[0]).erase_slice(slice_bound(x[1]), slice_bound(x[2]), step);
        return Any();
    }
    case Op::DelItem:
        if (is_list(x[0])) {
            list<Any> l = list_of(x[0]);
            if (!is_intlike(x[1]))
                type_error(std::string("list indices must be integers or slices, not ") + type_name(x[1]));
            std::int64_t i = int_of(x[1]);
            if (i < 0)
                i += l.size().value();
            if (i < 0 || i >= l.size().value())
                fault(FaultKind::IndexError, "list assignment index out of range");
            l.erase(Int(i));
            return Any();
        }
        if (is_dict(x[0])) {
            dict<str, Any> d = dict_of(x[0]);
            const str k = key_str(x[1]);
            if (d.find(k) == nullptr)
                detail::fault_key(x[1]);
            d.pop(k);
            return Any();
        }
        type_error(quoted(x[0]) + " object doesn't support item deletion");
    case Op::AsList: case Op::BoxList:
        if (is_list(x[0])) {
            list<Any> l;
            for (const Any& v : list_of(x[0]))
                l.append(v);
            return list_any(l);
        }
        if (x[0].kind() == Kind::Str) {
            list<Any> l;
            const str s = str_of(x[0]);
            for (std::int64_t i = 0; i < s.size().value(); i++)
                l.append(of_str(s[Int(i)]));
            return list_any(l);
        }
        if (is_dict(x[0])) {
            list<Any> l;
            for (const str& k : dict_of(x[0]).keys())
                l.append(of_str(k));
            return list_any(l);
        }
        if (known(x[0]))
            not_iterable(x[0]);
        not_yet(std::string("iterating a '") + type_name(x[0]) + "'");
    case Op::CallMethod: return call_method(x[0], name, x + 1, n - 1);
    case Op::Builtin: return builtin(name, x, n);
    case Op::GetAttr: case Op::SetAttr:
        if (known(x[0]) || is_list(x[0]) || is_dict(x[0]))
            attribute_error(x[0], name);
        not_yet(std::string("an attribute of a '") + type_name(x[0]) + "'");
    default: not_yet(std::string("the dynamic operation ") + op_symbol(op));
    }
}

bool as_bool(const Any& a) { return a.kind() == Kind::Bool ? a.bool_value() : truth(a); }
Int as_int(const Any& a) { return Int(int_of(a)); }
double as_float(const Any& a) { return float_of(a); }
str as_str(const Any& a) { return str_of(a); }

Int to_int(const Any& a)
{
    if (!is_intlike(a))
        expected(a, "int");
    return Int(int_of(a));
}
double to_float(const Any& a)
{
    if (!is_num(a))
        expected(a, "float");
    return float_of(a);
}
bool to_bool(const Any& a)
{
    if (a.kind() != Kind::Bool)
        expected(a, "bool");
    return a.bool_value();
}
str to_str(const Any& a)
{
    if (a.kind() != Kind::Str)
        expected(a, "str");
    return str_of(a);
}
list<Any> to_list(const Any& a)
{
    if (!is_list(a))
        expected(a, "list[Any]");
    return list_of(a);
}
dict<str, Any> to_dict(const Any& a)
{
    if (!is_dict(a))
        expected(a, "dict[str, Any]");
    return dict_of(a);
}

}  // namespace snakehead::dyn
