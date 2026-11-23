// snakehead::str and text output: str's methods, print(), repr in Python's spelling,
// f-string pieces. A str is immutable UTF-8 in a heap object, which also keeps
// its length in code points: indexes and lengths are in code points, as in
// Python, and a string that is all ASCII is indexed directly.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <cstdio>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#endif

#include "core.hpp"
#include "list.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// One heap object, immutable: the header, then the UTF-8 bytes and a NUL (a host may pass
// them to a C API). No destructor and no finalizer.
struct StrObject : Object {
    static const Descriptor descriptor;
    std::int64_t length = 0;   // in code points; size when all ASCII
    std::size_t size = 0;      // in bytes
    const char* data() const { return reinterpret_cast<const char*>(this + 1); }
    char* data() { return reinterpret_cast<char*>(this + 1); }
};

class str {
public:
    str() : o_(nullptr) {}
    str(const char* text);
    // Explicit, so that std::string arithmetic inside the runtime never turns into
    // str arithmetic; a C string literal converts implicitly, as generated code needs.
    explicit str(std::string text);
    explicit str(std::string_view text);   // the host boundary: UTF-8 with a length
    std::string text() const;   // a copy (the bytes are view())
    std::string_view view() const;

    Int size() const { return o_ != nullptr ? o_->length : 0; }   // in code points

    // s[i]: the code point at i as a str; negative indexes; IndexError past either end
    SNAKEHEAD_INLINE str operator[](Int index) const
    {
        const std::int64_t n = size().value();
        std::int64_t i = index.value();
        if (i < 0)
            i += n;
        if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(n)) [[unlikely]]
            fault(FaultKind::IndexError, "string index out of range");
        return unchecked(i);
    }
    str unchecked(std::int64_t i) const;

    // s[start:stop], clamped as Python does (the compiler passes 0 and len(s) for
    // omitted bounds)
    str slice(Int start, Int stop) const;

    bool contains(const str& part) const;   // part in s
    bool startswith(const str& prefix) const;
    bool endswith(const str& suffix) const;
    Int find(const str& part) const;         // in code points; -1 when absent
    Int count(const str& part) const;
    str replace(const str& old, const str& replacement) const;

    // Without an argument, Python's whitespace (str.isspace); with one, those characters.
    str strip() const;
    str lstrip() const;
    str rstrip() const;
    str strip(const str& chars) const;
    str lstrip(const str& chars) const;
    str rstrip(const str& chars) const;

    list<str> split() const;   // on runs of whitespace, no empty parts
    SNAKEHEAD_INLINE list<str> split(const str& separator) const
    {
        if (separator.view().empty()) [[unlikely]]
            fault(FaultKind::ValueError, "empty separator");
        return split_on(separator);
    }
    list<str> split_on(const str& separator) const;
    str join(const list<str>& parts) const;   // separator.join(parts)

    // Case and class methods on ASCII text: a character outside ASCII faults (ValueError),
    // since the runtime has no Unicode tables yet. isspace() and isascii() take any text.
    // The names end in _: the C library may define isascii and the like as macros. The
    // checks are inline, so that a fault is reported at the caller's line.
    SNAKEHEAD_INLINE str upper() const { return ascii("upper").upper_ascii(); }
    SNAKEHEAD_INLINE str lower() const { return ascii("lower").lower_ascii(); }
    SNAKEHEAD_INLINE str capitalize() const { return ascii("capitalize").capitalize_ascii(); }
    SNAKEHEAD_INLINE str title() const { return ascii("title").title_ascii(); }
    SNAKEHEAD_INLINE str swapcase() const { return ascii("swapcase").swapcase_ascii(); }
    SNAKEHEAD_INLINE bool isdigit_() const { return ascii("isdigit").all_digits(); }
    SNAKEHEAD_INLINE bool isdecimal_() const { return ascii("isdecimal").all_digits(); }
    SNAKEHEAD_INLINE bool isnumeric_() const { return ascii("isnumeric").all_digits(); }
    SNAKEHEAD_INLINE bool isalpha_() const { return ascii("isalpha").all_letters(false); }
    SNAKEHEAD_INLINE bool isalnum_() const { return ascii("isalnum").all_letters(true); }
    SNAKEHEAD_INLINE bool isupper_() const { return ascii("isupper").cased_as(true); }
    SNAKEHEAD_INLINE bool islower_() const { return ascii("islower").cased_as(false); }
    bool isspace_() const;
    bool isascii_() const;

    // Padding to a width in code points; a fill character must be one (TypeError otherwise).
    str zfill(Int width) const;
    str center(Int width) const { return padded(width, " ", '^'); }
    str ljust(Int width) const { return padded(width, " ", '<'); }
    str rjust(Int width) const { return padded(width, " ", '>'); }
    SNAKEHEAD_INLINE str center(Int width, const str& fill) const { return padded(width, fill_char(fill), '^'); }
    SNAKEHEAD_INLINE str ljust(Int width, const str& fill) const { return padded(width, fill_char(fill), '<'); }
    SNAKEHEAD_INLINE str rjust(Int width, const str& fill) const { return padded(width, fill_char(fill), '>'); }

    Int rfind(const str& part) const;    // -1 when absent
    SNAKEHEAD_INLINE Int index(const str& part) const   // ValueError when absent
    {
        const Int i = find(part);
        if (i.value() < 0) [[unlikely]]
            fault(FaultKind::ValueError, "substring not found");
        return i;
    }
    SNAKEHEAD_INLINE Int rindex(const str& part) const
    {
        const Int i = rfind(part);
        if (i.value() < 0) [[unlikely]]
            fault(FaultKind::ValueError, "substring not found");
        return i;
    }

    list<str> chars() const;   // for c in s: each code point as a str

    void trace_fields(Tracer& t) const { t.mark(o_); }

private:
    SNAKEHEAD_INLINE const str& ascii(const char* method) const
    {
        if (!isascii_()) [[unlikely]]
            fault(FaultKind::ValueError, outside_ascii(method));
        return *this;
    }
    static const char* outside_ascii(const char* method);   // the fault's text
    SNAKEHEAD_INLINE static const char* fill_char(const str& fill)
    {
        if (fill.size().value() != 1) [[unlikely]]
            fault(FaultKind::TypeError, "The fill character must be exactly one character long");
        return fill.view().data();   // NUL-terminated
    }
    str upper_ascii() const;
    str lower_ascii() const;
    str capitalize_ascii() const;
    str title_ascii() const;
    str swapcase_ascii() const;
    bool all_digits() const;
    bool all_letters(bool or_digits) const;
    bool cased_as(bool upper) const;
    str padded(Int width, const char* fill, char how) const;

    StrObject* o_;
};

// len(s)
inline Int len(const str& s) { return s.size(); }

// Comparison in code point order, which is UTF-8's byte order.
inline bool operator==(const str& a, const str& b) { return a.view() == b.view(); }
inline bool operator!=(const str& a, const str& b) { return a.view() != b.view(); }
inline bool operator<(const str& a, const str& b) { return a.view() < b.view(); }
inline bool operator<=(const str& a, const str& b) { return a.view() <= b.view(); }
inline bool operator>(const str& a, const str& b) { return a.view() > b.view(); }
inline bool operator>=(const str& a, const str& b) { return a.view() >= b.view(); }

str operator+(const str& a, const str& b);
str repeat(const str& s, std::int64_t times);
// s * n and n * s
SNAKEHEAD_INLINE str operator*(const str& s, Int times)
{
    if (times.value() > 0 && static_cast<std::uint64_t>(s.view().size()) * static_cast<std::uint64_t>(times.value()) >
                                 (std::uint64_t(1) << 40)) [[unlikely]]
        fault(FaultKind::MemoryError, "repeated string is too long");
    return repeat(s, times.value());
}
SNAKEHEAD_INLINE str operator*(Int times, const str& s) { return s * times; }

// s += t and s *= n: a new str in s, as in Python (a str is immutable)
inline str& operator+=(str& a, const str& b)
{
    a = a + b;
    return a;
}
SNAKEHEAD_INLINE str& operator*=(str& s, Int times)
{
    s = s * times;
    return s;
}

// repr(s): quoted and escaped as CPython does. Code points CPython escapes as not
// printable: controls, C1 controls, separators other than space, format
// characters, surrogates, private use and noncharacters, from a fixed list
// rather than the Unicode tables (unassigned code points are shown as they are).
str repr(const str& s);

// The text of a failed assert's AssertionError, for snakehead::fault. Not inlined, so that the
// fault is reported at the assert's line; the line number, unused, keeps the C++ compiler
// from merging the fault calls of two asserts into one.
SNAKEHEAD_NOINLINE const char* assertion_text(const str& message, int line);
SNAKEHEAD_NOINLINE const char* assertion_text(int line);

namespace detail {
std::int32_t single_code_point(const str& s);   // -1 when len(s) != 1
bool parse_float(std::string_view text, double& out);
// int(s): 0 for a valid decimal literal (in out), 1 for an invalid one, 2 for one beyond 64 bits
int parse_int(std::string_view text, std::int64_t& out);
}  // namespace detail

// ord(c)
SNAKEHEAD_INLINE Int ord(const str& c)
{
    const std::int32_t code = detail::single_code_point(c);
    if (code < 0) [[unlikely]] {
        char message[96];
        const int n = std::snprintf(message, sizeof message,
                                    "ord() expected a character, but string of length %lld found",
                                    static_cast<long long>(c.size().value()));
        fault_message(FaultKind::TypeError, message, static_cast<std::size_t>(n));
    }
    return code;
}

str chr_unchecked(std::int64_t code);

// f"{x:spec}": Python's format-spec mini-language, for a spec the compiler has checked
// ([[fill]align][sign][#][0][width][,|_][.precision][type]).
str format_int(Int v, const char* spec);
str format_float(double v, const char* spec);
str format_str(const str& s, const char* spec);
str format_bool(bool v, const char* spec);   // as an int, as bool.__format__ does with a spec
// chr(i)
SNAKEHEAD_INLINE str chr(Int code)
{
    if (code.value() < 0 || code.value() > 0x10FFFF) [[unlikely]]
        fault(FaultKind::ValueError, "chr() arg not in range(0x110000)");
    return chr_unchecked(code.value());
}

// float(s): Python's syntax (surrounding whitespace, underscores between digits,
// inf/infinity/nan in any case); ValueError otherwise.
SNAKEHEAD_INLINE double parse_float(const str& s)
{
    double value = 0.0;
    if (!detail::parse_float(s.view(), value)) [[unlikely]] {
        fault_built(FaultKind::ValueError, [&] {
            std::string message = "could not convert string to float: ";
            message += repr(s).view();
            return message;
        });
    }
    return value;
}

// Dict keys and set elements: int, str, bool.
inline std::uint64_t hash_key(Int v)
{
    auto x = static_cast<std::uint64_t>(v.value());   // splitmix64's finaliser
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}
inline std::uint64_t hash_key(bool v) { return hash_key(Int(v ? 1 : 0)); }
std::uint64_t hash_key(const str& s);
inline bool key_equal(Int a, Int b) { return a == b; }
inline bool key_equal(bool a, bool b) { return a == b; }
inline bool key_equal(const str& a, const str& b) { return a.view() == b.view(); }

// The text of a value, as print() and f-strings show it.
std::string to_text(const str& s);
std::string to_text(std::int64_t v);
std::string to_text(Int v);
std::string to_text(int v);
std::string to_text(double v);          // repr(): shortest round trip, Python's spelling
std::string to_text(bool v);
std::string to_text(const char* s);
inline std::string to_text(const std::string& s) { return s; }   // fixed() pieces
inline std::string to_text(std::nullptr_t) { return "None"; }      // print(None)

template <class T>
auto to_text(T* object) -> decltype(object->repr_(), std::string())
{
    return object->repr_().text();
}

// a frozen value dataclass: a struct with its repr_
template <class T>
auto to_text(const T& value) -> decltype(value.repr_(), std::string())
{
    return value.repr_().text();
}

// tuples, as (1, 'a') and a 1-tuple as (1,); declared before repr_text, which finds them for
// elements (argument-dependent lookup would look in std only)
template <class A, class B>
std::string to_text(const std::pair<A, B>& p);
template <class... Ts>
std::string to_text(const std::tuple<Ts...>& t);

// An element as a container shows it: strs by repr, everything else as print does.
inline std::string repr_text(const str& s) { return repr(s).text(); }
template <class T>
std::string repr_text(const T& v)
{
    return to_text(v);
}

template <class A, class B>
std::string to_text(const std::pair<A, B>& p)
{
    std::string out = "(";
    out += repr_text(p.first);
    out += ", ";
    out += repr_text(p.second);
    out += ")";
    return out;
}

template <class... Ts>
std::string to_text(const std::tuple<Ts...>& t)
{
    std::string out = "(";
    bool first = true;
    std::apply([&](const auto&... xs) { ((out += (first ? "" : ", "), out += repr_text(xs), first = false), ...); }, t);
    if (sizeof...(Ts) == 1)
        out += ",";
    out += ")";
    return out;
}

// print([1, 'a'])
template <class T>
std::string to_text(const list<T>& xs)
{
    std::string out = "[";
    bool first = true;
    for (const T& x : xs) {
        if (!first)
            out += ", ";
        out += repr_text(x);
        first = false;
    }
    return out + "]";
}

// str(x)
inline str to_str(const str& s) { return s; }
inline str to_str(Int v) { return str(to_text(v)); }
inline str to_str(double v) { return str(to_text(v)); }
inline str to_str(bool v) { return str(to_text(v)); }

// f"{x:.3f}"
std::string fixed(double v, int digits);

// f"..." pieces joined.
template <class... Parts>
str format(const Parts&... parts)
{
    std::string out;
    ((out += to_text(parts)), ...);
    return str(std::move(out));
}

void write_line(std::FILE* stream, const std::string& line);

// print(a, b, ...) with Python's separator and end.
template <class... Args>
void print(const Args&... args)
{
    std::string line;
    bool first = true;
    ((line += (first ? "" : " "), line += to_text(args), first = false), ...);
    write_line(stdout, line);
}

// print(..., file=sys.stderr)
template <class... Args>
void print_stderr(const Args&... args)
{
    std::string line;
    bool first = true;
    ((line += (first ? "" : " "), line += to_text(args), first = false), ...);
    write_line(stderr, line);
}

}  // namespace snakehead
