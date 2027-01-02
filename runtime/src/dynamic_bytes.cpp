// SPDX-License-Identifier: MIT
// bytes and bytearray of dynamic code (docs/design/microcontroller.md, 9.8), for both engines: their
// operators, methods and constructors with CPython's results and errors. What walks an iterable of
// the engine's (join, extend, bytes(xs)) asks it through BytesHost.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/dynamic.hpp"

#include <algorithm>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "snakehead/builtins.hpp"
#include "snakehead/bytes.hpp"
#include "snakehead/modules.hpp"
#endif

namespace snakehead::dyn {

namespace byte_ops {

void bad_type(std::string_view message) { return raise_text<TypeError>(message.data(), message.size()); }
void bad_value(std::string_view message) { return raise_text<ValueError>(message.data(), message.size()); }
void bad_index(std::string_view message) { return raise_text<IndexError>(message.data(), message.size()); }

std::string quote(const Any& a) { return std::string("'") + type_name(a) + "'"; }
bool whole(const Any& a) { return a.kind() == Kind::Int || a.kind() == Kind::Bool; }
Int int_in(const Any& a) { return a.kind() == Kind::Bool ? Int(a.bool_value() ? 1 : 0) : a.int_value(); }
str text_in(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }
bytearray array_of(const Any& a) { return bytearray::of_object(static_cast<ByteArrayObject*>(a.object())); }

// raw as a value of a's type
Any like(const Any& a, std::string_view raw) { return is_bytearray(a) ? box(bytearray(raw)) : box(bytes(raw)); }

std::string_view need_bytes(const Any& a)
{
    if (!is_buffer(a))
        return bad_type("a bytes-like object is required, not " + quote(a)), std::string_view();
    return byte_view(a);
}

Int need_whole(const Any& given, const BytesHost& host)
{
    const Any a = host.index(given);
    if (raised())
        return Int(0);
    if (!whole(a))
        return bad_type(quote(a) + " object cannot be interpreted as an integer"), Int(0);
    return int_in(a);
}

Int need_size(const Any& given, const BytesHost& host)
{
    const Int v = need_whole(given, host);
    if (raised())
        return Int(0);
    if (v > INT64_MAX || v < INT64_MIN)
        return raise_text<OverflowError>("Python int too large to convert to C ssize_t", 44), Int(0);
    return v;
}

// one byte of a bytes or a bytearray (whose messages differ)
std::uint8_t need_byte(const Any& given, const BytesHost& host, const char* what = "byte")
{
    const Int v = need_whole(given, host);
    if (raised())
        return 0;
    if (!detail::is_byte(v))
        return bad_value(std::string(what) + " must be in range(0, 256)"), std::uint8_t{0};
    return static_cast<std::uint8_t>(v.value());
}

bool is_space(char c) { return c == ' ' || (c >= '\t' && c <= '\r'); }
bool is_upper(char c) { return c >= 'A' && c <= 'Z'; }
bool is_lower(char c) { return c >= 'a' && c <= 'z'; }
bool is_digit(char c) { return c >= '0' && c <= '9'; }
bool is_alpha(char c) { return is_upper(c) || is_lower(c); }
char to_upper(char c) { return is_lower(c) ? static_cast<char>(c - 32) : c; }
char to_lower(char c) { return is_upper(c) ? static_cast<char>(c + 32) : c; }

template <class F>
bool every(std::string_view s, F f) { return !s.empty() && std::all_of(s.begin(), s.end(), f); }

// isupper(), islower(): a cased byte, and none of the other case; istitle(): each word's first upper
bool one_case(std::string_view s, bool upper)
{
    bool cased = false;
    for (const char c : s) {
        if (upper ? is_lower(c) : is_upper(c))
            return false;
        cased = cased || is_alpha(c);
    }
    return cased;
}
bool titled(std::string_view s)
{
    bool cased = false, in_word = false;
    for (const char c : s) {
        if ((is_upper(c) && in_word) || (is_lower(c) && !in_word))
            return false;
        in_word = is_alpha(c);
        cased = cased || in_word;
    }
    return cased;
}

std::string mapped_case(std::string_view s, std::string_view name)
{
    std::string out(s);
    bool in_word = false;
    for (std::size_t i = 0; i < out.size(); i++) {
        char& c = out[i];
        const bool letter = is_alpha(c);
        if (name == "swapcase")
            c = is_upper(c) ? to_lower(c) : to_upper(c);
        else if (name == "title")
            c = in_word ? to_lower(c) : to_upper(c);
        else
            c = i == 0 ? to_upper(c) : to_lower(c);
        in_word = letter;
    }
    return out;
}

// the last place of part in s[start:end], or -1
std::int64_t find_last(std::string_view s, std::string_view part, const Bound& start, const Bound& end)
{
    const auto n = static_cast<std::int64_t>(s.size());
    std::int64_t lo = start.given ? start.value : 0, hi = end.given ? end.value : n;
    hi = hi > n ? n : hi < 0 ? std::max<std::int64_t>(hi + n, 0) : hi;
    lo = lo < 0 ? std::max<std::int64_t>(lo + n, 0) : lo;
    if (hi < lo || hi - lo < static_cast<std::int64_t>(part.size()))
        return -1;
    const std::size_t at = s.substr(static_cast<std::size_t>(lo), static_cast<std::size_t>(hi - lo)).rfind(part);
    return at == std::string_view::npos ? -1 : lo + static_cast<std::int64_t>(at);
}

std::vector<std::string_view> split_right(std::string_view s, const std::string_view* separator, std::int64_t most)
{
    std::vector<std::string_view> out;
    std::size_t end = s.size();
    if (separator != nullptr) {
        for (; most != 0; most--) {
            const std::size_t at = end < separator->size() ? std::string_view::npos : s.substr(0, end).rfind(*separator);
            if (at == std::string_view::npos)
                break;
            out.push_back(s.substr(at + separator->size(), end - at - separator->size()));
            end = at;
        }
        out.push_back(s.substr(0, end));
    } else {
        for (;; most--) {
            while (end > 0 && is_space(s[end - 1]))
                end--;
            if (end == 0)
                break;
            std::size_t from = end;
            if (most == 0)
                from = 0;
            while (from > 0 && !is_space(s[from - 1]))
                from--;
            out.push_back(s.substr(from, end - from));
            end = from;
        }
    }
    std::reverse(out.begin(), out.end());
    return out;
}

std::vector<std::string_view> lines_of(std::string_view s, bool keep)
{
    std::vector<std::string_view> out;
    for (std::size_t i = 0; i < s.size();) {
        std::size_t end = i;
        while (end < s.size() && s[end] != '\n' && s[end] != '\r')
            end++;
        std::size_t next = end;
        if (next < s.size())
            next += s[next] == '\r' && next + 1 < s.size() && s[next + 1] == '\n' ? 2 : 1;
        out.push_back(s.substr(i, (keep ? next : end) - i));
        i = next;
    }
    return out;
}

std::string expanded(std::string_view s, std::int64_t tab)
{
    std::string out;
    std::int64_t column = 0;
    for (const char c : s) {
        if (c == '\t') {
            if (tab > 0) {
                const std::int64_t n = tab - column % tab;
                out.append(static_cast<std::size_t>(n), ' ');
                column += n;
            }
            continue;
        }
        out += c;
        column = c == '\n' || c == '\r' ? 0 : column + 1;
    }
    return out;
}

// b.hex(sep, group): a separator every group bytes, counted from the right (the left for a negative one)
std::string hex_grouped(std::string_view s, char separator, std::int64_t group)
{
    static constexpr char digits[] = "0123456789abcdef";
    std::string out;
    const auto n = static_cast<std::int64_t>(s.size());
    const std::int64_t every_n = group < 0 ? -group : group;
    for (std::int64_t i = 0; i < n; i++) {
        if (i > 0 && every_n != 0 && (group > 0 ? n - i : i) % every_n == 0)
            out += separator;
        const auto c = static_cast<unsigned char>(s[static_cast<std::size_t>(i)]);
        out += digits[c >> 4];
        out += digits[c & 15];
    }
    return out;
}

// The arguments of a call: by position, then by the keywords' names
struct Args {
    std::string_view name;
    const Any* args;
    std::size_t npos;
    const std::string_view* kw;
    std::size_t nkw;

    // (false: a TypeError is pending)
    bool keywords(std::initializer_list<std::string_view> allowed) const
    {
        for (std::size_t j = 0; j < nkw; j++) {
            const auto at = std::find(allowed.begin(), allowed.end(), kw[j]);
            if (at == allowed.end())
                return bad_type(std::string(name) + "() got an unexpected keyword argument '" + std::string(kw[j]) + "'"), false;
            if (const auto pos = static_cast<std::size_t>(at - allowed.begin()); pos < npos)
                return bad_type("argument for " + std::string(name) + "() given by name ('" + std::string(kw[j]) + "') and position ("
                         + std::to_string(pos + 1) + ")"), false;
        }
        return true;
    }
    const Any* get(std::size_t i, std::string_view k) const
    {
        if (i < npos)
            return &args[i];
        for (std::size_t j = 0; j < nkw; j++)
            if (kw[j] == k)
                return &args[npos + j];
        return nullptr;
    }
    // encoding= and errors=
    str codec(std::size_t i, std::string_view k, const char* otherwise) const
    {
        const Any* a = get(i, k);
        if (a == nullptr)
            return str(otherwise);
        if (a->kind() != Kind::Str)
            return bad_type(std::string(name) + "() argument '" + std::string(k) + "' must be str, not " + (a->is_none() ? "None" : tp_name(*a))), str();
        return text_in(*a);
    }
};

// what b.find(x) and the others look for: a byte's int, or bytes
bytes sought(const Any& x, const BytesHost& host)
{
    if (is_buffer(x))
        return bytes(byte_view(x));
    const Any a = host.index(x);
    if (raised())
        return bytes();
    if (!whole(a))
        return bad_type("argument should be integer or bytes-like object, not " + quote(x)), bytes();
    const char c = static_cast<char>(need_byte(a, host));
    if (raised())
        return bytes();
    return bytes(std::string_view(&c, 1));
}

// the ints of an iterable as bytes
bytes ints_of(const list<Any>& items, const BytesHost& host, const char* what)
{
    std::string out;
    out.reserve(static_cast<std::size_t>(items.size().value()));
    for (const Any& x : items) {
        const bool at_once = two_small(x, x) && static_cast<std::uint64_t>(x.int_value().value()) < 256;
        const std::uint8_t b = at_once ? static_cast<std::uint8_t>(x.int_value().value()) : need_byte(x, host, what);
        if (!at_once && raised())
            return bytes();
        out.push_back(static_cast<char>(b));
    }
    return bytes(out);
}

Any table_mapped(const Any& self, const Any& table, const Any* removed)
{
    const std::string_view s = byte_view(self), out_of = removed == nullptr ? std::string_view() : need_bytes(*removed);
    if (raised())
        return Any();
    std::string_view to;
    if (!table.is_none()) {
        to = need_bytes(table);
        if (raised())
            return Any();
        if (to.size() != 256)
            return bad_value("translation table must be 256 characters long"), Any();
    }
    std::string out;
    for (const char c : s)
        if (out_of.find(c) == std::string_view::npos)
            out += to.empty() ? c : to[static_cast<unsigned char>(c)];
    return like(self, out);
}

// a method that changes a bytearray
bool array_call(const Any& self, std::string_view name, const Any* args, std::size_t npos, const BytesHost& host, BytesResult& r)
{
    const bytearray b = array_of(self);
    if (name == "append") {
        const std::uint8_t x = need_byte(args[0], host);
        if (!raised())
            b.append(Int(x));
    } else if (name == "extend") {
        if (is_buffer(args[0])) {
            b.extend(ByteView(bytes(byte_view(args[0]))));
        } else if (args[0].kind() == Kind::Str)
            return bad_type("expected iterable of integers; got: 'str'"), true;
        else {
            list<Any> items;
            if (!host.items(args[0], items))
                return bad_type(std::string("can't extend bytearray with ") + tp_name(args[0])), true;
            if (raised())
                return true;
            const bytes more = ints_of(items, host, "byte");
            if (!raised())
                b.extend(ByteView(more));
        }
    } else if (name == "pop") {
        const Int at = npos == 0 ? Int(-1) : need_size(args[0], host);
        if (raised())
            return true;
        const std::int64_t n = b.size().value();
        if (raised())
            return true;
        if (n == 0)
            return bad_index("pop from empty bytearray"), true;
        if (at.value() >= n || at.value() < -n)
            return bad_index("pop index out of range"), true;
        r.value = Any::of_int(b.pop(at));
    } else if (name == "insert") {
        const Int at = need_size(args[0], host);
        if (raised())
            return true;
        const std::uint8_t x = raised() ? 0 : need_byte(args[1], host);
        if (!raised())
            b.insert(at, Int(x));
    } else if (name == "remove") {
        const std::uint8_t x = need_byte(args[0], host);
        if (raised())
            return true;
        const std::size_t at = b.view().find(static_cast<char>(x));
        if (at == std::string_view::npos)
            return bad_value("value not found in bytearray"), true;
        b.erase(Int(static_cast<std::int64_t>(at)));
    } else if (name == "clear")
        b.clear();
    else if (name == "reverse")
        b.reverse();
    else if (name == "copy")
        r.value = box(b.copy());
    else
        return false;
    return true;
}

}  // namespace byte_ops

std::string_view byte_view(const Any& a)
{
    using namespace byte_ops;
    if (is_array(a))
        return array<Int>::of_object(static_cast<ArrayObject*>(a.object())).view();
    return is_bytearray(a) ? array_of(a).view() : bytes::of_object(static_cast<BytesObject*>(a.object())).view();
}

void concat_error(const Any& a, const Any& b)
{
    using namespace byte_ops;
    if (is_bytes_like(a))
        return bad_type(std::string("can't concat ") + tp_name(b) + " to " + tp_name(a));
    return bad_type(std::string("can only concatenate str (not \"") + tp_name(b) + "\") to str");
}

bool bytes_binary(Op op, const Any& a, const Any& b, Any& out)
{
    using namespace byte_ops;
    if (op == Op::Add && is_bytes_like(a)) {
        if (!is_buffer(b)) {
            if (!known(b))
                return false;   // (its __radd__ first, then concat_error)
            return concat_error(a, b), true;
        }
        std::string raw(byte_view(a));
        raw += byte_view(b);
        out = like(a, raw);
        return true;
    }
    if (op == Op::Mul && (whole(a) || whole(b))) {
        const Any& s = whole(a) ? b : a;
        const Int times = Int(index_sized(whole(a) ? a : b, false));
        if (raised())
            return true;
        out = is_bytearray(s) ? box(array_of(s) * times) : box(bytes::of_object(static_cast<BytesObject*>(s.object())) * times);
        return true;
    }
    if (op == Op::Mod && is_bytes_like(a))
        return bad_type(quote(a) + " % args is not supported in dynamic code yet: format a str and encode it"), true;
    return false;
}

bool bytes_inplace(Op op, const Any& a, const Any& b)
{
    using namespace byte_ops;
    if (!is_bytearray(a))
        return false;
    if (op == Op::Add) {
        if (!is_buffer(b)) {
            if (!known(b))
                return false;
            return concat_error(a, b), false;
        }
        array_of(a).extend(ByteView(bytes(byte_view(b))));
        return true;
    }
    if (op == Op::Mul && whole(b)) {
        bytearray x = array_of(a);
        const Int times = Int(index_sized(b, false));
        if (!raised())
            x *= times;
        return true;
    }
    return false;
}

Any bytes_getitem(const Any& a, const Any& key)
{
    using namespace byte_ops;
    if (!whole(key))
        return bad_type(std::string(is_bytearray(a) ? "bytearray" : "byte") + " indices must be integers or slices, not " + tp_name(key)), Any();
    const std::string_view s = byte_view(a);
    const auto n = static_cast<std::int64_t>(s.size());
    std::int64_t i = index_sized(key, true);
    if (raised())
        return Any();
    i = i < 0 ? i + n : i;
    if (i < 0 || i >= n)
        return bad_index(is_bytearray(a) ? "bytearray index out of range" : "index out of range"), Any();
    return Any::of_int(static_cast<std::int64_t>(static_cast<unsigned char>(s[static_cast<std::size_t>(i)])));
}

Any bytes_slice(const Any& a, const Bound& lo, const Bound& hi, Int step)
{
    using namespace byte_ops;
    if (is_bytearray(a))
        return box(array_of(a).slice(lo, hi, step));
    return box(bytes::of_object(static_cast<BytesObject*>(a.object())).slice(lo, hi, step));
}

bool bytes_contains(const Any& a, const Any& x)
{
    using namespace byte_ops;
    if (whole(x)) {
        if (!detail::is_byte(int_in(x)))
            return bad_value("byte must be in range(0, 256)"), false;
        return byte_view(a).find(static_cast<char>(int_in(x).value())) != std::string_view::npos;
    }
    const std::string_view part = need_bytes(x);
    return !raised() && byte_view(a).find(part) != std::string_view::npos;
}

namespace byte_ops {
// The index [given] is, in range or not
std::int64_t index_of(const Any& given, const BytesHost& host)
{
    const Any key = host.index(given);
    if (raised())
        return 0;
    if (!whole(key))
        return bad_type(std::string("bytearray indices must be integers or slices, not ") + tp_name(key)), 0;
    return index_sized(key, true);
}

std::int64_t place(const Any& a, const Any& given, const BytesHost& host)
{
    const std::int64_t at = index_of(given, host);
    if (raised())
        return 0;
    const std::int64_t n = array_of(a).size().value(), i = at < 0 ? at + n : at;
    if (i < 0 || i >= n)
        return bad_index("bytearray index out of range"), 0;
    return i;
}
}  // namespace byte_ops

void bytes_setitem(const Any& a, const Any& key, const Any& x, const BytesHost& host)
{
    using namespace byte_ops;
    if (!is_bytearray(a))
        return no_item_assignment(a);
    const std::int64_t i = index_of(key, host);
    if (raised())
        return;
    const std::uint8_t b = need_byte(x, host);   // (before the position, as CPython)
    if (!raised())
        array_of(a).set(Int(i), Int(b));
}

void bytes_delitem(const Any& a, const Any& key, const BytesHost& host)
{
    using namespace byte_ops;
    if (!is_bytearray(a))
        return bad_type(quote(a) + " object doesn't support item deletion");
    const std::int64_t i = place(a, key, host);
    if (!raised())
        array_of(a).erase(Int(i));
}

void bytes_setslice(const Any& a, const Bound& lo, const Bound& hi, Int step, const Any& x, const BytesHost& host)
{
    using namespace byte_ops;
    if (!is_bytearray(a))
        return no_item_assignment(a);
    bytes raw;
    if (is_buffer(x))
        raw = bytes(byte_view(x));
    else {
        if (x.kind() == Kind::Str || x.kind() == Kind::Float || whole(x))
            return bad_type("can assign only bytes, buffers, or iterables of ints in range(0, 256)");
        list<Any> items;
        if (!host.items(x, items))
            return bad_type("cannot convert " + quote(x) + " object to bytearray");
        if (raised())
            return;
        raw = ints_of(items, host, "byte");
        if (raised())
            return;
    }
    array_of(a).set_slice(lo, hi, step, ByteView(raw));
}

void bytes_delslice(const Any& a, const Bound& lo, const Bound& hi, Int step)
{
    using namespace byte_ops;
    if (!is_bytearray(a))
        return bad_type(quote(a) + " object does not support item deletion");
    array_of(a).erase_slice(lo, hi, step);
}

bool bytes_call(const Any& self, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
                const BytesHost& host, BytesResult& r)
{
    using namespace byte_ops;
    const Args a{name, args, npos, kw, nkw};
    if (is_bytearray(self) && array_call(self, name, args, npos, host, r))
        return true;
    if (name == "fromhex" || name == "maketrans")
        return type_method(type_name(self), name, args, npos, kw, nkw, host, r.value);
    // a bytearray as it is once its arguments are read: a copy, made again after each __index__ of the program's
    bytes held;
    std::string_view s;
    auto take = [&] {
        held = is_bytearray(self) ? bytes(byte_view(self)) : bytes::of_object(static_cast<BytesObject*>(self.object()));
        s = held.view();
    };
    take();
    auto taken = [&](const Any& given, auto value) {
        if (is_bytearray(self) && !known(given))
            take();
        return value;
    };
    // argument i as a slice's bound (none where one before it raised), and the bounds from 1 on
    auto bound = [&](std::size_t i) {
        const Any at = i < npos && !raised() ? host.index(args[i]) : Any();
        return i < npos && !raised() ? taken(args[i], bound_of(at)) : Bound(nullptr);
    };
    auto sized = [&](const Any& given) { return taken(given, need_size(given, host).value()); };
    auto parts = [&](const std::vector<std::string_view>& pieces, BytesResult::Shape shape) {
        r.shape = shape;
        for (const std::string_view p : pieces)
            r.parts.append(like(self, p));
        return true;
    };
    auto pieces_of = [&](detail::ByteSplit pieces) {
        r.shape = BytesResult::List;
        for (std::string_view p; pieces.next(p);)
            r.parts.append(like(self, p));
        return true;
    };
    auto give = [&](const Any& v) {
        r.value = v;
        return true;
    };
    if (name == "find" || name == "rfind" || name == "index" || name == "rindex") {
        const Bound lo = bound(1), hi = bound(2);
        const bytes held_part = raised() ? bytes() : taken(args[0], sought(args[0], host));
        if (raised())
            return true;
        const std::string_view part = held_part.view();
        const std::int64_t at = name[0] == 'r' ? find_last(s, part, lo, hi) : detail::bytes_find(s, part, lo, hi);
        if (at < 0 && name.ends_with("index"))
            return bad_value("subsection not found"), true;
        return give(Any::of_int(at));
    }
    if (name == "count") {
        const Bound lo = bound(1), hi = bound(2);
        const bytes held_part = raised() ? bytes() : taken(args[0], sought(args[0], host));
        if (raised())
            return true;
        return give(Any::of_int(detail::bytes_count(s, held_part.view(), lo, hi)));
    }
    if (name == "startswith" || name == "endswith") {
        const Bound lo = bound(1), hi = bound(2);
        if (raised())
            return true;
        auto fits = [&](std::string_view p) {
            return name == "startswith" ? detail::bytes_startswith(s, p, lo, hi) : detail::bytes_endswith(s, p, lo, hi);
        };
        if (is_buffer(args[0]))
            return give(Any::of_bool(fits(byte_view(args[0]))));
        list<Any> options;
        if (std::string_view(type_name(args[0])) != "tuple" || !host.items(args[0], options))
            return bad_type(std::string(name) + " first arg must be bytes or a tuple of bytes, not " + tp_name(args[0])), true;
        for (const Any& p : options) {
            const std::string_view part = need_bytes(p);
            if (raised())
                return true;
            if (fits(part))
                return give(Any::of_bool(true));
        }
        return give(Any::of_bool(false));
    }
    if (name == "strip" || name == "lstrip" || name == "rstrip") {
        const bool left = name != "rstrip", right = name != "lstrip";
        if (npos == 0 || args[0].is_none())
            return give(like(self, detail::bytes_strip(s, left, right)));
        const std::string_view chars = need_bytes(args[0]);
        return raised() || give(like(self, detail::bytes_strip(s, chars, left, right)));
    }
    if (name == "split" || name == "rsplit") {
        if (!a.keywords({"sep", "maxsplit"}))
            return true;
        const Any *sep = a.get(0, "sep"), *most = a.get(1, "maxsplit");
        const std::int64_t n = most == nullptr ? -1 : sized(*most);
        if (raised())
            return true;
        if (sep == nullptr || sep->is_none())
            return name == "split" ? pieces_of(detail::ByteSplit(s, n)) : parts(split_right(s, nullptr, n), BytesResult::List);
        const std::string_view by = need_bytes(*sep);
        if (raised())
            return true;
        if (by.empty())
            return bad_value("empty separator"), true;
        return name == "split" ? pieces_of(detail::ByteSplit(s, by, n)) : parts(split_right(s, &by, n), BytesResult::List);
    }
    if (name == "splitlines") {
        if (!a.keywords({"keepends"}))
            return true;
        const Any* keep = a.get(0, "keepends");
        const bool ends = keep != nullptr && host.truth(*keep);
        return raised() || parts(lines_of(s, ends), BytesResult::List);
    }
    if (name == "partition" || name == "rpartition") {
        const std::string_view by = need_bytes(args[0]);
        if (raised())
            return true;
        if (by.empty())
            return bad_value("empty separator"), true;
        const std::size_t at = name[0] == 'r' ? s.rfind(by) : s.find(by);
        if (at == std::string_view::npos)
            return parts(name[0] == 'r' ? std::vector<std::string_view>{{}, {}, s} : std::vector<std::string_view>{s, {}, {}}, BytesResult::Tuple);
        return parts({s.substr(0, at), by, s.substr(at + by.size())}, BytesResult::Tuple);
    }
    if (name == "join") {
        list<Any> items;
        if (!host.items(args[0], items))
            return bad_type("can only join an iterable"), true;
        if (raised())
            return true;
        std::int64_t i = 0;
        for (Int at(0); at < items.size(); at = at + Int(1))
            if (Any x; held_value(items[at], "bytes", x))   // (an object of a class below bytes)
                items.set(at, x);
        for (const Any& x : items) {
            if (!is_buffer(x))
                return bad_type("sequence item " + std::to_string(i) + ": expected a bytes-like object, " + tp_name(x) + " found"), true;
            ++i;
        }
        std::string out;
        i = 0;
        for (const Any& x : items) {
            if (i++ > 0)
                out += s;
            out += byte_view(x);
        }
        return give(like(self, out));
    }
    if (name == "replace") {
        for (const std::size_t i : {std::size_t{0}, std::size_t{1}})
            if ((void)need_bytes(args[i]); raised())
                return true;
        const std::int64_t most = npos > 2 ? sized(args[2]) : -1;
        if (raised())
            return true;
        return is_bytearray(self) ? give(box(bytearray::replaced(s, byte_view(args[0]), byte_view(args[1]), most)))
                                  : give(box(bytes::replaced(s, byte_view(args[0]), byte_view(args[1]), most)));
    }
    if (name == "removeprefix" || name == "removesuffix") {
        const std::string_view part = need_bytes(args[0]);
        if (raised())
            return true;
        const bool there = name == "removeprefix" ? s.starts_with(part) : s.ends_with(part);
        return give(like(self, !there ? s : name == "removeprefix" ? s.substr(part.size()) : s.substr(0, s.size() - part.size())));
    }
    if (name == "decode") {
        if (!a.keywords({"encoding", "errors"}))
            return true;
        const str encoding = a.codec(0, "encoding", "utf-8"), errors = raised() ? str() : a.codec(1, "errors", "strict");
        return raised() || give(box(bytes(s).decode_named(encoding, errors)));
    }
    if (name == "hex") {
        if (!a.keywords({"sep", "bytes_per_sep"}))
            return true;
        const Any *sep = a.get(0, "sep"), *group = a.get(1, "bytes_per_sep");
        const std::int64_t n = group == nullptr ? 1 : sized(*group);
        if (raised())
            return true;
        if (sep == nullptr)
            return give(box(detail::bytes_hex(s)));
        if (sep->kind() != Kind::Str && !is_bytes_like(*sep))
            return bad_type(sep->is_none() || whole(*sep) || sep->kind() == Kind::Float ? "object of type " + quote(*sep) + " has no len()"
                                                                                 : "sep must be str or bytes."), true;
        const str text = sep->kind() == Kind::Str ? text_in(*sep) : str();
        const std::string_view by = sep->kind() == Kind::Str ? text.view() : byte_view(*sep);
        if (sep->kind() == Kind::Str ? text.size() != Int(1) : by.size() != 1)
            return bad_value("sep must be length 1."), true;
        if (static_cast<unsigned char>(by[0]) >= 128)
            return bad_value("sep must be ASCII."), true;
        return give(box(str(hex_grouped(s, by[0], n))));
    }
    if (name == "center" || name == "ljust" || name == "rjust") {
        const std::int64_t width = sized(args[0]);
        if (raised())
            return true;
        char fill = ' ';
        if (npos > 1) {
            if (!is_bytes_like(args[1]))
                return bad_type(std::string(name) + "() argument 2 must be a byte string of length 1, not " + tp_name(args[1])), true;
            if (byte_view(args[1]).size() != 1)
                return bad_type(std::string(name) + "(): argument 2 must be a byte string of length 1, not a " + tp_name(args[1]) + " object of length "
                         + std::to_string(byte_view(args[1]).size())), true;
            fill = byte_view(args[1])[0];
        }
        const auto n = static_cast<std::int64_t>(s.size());
        if (width <= n)
            return give(like(self, s));
        const std::int64_t gap = width - n;
        if (!check_request(static_cast<std::uint64_t>(width), static_cast<std::uint64_t>(width)))
            return true;
        const std::int64_t left = name == "ljust" ? 0 : name == "rjust" ? gap : gap / 2 + (gap & width & 1);
        return give(like(self, std::string(static_cast<std::size_t>(left), fill) + std::string(s) + std::string(static_cast<std::size_t>(gap - left), fill)));
    }
    if (name == "zfill") {
        const std::int64_t width = sized(args[0]), gap = width - static_cast<std::int64_t>(s.size());
        if (raised())
            return true;
        if (gap <= 0)
            return give(like(self, s));
        if (!check_request(static_cast<std::uint64_t>(width), static_cast<std::uint64_t>(width)))
            return true;
        const std::size_t sign = !s.empty() && (s[0] == '+' || s[0] == '-') ? 1 : 0;
        return give(like(self, std::string(s.substr(0, sign)) + std::string(static_cast<std::size_t>(gap), '0') + std::string(s.substr(sign))));
    }
    if (name == "expandtabs") {
        if (!a.keywords({"tabsize"}))
            return true;
        const Any* tab = a.get(0, "tabsize");
        const Int size = tab == nullptr ? Int(8) : taken(*tab, need_whole(*tab, host));
        if (raised())
            return true;
        if (size > INT32_MAX || size < INT32_MIN)
            return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int"), true;
        return give(like(self, expanded(s, size.value())));
    }
    if (name == "translate") {
        const Any *table = a.get(0, "table"), *removed = a.get(1, "delete");
        if (table == nullptr || nkw > (removed == nullptr ? 0u : 1u))
            return false;
        return give(table_mapped(self, *table, removed));
    }
    if (name == "upper" || name == "lower")
        return is_bytearray(self) ? give(box(bytearray::cased(s, name == "upper"))) : give(box(bytes::cased(s, name == "upper")));
    if (name == "title" || name == "capitalize" || name == "swapcase")
        return give(like(self, mapped_case(s, name)));
    if (name == "isupper" || name == "islower")
        return give(Any::of_bool(one_case(s, name == "isupper")));
    if (name == "istitle")
        return give(Any::of_bool(titled(s)));
    if (name == "isascii")
        return give(Any::of_bool(std::all_of(s.begin(), s.end(), [](char c) { return static_cast<unsigned char>(c) < 128; })));
    if (name == "isdigit")
        return give(Any::of_bool(every(s, is_digit)));
    if (name == "isalpha")
        return give(Any::of_bool(every(s, is_alpha)));
    if (name == "isspace")
        return give(Any::of_bool(every(s, is_space)));
    if (name == "isalnum")
        return give(Any::of_bool(every(s, [](char c) { return is_alpha(c) || is_digit(c); })));
    return false;
}

Any bytes_new(bool array, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, const BytesHost& host)
{
    using namespace byte_ops;
    const Args a{array ? "bytearray" : "bytes", args, npos, kw, nkw};
    if (npos + nkw > 3)
        return bad_type(std::string(a.name) + "() takes at most 3 arguments (" + std::to_string(npos + nkw) + " given)"), Any();
    if (!a.keywords({"source", "encoding", "errors"}))
        return Any();
    auto make = [&](std::string_view raw) { return array ? box(bytearray(raw)) : box(bytes(raw)); };
    const Any* source = a.get(0, "source");
    // (an object of a class below str: its text)
    Any text;
    const bool below = source != nullptr && source->kind() != Kind::Str && plain_value(*source, text) && text.kind() == Kind::Str;
    const bool encoded = a.get(1, "encoding") != nullptr || a.get(2, "errors") != nullptr;
    if (encoded) {
        const str encoding = a.codec(1, "encoding", "utf-8"), errors = raised() ? str() : a.codec(2, "errors", "strict");
        if (raised())
            return Any();
        if (below)
            source = &text;
        if (source == nullptr || source->kind() != Kind::Str)
            return bad_type(std::string(a.get(1, "encoding") != nullptr ? "encoding" : "errors") + " without a string argument"), Any();
        const bytes made = encode_named(text_in(*source), encoding, errors);
        return raised() ? Any() : make(made.view());
    }
    if (source == nullptr)
        return make({});
    if (source->kind() == Kind::Str)
        return bad_type("string argument without an encoding"), Any();
    if (is_bytes(*source) && !array)
        return *source;
    if (is_buffer(*source))
        return make(std::string(byte_view(*source)));
    if (Any own; !array && host.as_bytes(*source, own)) {
        if (!raised() && !is_bytes(own))
            return bad_type(std::string("__bytes__ returned non-bytes (type ") + tp_name(own) + ")"), Any();
        return own;
    }
    if (below)
        return bad_type("string argument without an encoding"), Any();
    const Any n = source->type() == &ListObject<Any>::descriptor || source->type() == &tuple_type ? Any() : host.index(*source);
    if (raised())
        return Any();
    if (whole(n)) {
        const Int count = Int(index_sized(n, false));
        if (raised())
            return Any();
        if (count < Int(0))
            return bad_value("negative count"), Any();
        return array ? box(bytearray::of_count(count)) : box(bytes::of_count(count));
    }
    list<Any> items;
    if (!host.items(*source, items))
        return bad_type("cannot convert " + quote(*source) + " object to " + std::string(a.name)), Any();
    if (raised())
        return Any();
    const bytes made = ints_of(items, host, array ? "byte" : "bytes");
    return raised() ? Any() : array ? make(made.view()) : box(made);
}

Any str_encode(const str& s, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw)
{
    using namespace byte_ops;
    const Args a{"encode", args, npos, kw, nkw};
    if (npos + nkw > 2)
        return bad_type("encode() takes at most 2 arguments (" + std::to_string(npos + nkw) + " given)"), Any();
    if (!a.keywords({"encoding", "errors"}))
        return Any();
    const str encoding = a.codec(0, "encoding", "utf-8"), errors = raised() ? str() : a.codec(1, "errors", "strict");
    return raised() ? Any() : box(encode_named(s, encoding, errors));
}

Any str_decoded(const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw)
{
    using namespace byte_ops;
    const Args a{"str", args, npos, kw, nkw};
    if (npos + nkw > 3)
        return bad_type("str() takes at most 3 arguments (" + std::to_string(npos + nkw) + " given)"), Any();
    if (!a.keywords({"object", "encoding", "errors"}))
        return Any();
    const str encoding = a.codec(1, "encoding", "utf-8"), errors = raised() ? str() : a.codec(2, "errors", "strict");
    if (raised())
        return Any();
    const Any* source = a.get(0, "object");
    if (source == nullptr)
        return box(str());
    if (Any text; source->kind() == Kind::Str || (plain_value(*source, text) && text.kind() == Kind::Str))
        return bad_type("decoding str is not supported"), Any();
    if (!is_buffer(*source))
        return bad_type("decoding to str: need a bytes-like object, " + std::string(tp_name(*source)) + " found"), Any();
    return box(bytes(byte_view(*source)).decode_named(encoding, errors));
}

Any bytes_number(const Any& a, bool floating)
{
    using namespace byte_ops;
    const std::string_view s = byte_view(a);
    // (read as text where every byte is ASCII: CPython takes no other digits in a bytes)
    const bool ascii = std::all_of(s.begin(), s.end(), [](char c) { return static_cast<unsigned char>(c) < 128; });
    if (floating) {
        double value = 0;
        if (!ascii || !detail::parse_float(s, value))
            return bad_value("could not convert string to float: " + (is_bytearray(a) ? to_text(array_of(a)) : is_array(a) ? to_text(array_shown(a)) : to_text(bytes(s)))), Any();
        return Any::of_float(value);
    }
    std::int64_t value = 0;
    if (!ascii || detail::parse_int(s, value) == 1)
        return bad_value("invalid literal for int() with base 10: " + to_text(bytes(s))), Any();
    return Any::of_int(snakehead::parse_int(str(s)));
}

namespace byte_ops {
// the byteorder= and signed= of int's two methods; `first` the name of the argument before them
struct Order {
    str byteorder;
    bool is_signed = false;
    Order(const Args& a, std::string_view first, const BytesHost& host)
    {
        if (a.npos > 2) {
            bad_type(std::string(a.name) + "() takes at most 2 positional arguments (" + std::to_string(a.npos + a.nkw) + " given)");
            return;
        }
        if (!a.keywords({first, "byteorder", "signed"}))
            return;
        byteorder = a.codec(1, "byteorder", "big");
        if (raised())
            return;
        const Any* s = a.get(2, "signed");
        is_signed = s != nullptr && !raised() && host.truth(*s);
    }
};
}  // namespace byte_ops

Any int_to_bytes(const Any& self, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw, const BytesHost& host)
{
    using namespace byte_ops;
    const Args a{"to_bytes", args, npos, kw, nkw};
    const Order order(a, "length", host);
    if (raised())
        return Any();
    const Any* length = a.get(0, "length");
    const Int n = length == nullptr ? Int(1) : need_whole(*length, host);
    if (raised())
        return Any();
    const bytes r = snakehead::int_to_bytes(int_in(self), n, order.byteorder, order.is_signed);
    return raised() ? Any() : box(r);
}

bool type_method(std::string_view type, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
                 const BytesHost& host, Any& out)
{
    using namespace byte_ops;
    if ((type == "bytes" || type == "bytearray") && name == "fromhex") {
        if (nkw != 0 || npos != 1)
            return bad_type(std::string(type) + ".fromhex() takes " + (nkw != 0 ? "no keyword arguments" : "exactly one argument (" + std::to_string(npos) + " given)")), true;
        if (args[0].kind() != Kind::Str)
            return bad_type(std::string("fromhex() argument must be str or bytes-like, not ") + tp_name(args[0])), true;
        out = type == "bytes" ? box(bytes::fromhex(text_in(args[0]))) : box(bytearray::fromhex(text_in(args[0])));
        return true;
    }
    if ((type == "bytes" || type == "bytearray") && name == "maketrans") {
        if (nkw != 0 || npos != 2)
            return bad_type(nkw != 0 ? std::string(type) + ".maketrans() takes no keyword arguments" : "maketrans expected 2 arguments, got " + std::to_string(npos)), true;
        for (const Any* const x : {args, args + 1})
            if (!is_buffer(*x))
                return bad_type("a bytes-like object is required, not '" + tp_name(*x) + "'"), true;
        const bytes from(byte_view(args[0])), to(byte_view(args[1]));
        const bytes table = bytes_maketrans(ByteView(from), ByteView(to));
        if (!raised())
            out = box(table);
        return true;
    }
    if (type == "float" && name == "from_number") {
        if (nkw != 0 || npos != 1)
            return bad_type(std::string("float.from_number() takes ") + (nkw != 0 ? "no keyword arguments" : "exactly one argument (" + std::to_string(npos) + " given)")), true;
        out = host.real(args[0]);
        if (!raised() && out.kind() != Kind::Float)
            return bad_type("must be real number, not " + tp_name(args[0])), true;
        return true;
    }
    if (type != "int" || name != "from_bytes")
        return false;
    const Args a{name, args, npos, kw, nkw};
    const Order order(a, "bytes", host);
    if (raised())
        return true;
    const Any* source = a.get(0, "bytes");
    if (source == nullptr)
        return bad_type("from_bytes() missing required argument 'bytes' (pos 1)"), true;
    if (order.byteorder != "little" && order.byteorder != "big")
        return bad_value("byteorder must be either 'little' or 'big'"), true;
    std::string raw;
    if (is_buffer(*source))
        raw = byte_view(*source);
    else {
        list<Any> items;
        if (source->kind() == Kind::Str || !host.items(*source, items))
            return bad_type("cannot convert " + quote(*source) + " object to bytes"), true;
        if (raised())
            return true;
        raw = ints_of(items, host, "bytes").view();
        if (raised())
            return true;
    }
    const Int v = snakehead::int_from_bytes(bytes(std::string_view(raw)), order.byteorder, order.is_signed);
    if (raised())
        return true;
    out = Any::of_int(v);
    return true;
}

}  // namespace snakehead::dyn
