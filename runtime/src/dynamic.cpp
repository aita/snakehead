// SPDX-License-Identifier: MIT
// Dynamic code's operations on the values every engine shares (snakehead/dynamic.hpp).
#include "snakehead/dynamic.hpp"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>

#include "snakehead/builtins.hpp"
#include "snakehead/modules.hpp"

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
            out = Any::of_int(to_int(a.float_value()).value());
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

}  // namespace snakehead::dyn
