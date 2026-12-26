// SPDX-License-Identifier: MIT
// array.array of dynamic code (docs/design/array.md), for both engines: its operators, methods and constructor with
// CPython's results and errors. An Any holds the array itself, by reference. What a value of the program's gives (an
// iterable's items, __index__, __float__, ==) is asked of the engine through ArrayHost.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/dynamic.hpp"

#include <cstdint>
#include <string>
#include <string_view>

#include "snakehead/array.hpp"
#include "snakehead/builtins.hpp"
#include "snakehead/bytes.hpp"
#include "snakehead/modules.hpp"
#endif

namespace snakehead::dyn {

namespace array_ops {

void bad_type(const std::string& message) { return raise_text<TypeError>(message.data(), message.size()); }
void bad_value(const std::string& message) { return raise_text<ValueError>(message.data(), message.size()); }

bool whole(const Any& a) { return a.kind() == Kind::Int || a.kind() == Kind::Bool; }
Int int_in(const Any& a) { return a.kind() == Kind::Bool ? Int(a.bool_value() ? 1 : 0) : a.int_value(); }
ArrayObject* object_in(const Any& a) { return static_cast<ArrayObject*>(a.object()); }
bool of_floats(const ArrayObject* o) { return o->code == 'f' || o->code == 'd'; }

// f of the array's handle, of floats for the typecodes f and d
template <class F>
void with(const Any& a, F&& f)
{
    ArrayObject* const o = object_in(a);
    if (of_floats(o))
        f(array<double>::of_object(o));
    else
        f(array<Int>::of_object(o));
}

Any value_of(Int v) { return Any::of_int(v); }
Any value_of(double v) { return Any::of_float(v); }

// a value given for an int or a float item (false with the error raised)
bool taken(const Any& given, const ArrayHost& host, Int& out)
{
    const Any a = host.index(given);
    if (raised())
        return false;
    if (!whole(a))
        return bad_type("'" + tp_name(a) + "' object cannot be interpreted as an integer"), false;
    out = int_in(a);
    return true;
}
bool taken(const Any& given, const ArrayHost& host, double& out)
{
    if (given.kind() == Kind::Float) [[likely]] {
        out = given.float_value();
        return true;
    }
    const Any a = whole(given) ? given : host.real(given);
    if (raised())
        return false;
    if (a.kind() == Kind::Float)
        out = a.float_value();
    else if (whole(a))
        out = snakehead::to_float(int_in(a));
    else
        return bad_type("must be real number, not " + tp_name(given)), false;
    return !raised();
}

// a place given to a method (insert, pop): any int, as CPython's Py_ssize_t
bool place(const Any& given, const ArrayHost& host, Int& out)
{
    Int v;
    if (!taken(given, host, v))
        return false;
    if (v > INT64_MAX || v < INT64_MIN)
        return raise_text<OverflowError>("Python int too large to convert to C ssize_t", 44), false;
    out = v;
    return true;
}

// a[key]'s place
bool index_of(const Any& given, const ArrayHost& host, Int& out)
{
    const Any key = host.index(given);
    if (raised())
        return false;
    if (!whole(key))
        return bad_type("array indices must be integers"), false;
    out = Int(index_sized(key, true));
    return !raised();
}

template <class A>
using element_of = decltype(std::declval<const A&>().unchecked(0));

// the items of any iterable, appended one by one (what comes before a wrong one stays, as CPython's)
template <class A>
void extend_by(const A& to, const Any& from, const ArrayHost& host)
{
    struct Into {
        const A& to;
        const ArrayHost& host;
    } into{to, host};
    const bool iterable = host.each(from, [](void* at, const Any& x) {
        const Into& in = *static_cast<const Into*>(at);
        element_of<A> v{};
        if (!taken(x, in.host, v))
            return false;
        in.to.append(v);
        return !raised();
    }, &into);
    if (!iterable && !raised())
        bad_type("'" + tp_name(from) + "' object is not iterable");
}

// the first place at or after `at` and before `stop` of an item equal to x, or -1; the array is read as it is at each step
std::int64_t find(const Any& a, const Any& x, std::int64_t at, std::int64_t stop, const ArrayHost& host)
{
    for (Any item; at < stop && array_read(a, at, item); at++) {
        const bool same = host.equal(item, x);
        if (raised())
            return -1;
        if (same)
            return at;
    }
    return -1;
}

bool typecode_known(char c) { return std::string_view("bBhHiIlLqQfd").find(c) != std::string_view::npos; }

}  // namespace array_ops

std::int64_t array_size(const Any& a)
{
    const Locked hold(array_ops::object_in(a));
    return array_ops::object_in(a)->count();
}

bool array_read(const Any& a, std::int64_t i, Any& out)
{
    const ArrayObject* const o = array_ops::object_in(a);
    std::uint64_t bits = 0;
    {
        const Locked hold(o);
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(o->count()))
            return false;
        bits = detail::array_load(o, i);
    }
    out = array_ops::of_floats(o) ? Any::of_float(detail::array_value<double>(o->code, bits)) : Any::of_int(detail::array_value<Int>(o->code, bits));
    return true;
}

list<Any> array_items(const Any& a)
{
    list<Any> out;
    array_ops::with(a, [&](const auto& from) {
        const auto now = from.stable();
        for (std::int64_t i = 0, n = now.object()->count(); i < n; i++)
            out.append(array_ops::value_of(now.unchecked(i)));
    });
    return out;
}

bytes array_bytes(const Any& a) { return array<Int>::of_object(array_ops::object_in(a)).tobytes(); }

str array_shown(const Any& a) { return str(detail::array_text(array_ops::object_in(a))); }

bool array_binary(Op op, const Any& a, const Any& b, Any& out)
{
    using namespace array_ops;
    if (op == Op::Add && is_array(a) && is_array(b)) {
        if (object_in(a)->code != object_in(b)->code)
            return bad_type("bad argument type for built-in operation"), true;
        with(a, [&](const auto& x) {
            const auto made = x + std::decay_t<decltype(x)>::of_object(object_in(b));
            if (!raised())
                out = box(made);
        });
        return true;
    }
    const bool first = is_array(a);
    if (op != Op::Mul || !(first ? whole(b) : whole(a) && is_array(b)))
        return false;
    const Int times = Int(index_sized(first ? b : a, false));
    if (!raised())
        with(first ? a : b, [&](const auto& x) {
            const auto made = x * times;
            if (!raised())
                out = box(made);
        });
    return true;
}

bool array_inplace(Op op, const Any& a, const Any& b)
{
    using namespace array_ops;
    if (op == Op::Add) {
        if (!is_array(b))
            bad_type("can only extend array with array (not \"" + tp_name(b) + "\")");
        else if (object_in(a)->code != object_in(b)->code)
            bad_type("can only extend with array of same kind");
        else
            with(a, [&](const auto& x) { x.extend(std::decay_t<decltype(x)>::of_object(object_in(b))); });
        return true;
    }
    if (op != Op::Mul || !whole(b))
        return false;
    const Int times = Int(index_sized(b, false));
    if (!raised())
        with(a, [&](const auto& x) { x *= times; });
    return true;
}

bool array_compare(Op op, const Any& a, const Any& b)
{
    using namespace array_ops;
    const std::int64_t m = array_size(a), n = array_size(b);
    if ((op == Op::Eq || op == Op::Ne) && m != n)
        return op == Op::Ne;
    for (std::int64_t i = 0; i < m && i < n; i++) {
        Any x, y;
        bool same = false, out = false;
        if (!array_read(a, i, x) || !array_read(b, i, y))
            break;
        (void)compare(Op::Eq, x, y, same);
        if (same)
            continue;
        if (op == Op::Eq || op == Op::Ne)
            return op == Op::Ne;
        (void)compare(op, x, y, out);
        return out;
    }
    switch (op) {
    case Op::Eq: return m == n;
    case Op::Ne: return m != n;
    case Op::Lt: return m < n;
    case Op::Le: return m <= n;
    case Op::Gt: return m > n;
    default: return m >= n;
    }
}

bool array_contains(const Any& a, const Any& x, const ArrayHost& host) { return array_ops::find(a, x, 0, INT64_MAX, host) >= 0; }

Any array_getitem(const Any& a, const Any& key, const ArrayHost& host)
{
    using namespace array_ops;
    Any out;
    if (Int at; index_of(key, host, at))
        with(a, [&](const auto& x) {
            if (element_of<std::decay_t<decltype(x)>> v{}; x.item(at, v))
                out = value_of(v);
        });
    return out;
}

void array_setitem(const Any& a, const Any& key, const Any& given, const ArrayHost& host)
{
    using namespace array_ops;
    Int at;
    if (!index_of(key, host, at))
        return;
    // (CPython looks at the place before the value)
    const std::int64_t n = array_size(a), i = at.value();
    if (i >= n || i < -n)
        return raise_kind(FaultKind::IndexError, "array assignment index out of range");
    with(a, [&](const auto& x) {
        if (element_of<std::decay_t<decltype(x)>> v{}; taken(given, host, v))
            x.set(at, v);
    });
}

void array_delitem(const Any& a, const Any& key, const ArrayHost& host)
{
    using namespace array_ops;
    if (Int at; index_of(key, host, at))
        with(a, [&](const auto& x) { x.erase(at); });
}

Any array_slice(const Any& a, const Bound& lo, const Bound& hi, Int step)
{
    Any out;
    array_ops::with(a, [&](const auto& x) {
        const auto made = x.slice(lo, hi, step);
        if (!raised())
            out = box(made);
    });
    return out;
}

void array_setslice(const Any& a, const Bound& lo, const Bound& hi, Int step, const Any& given)
{
    using namespace array_ops;
    if (!is_array(given))
        return bad_type("can only assign array (not \"" + tp_name(given) + "\") to array slice");
    if (object_in(a)->code != object_in(given)->code)
        return bad_type("bad argument type for built-in operation");
    with(a, [&](const auto& x) { x.set_slice(lo, hi, step, std::decay_t<decltype(x)>::of_object(object_in(given))); });
}

void array_delslice(const Any& a, const Bound& lo, const Bound& hi, Int step)
{
    array_ops::with(a, [&](const auto& x) { x.erase_slice(lo, hi, step); });
}

bool array_attribute(const Any& a, std::string_view name, Any& out)
{
    const array<Int> x = array<Int>::of_object(array_ops::object_in(a));
    if (name == "typecode")
        out = box(x.typecode());
    else if (name == "itemsize")
        out = Any::of_int(x.itemsize());
    else
        return false;
    return true;
}

bool array_call(const Any& self, std::string_view name, const Any* args, std::size_t npos, const ArrayHost& host, Any& out)
{
    using namespace array_ops;
    if (name == "extend" && npos != 1)
        return bad_type(npos == 0 ? "extend() takes exactly 1 positional argument (0 given)" : "extend() takes at most 1 argument (" + std::to_string(npos) + " given)"), true;
    // (of the item that x equals; an object's own == may be asked)
    if (name == "index" || name == "count" || name == "remove") {
        if (name == "count") {
            std::int64_t n = 0;
            for (std::int64_t at = 0; (at = find(self, args[0], at, INT64_MAX, host)) >= 0; at++)
                n++;
            if (!raised())
                out = Any::of_int(n);
            return true;
        }
        std::int64_t range[2] = {0, INT64_MAX};
        for (std::size_t i = 1; i < npos; i++) {
            const Any at = host.index(args[i]);
            if (raised())
                return true;
            if (!whole(at))
                return bad_type("slice indices must be integers or have an __index__ method"), true;
            range[i - 1] = int_in(at).clamped();
        }
        const std::int64_t n = array_size(self);
        for (std::int64_t& r : range)
            if (r < 0)
                r = r + n < 0 ? 0 : r + n;
        const std::int64_t at = find(self, args[0], range[0], range[1], host);
        if (raised())
            return true;
        if (at < 0)
            return bad_value("array." + std::string(name) + "(x): x not in array"), true;
        if (name == "index")
            out = Any::of_int(at);
        else
            with(self, [&](const auto& x) { x.erase(Int(at)); });
        return true;
    }
    bool there = true;
    with(self, [&](const auto& x) {
        using A = std::decay_t<decltype(x)>;
        if (name == "append") {
            if (element_of<A> v{}; taken(args[0], host, v))
                x.append(v);
        } else if (name == "extend") {
            if (!is_array(args[0]))
                extend_by(x, args[0], host);
            else if (object_in(args[0])->code != x.object()->code)
                bad_type("can only extend with array of same kind");
            else
                x.extend(A::of_object(object_in(args[0])));
        } else if (name == "insert") {
            Int at;
            if (element_of<A> v{}; place(args[0], host, at) && taken(args[1], host, v))
                x.insert(at, v);
        } else if (name == "pop") {
            Int at(-1);
            if (npos == 0 || place(args[0], host, at))
                if (const auto v = x.pop(at); !raised())
                    out = value_of(v);
        } else if (name == "fromlist") {
            if (type_name(args[0]) != std::string_view("list"))
                return bad_type("arg must be list");
            // (nothing is added where one of them is wrong)
            const A made = A::of_code(x.object()->code);
            extend_by(made, args[0], host);
            if (!raised())
                x.extend(made);
        } else if (name == "frombytes") {
            if (is_array(args[0]))
                return bad_type("a bytes-like object is required");
            if (!is_bytes_like(args[0]))
                return bad_type("a bytes-like object is required, not '" + tp_name(args[0]) + "'");
            const std::string raw(byte_view(args[0]));
            x.frombytes(ByteView{reinterpret_cast<const std::uint8_t*>(raw.data()), raw.size()});
        } else if (name == "reverse") {
            x.reverse();
        } else if (name == "byteswap") {
            x.byteswap();
        } else if (name == "clear") {
            x.clear();
        } else if (name == "tolist") {
            out = box(array_items(self));
        } else if (name == "tobytes") {
            out = box(x.tobytes());
        } else if (name == "__copy__" || name == "__deepcopy__") {
            out = box(x.copy());
        } else {
            there = false;
        }
    });
    return there;
}

Any array_new(const Any& code, const Any* initial, const ArrayHost& host)
{
    using namespace array_ops;
    if (code.kind() != Kind::Str)
        return bad_type("array() argument 1 must be a unicode character, not " + (code.is_none() ? std::string("None") : tp_name(code))), Any();
    const str letter = str::of_object(static_cast<StrObject*>(code.object()));
    if (letter.size() != Int(1))
        return bad_type("array() argument 1 must be a unicode character, not a string of length " + std::to_string(letter.size().value())), Any();
    const char c = letter.view()[0];
    if (initial != nullptr && initial->kind() == Kind::Str && c != 'u' && c != 'w')
        return bad_type("cannot use a str to initialize an array with typecode '" + std::string(letter.view()) + "'"), Any();
    if (letter.view().size() != 1 || !typecode_known(c))
        return c == 'u' || c == 'w' ? raise_text<NotImplementedError>("array.array of Unicode characters is not supported by Snakehead", 63), Any()
                                    : (bad_value("bad typecode (must be b, B, u, w, h, H, i, I, l, L, q, Q, f or d)"), Any());
    Any out;
    auto fill = [&](const auto& made) {
        if (initial == nullptr) {
        } else if (is_bytes_like(*initial)) {
            const std::string raw(byte_view(*initial));
            made.frombytes(ByteView{reinterpret_cast<const std::uint8_t*>(raw.data()), raw.size()});
        } else {
            extend_by(made, *initial, host);   // (an array of any typecode too)
        }
        if (!raised())
            out = box(made);
    };
    if (c == 'f' || c == 'd')
        fill(array<double>::of_code(c));
    else
        fill(array<Int>::of_code(c));
    return out;
}

}  // namespace snakehead::dyn
