// SPDX-License-Identifier: MIT
// Snakehead runtime, bytes and bytearray: construction, the methods' work over the bytes,
// the codecs (UTF-8, ASCII, Latin-1) with CPython's errors, repr() and hash().
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/builtins.hpp"
#include "snakehead/bytes.hpp"
#include "snakehead/threads.hpp"
#endif

namespace snakehead {

const GcType BytesObject::gc_type = heap_type<BytesObject>();
const Descriptor BytesObject::descriptor{"bytes", nullptr, &BytesObject::gc_type, "builtins", type_id("builtins", "bytes"),
                                         Kind::Class, 0, object_offset_of<BytesObject>};
const GcType ByteArrayObject::gc_type = heap_type<ByteArrayObject>();
const Descriptor ByteArrayObject::descriptor{"bytearray", nullptr, &ByteArrayObject::gc_type, "builtins",
                                             type_id("builtins", "bytearray"), Kind::Class, 0, object_offset_of<ByteArrayObject>};

namespace detail {
namespace {
// How often each lent bytearray or array is lent, by its address: a cdata that ends does not read
// the object, which the same collection may free. An object in it stays where it is (ffi.hpp, Lent).
std::mutex lent_lock;
std::unordered_map<const void*, int> lent_count;
}  // namespace

void count_lent(const Object* o, int change)
{
    std::lock_guard<std::mutex> hold(lent_lock);
    if ((lent_count[o] += change) <= 0)
        lent_count.erase(o);
}

bool still_lent(const Object* o)
{
    std::lock_guard<std::mutex> hold(lent_lock);
    return lent_count.count(o) != 0;
}

void fault_lent(const ByteArrayObject*) { fault(FaultKind::BufferError, "Existing exports of data: object cannot be re-sized"); }
}  // namespace detail

namespace {

// A new bytes object of n zeros: one allocation, the bytes and a NUL after the header.
BytesObject* new_zero_bytes(std::size_t n)
{
    void* p = allocate(sizeof(BytesObject) + n + 1);
    Object* typed = detail::typed_cell<BytesObject>(p);   // the cell is zeroed: the NUL is there
    detail::adopt(p, typed);
    auto* o = detail::construct_typed<BytesObject>(p);
    o->size = n;
    return o;
}

BytesObject* new_bytes_object(std::string_view raw)
{
    BytesObject* o = new_zero_bytes(raw.size());
    if (!raw.empty())
        std::memcpy(o->data(), raw.data(), raw.size());
    return o;
}

// The most bytes(n) gives: CPython's _PyBytes_FromSize refuses n past PY_SSIZE_T_MAX less its
// header (PyBytesObject_SIZE, 33 bytes on a 64-bit platform) with an OverflowError.
constexpr std::uint64_t max_bytes_object = std::uint64_t{INT64_MAX} - 33;

// SPEC.md 4.3's memory rule (check_request, core.hpp) for `count` bytes made at once, the fault
// deferred (false): past `limit` CPython's own size check, the OverflowError `overflow` (none:
// no such check); above 2**60 bytes a MemoryError; beyond what the heap can ever hold the fatal
// error.
bool bytes_fit(std::uint64_t count, std::uint64_t limit, const char* overflow)
{
    if (overflow != nullptr && count > limit) [[unlikely]] {
        detail::defer_fault(FaultKind::OverflowError, overflow, std::strlen(overflow));
        return false;
    }
    if (count > max_request) [[unlikely]] {
        detail::defer_fault(FaultKind::MemoryError, "", 0);
        return false;
    }
    check_request(count, count);   // (only the fatal error is left)
    return true;
}

// CPython's Py_ISSPACE: ASCII whitespace
bool byte_is_space(unsigned char c) { return c == ' ' || (c >= '\t' && c <= '\r'); }

// ADJUST_INDICES: an omitted end is the length; negative positions count from the end
void byte_adjust(Bound start, Bound end, std::int64_t n, std::int64_t& s, std::int64_t& e)
{
    s = start.given ? start.value : 0;
    e = end.given ? end.value : n;
    if (e > n)
        e = n;
    else if (e < 0) {
        e += n;
        if (e < 0)
            e = 0;
    }
    if (s < 0) {
        s += n;
        if (s < 0)
            s = 0;
    }
}

std::string decode_error(const char* codec, std::string_view s, std::size_t start, std::size_t end, const char* why)
{
    char text[200];
    if (end - start == 1)
        std::snprintf(text, sizeof text, "'%s' codec can't decode byte 0x%02x in position %lu: %s", codec,
                      static_cast<unsigned>(static_cast<unsigned char>(s[start])), static_cast<unsigned long>(start), why);
    else
        std::snprintf(text, sizeof text, "'%s' codec can't decode bytes in position %lu-%lu: %s", codec, static_cast<unsigned long>(start),
                      static_cast<unsigned long>(end - 1), why);
    return text;
}

// The message is made here; the inline caller raises it (detail::raise_deferred)
template <class Build>
void defer_built(FaultKind kind, Build build)
{
    const auto message = build();
    detail::defer_fault(kind, message.data(), message.size());
}

void fault_decode(const char* codec, std::string_view s, std::size_t start, std::size_t end, const char* why)
{
    detail::stage_unicode_error(codec, s, start, end, why);
    defer_built(FaultKind::UnicodeDecodeError, [&] { return decode_error(codec, s, start, end, why); });
}

// The code points of a str (UTF-8 here; a lone surrogate from chr() in the three-byte form)
std::vector<char32_t> points_of(std::string_view t)
{
    std::vector<char32_t> out;
    out.reserve(t.size());
    for (std::size_t at = 0; at < t.size();) {
        const auto b = static_cast<unsigned char>(t[at++]);
        if (b < 0x80) {
            out.push_back(b);
            continue;
        }
        int extra = b >= 0xF0 ? 3 : (b >= 0xE0 ? 2 : 1);
        char32_t c = b & (0x3F >> extra);
        for (; extra > 0 && at < t.size(); --extra)
            c = (c << 6) | (static_cast<unsigned char>(t[at++]) & 0x3F);
        out.push_back(c);
    }
    return out;
}

bool is_surrogate(char32_t c) { return c >= 0xD800 && c <= 0xDFFF; }

// CPython's UnicodeEncodeError: the characters from start to end (in code points) that the
// codec cannot take, a run of them together.
void fault_encode(const char* codec, std::string_view text, const std::vector<char32_t>& points, std::size_t start,
                  std::size_t end, const char* why)
{
    detail::stage_unicode_error(codec, text, start, end, why);
    defer_built(FaultKind::UnicodeEncodeError, [&] {
        char text[200];
        if (end - start == 1) {
            const char32_t c = points[start];
            char shown[16];
            if (c < 0x100)
                std::snprintf(shown, sizeof shown, "\\x%02x", static_cast<unsigned>(c));
            else if (c < 0x10000)
                std::snprintf(shown, sizeof shown, "\\u%04x", static_cast<unsigned>(c));
            else
                std::snprintf(shown, sizeof shown, "\\U%08x", static_cast<unsigned>(c));
            std::snprintf(text, sizeof text, "'%s' codec can't encode character '%s' in position %lu: %s", codec, shown,
                          static_cast<unsigned long>(start), why);
        } else
            std::snprintf(text, sizeof text, "'%s' codec can't encode characters in position %lu-%lu: %s", codec,
                          static_cast<unsigned long>(start), static_cast<unsigned long>(end - 1), why);
        return std::string(text);
    });
}

// -- error handlers -----------------------------------------------------------------

// The handlers Snakehead applies: CPython's "strict", "ignore", "replace", "backslashreplace",
// "surrogateescape" (a byte that is not text is a surrogate, U+DC80 to U+DCFF, and back) and
// "surrogatepass" (utf-8 takes surrogates as other characters). Any other name is looked up only when the codec meets an error (CPython
// does the same), and is its LookupError then.
enum class Handler : std::uint8_t { Strict, Ignore, Replace, BackslashReplace, SurrogateEscape, SurrogatePass, Unknown };

Handler handler_named(std::string_view h)
{
    if (h == "strict")
        return Handler::Strict;
    if (h == "ignore")
        return Handler::Ignore;
    if (h == "replace")
        return Handler::Replace;
    if (h == "backslashreplace")
        return Handler::BackslashReplace;
    if (h == "surrogateescape")
        return Handler::SurrogateEscape;
    if (h == "surrogatepass")
        return Handler::SurrogatePass;
    return Handler::Unknown;
}

// CPython's LookupError for a handler it does not know; the fault is deferred, so the codec stops
void fault_handler(std::string_view h)
{
    defer_built(FaultKind::LookupError, [&] { return "unknown error handler name '" + std::string(h) + "'"; });
}

// backslashreplace's escape of a byte a decoder could not take: \xNN
void append_byte_escape(std::string& out, unsigned char b)
{
    char hex[5];
    std::snprintf(hex, sizeof hex, "\\x%02x", static_cast<unsigned>(b));
    out += hex;
}

// backslashreplace's escape of a code point an encoder could not take: \xNN, \uNNNN or \UNNNNNNNN
void append_escape(std::string& out, char32_t c)
{
    char hex[12];
    if (c < 0x100)
        std::snprintf(hex, sizeof hex, "\\x%02x", static_cast<unsigned>(c));
    else if (c < 0x10000)
        std::snprintf(hex, sizeof hex, "\\u%04x", static_cast<unsigned>(c));
    else
        std::snprintf(hex, sizeof hex, "\\U%08x", static_cast<unsigned>(c));
    out += hex;
}

// The UTF-8 form of a code point (a str's bytes are these already, but a handler keeps the
// points that the codec can take)
void append_utf8(std::string& out, char32_t c)
{
    if (c < 0x80)
        out += static_cast<char>(c);
    else if (c < 0x800) {
        out += static_cast<char>(0xC0 | (c >> 6));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
        out += static_cast<char>(0xE0 | (c >> 12));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (c >> 18));
        out += static_cast<char>(0x80 | ((c >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (c & 0x3F));
    }
}

// surrogateescape on the run points[i, end) an encoder could not take: the bytes of those at its
// start that stand for one; gives where the first that does not is (end: none)
std::size_t append_escaped_bytes(std::string& out, const std::vector<char32_t>& points, std::size_t i, std::size_t end)
{
    for (; i < end && points[i] >= 0xDC80 && points[i] <= 0xDCFF; ++i)
        out += static_cast<char>(points[i] - 0xDC00);
    return i;
}

// The length of the ASCII text s starts with
std::size_t ascii_prefix(std::string_view s, std::size_t from = 0)
{
    std::size_t i = from;
    for (std::uint64_t w; i + sizeof w <= s.size(); i += sizeof w) {
        std::memcpy(&w, s.data() + i, sizeof w);
        if ((w & 0x8080808080808080u) != 0)
            break;
    }
    while (i < s.size() && static_cast<unsigned char>(s[i]) < 0x80)
        ++i;
    return i;
}

// One byte or a narrow code point: ASCII (limit 128) or Latin-1 (256), with an error handler:
// a run of code points the codec cannot take is the error range (as in CPython's message), and
// "replace" writes one '?' per code point of it, "backslashreplace" its escapes
bytes encode_narrow_with(const str& s, char32_t limit, const char* codec, const char* why, Handler handler,
                         std::string_view hname)
{
    const std::string_view t = s.view();
    if (ascii_prefix(t) == t.size())
        return bytes(t);
    const std::vector<char32_t> points = points_of(t);
    std::string out;
    out.reserve(points.size());
    for (std::size_t i = 0; i < points.size();) {
        if (points[i] < limit) {
            out += static_cast<char>(points[i]);
            ++i;
            continue;
        }
        std::size_t end = i + 1;
        while (end < points.size() && points[end] >= limit)
            ++end;
        switch (handler) {
        case Handler::Strict: fault_encode(codec, t, points, i, end, why); return bytes();
        case Handler::Unknown: fault_handler(hname); return bytes();
        case Handler::Ignore: break;
        case Handler::Replace: out.append(end - i, '?'); break;
        case Handler::BackslashReplace:
            for (std::size_t k = i; k < end; ++k)
                append_escape(out, points[k]);
            break;
        case Handler::SurrogateEscape: i = append_escaped_bytes(out, points, i, end); [[fallthrough]];
        case Handler::SurrogatePass:
            if (i < end)
                return fault_encode(codec, t, points, i, end, why), bytes();
            break;
        }
        i = end;
    }
    return bytes(out);
}

}  // namespace

bytes::bytes(std::string_view raw) : o_(raw.empty() ? nullptr : new_bytes_object(raw)) {}

bytes bytes::make_count(Int n)
{
    if (n.repeat_count() < 0) [[unlikely]] {
        detail::defer_fault(FaultKind::ValueError, "negative count", 14);
        return bytes();
    }
    if (!bytes_fit(static_cast<std::uint64_t>(n.repeat_count()), max_bytes_object, "byte string is too large")) [[unlikely]]
        return bytes();
    return n.repeat_count() == 0 ? bytes() : bytes::of_object(new_zero_bytes(static_cast<std::size_t>(n.repeat_count())));
}

bytes bytes::make_ints(const list<Int>& given)
{
    const list<Int> xs = given.stable();   // (at one moment, T7)
    std::string out;
    out.reserve(static_cast<std::size_t>(xs.size().value()));
    for (const Int& x : xs) {
        if (!detail::is_byte(x)) [[unlikely]] {
            detail::defer_fault(FaultKind::ValueError, "bytes must be in range(0, 256)", 30);
            return bytes();
        }
        out += static_cast<char>(x.value());
    }
    return bytes(out);
}

bytearray bytearray::make_count(Int n)
{
    bytearray out;
    if (n.repeat_count() < 0) [[unlikely]] {
        detail::defer_fault(FaultKind::ValueError, "negative count", 14);
        return out;
    }
    if (!bytes_fit(static_cast<std::uint64_t>(n.repeat_count()), UINT64_MAX, nullptr)) [[unlikely]]
        return out;
    out.o_->items.assign(static_cast<std::size_t>(n.repeat_count()), 0);
    return out;
}

bytearray bytearray::make_ints(const list<Int>& given)
{
    const list<Int> xs = given.stable();
    bytearray out;
    out.o_->items.reserve(static_cast<std::size_t>(xs.size().value()));
    for (const Int& x : xs) {
        if (!detail::is_byte(x)) [[unlikely]] {
            detail::defer_fault(FaultKind::ValueError, "byte must be in range(0, 256)", 29);
            return out;
        }
        out.o_->items.push_back(static_cast<std::uint8_t>(x.value()));
    }
    return out;
}

std::string bytearray::extended_slice_message(std::int64_t given, std::int64_t positions)
{
    return "attempt to assign bytes of size " + std::to_string(given) + " to extended slice of size " + std::to_string(positions);
}

bool bytearray::replace_slice(Bound start, Bound stop, Int step, const std::string& values) const
{
    const LockedWrite hold(o_);
    const auto n = static_cast<std::int64_t>(o_->items.size());
    const SliceRange r = slice_range(start, stop, step, n);
    const auto* v = reinterpret_cast<const std::uint8_t*>(values.data());
    if (r.step != 1 && r.count != static_cast<std::int64_t>(values.size())) [[unlikely]]
        return true;   // (another thread resized it since the count was checked)
    if (r.step == 1) {
        if (static_cast<std::int64_t>(values.size()) != r.count && detail::held_fast(o_)) [[unlikely]]
            return false;
        const std::int64_t lo = r.start, hi = r.start + r.count;
        std::vector<std::uint8_t> next(o_->items.begin(), o_->items.begin() + lo);
        next.insert(next.end(), v, v + values.size());
        next.insert(next.end(), o_->items.begin() + hi, o_->items.end());
        o_->items.assign(next.begin(), next.end());
        return true;
    }
    for (std::int64_t k = 0, i = r.start; k < r.count; ++k, i += r.step)
        o_->items[static_cast<std::size_t>(i)] = v[k];
    return true;
}

bool bytearray::erase_stepped(Bound start, Bound stop, Int step) const
{
    const LockedWrite hold(o_);
    const SliceRange r = slice_range(start, stop, step, static_cast<std::int64_t>(o_->items.size()));
    if (r.count == 0)
        return true;
    if (detail::held_fast(o_)) [[unlikely]]
        return false;
    const std::int64_t first = r.step > 0 ? r.start : r.start + r.step * (r.count - 1);
    const std::int64_t by = r.step > 0 ? r.step : -r.step;
    std::int64_t k = 0;
    o_->items.erase_if([&](const std::uint8_t&) {
        const std::int64_t i = k++;
        return i >= first && (i - first) % by == 0 && (i - first) / by < r.count;
    });
    return true;
}

namespace detail {

namespace {
// per thread, as the staged message is (jobs run script code on other threads)
thread_local bool deferred = false;
thread_local FaultKind deferred_kind{};
}  // namespace

// A codec's UnicodeDecodeError or UnicodeEncodeError, staged with its message: the exception's
// own attributes, put into it when the fault makes it (errors.cpp, make_fault_object)
namespace {
struct StagedUnicodeError {
    bool staged = false;
    std::string encoding, object, reason;
    std::size_t start = 0, end = 0;
};
thread_local StagedUnicodeError staged_unicode;
}  // namespace

void stage_unicode_error(const char* encoding, std::string_view object, std::size_t start, std::size_t end,
                                 const char* reason)
{
    staged_unicode.staged = true;
    staged_unicode.encoding = encoding;
    staged_unicode.object.assign(object.data(), object.size());
    staged_unicode.reason = reason;
    staged_unicode.start = start;
    staged_unicode.end = end;
}

void unicode_error_unset()
{
    fault(FaultKind::TypeError, "this UnicodeError has no encoding, object, start, end or reason: it was made without the five arguments (encoding, object, start, end, reason) of CPython's types");
}

void fill_unicode_error(UnicodeError* e)
{
    if (!staged_unicode.staged)
        return;
    staged_unicode.staged = false;
    const bool decode = is_instance(e, &UnicodeDecodeError::descriptor);
    e->encoding_ = stored(e, static_cast<Object*>(str(std::string_view(staged_unicode.encoding)).object()));
    e->object_ = decode ? stored(e, static_cast<Object*>(bytes(std::string_view(staged_unicode.object)).object()))
                        : stored(e, static_cast<Object*>(str(std::string_view(staged_unicode.object)).object()));
    e->reason_ = stored(e, static_cast<Object*>(str(std::string_view(staged_unicode.reason)).object()));
    e->start_ = static_cast<std::int64_t>(staged_unicode.start);
    e->end_ = static_cast<std::int64_t>(staged_unicode.end);
    e->filled_ = true;
}

void defer_fault(FaultKind kind, const char* text, std::size_t size)
{
    fault_stage(text, size);
    deferred = true;
    deferred_kind = kind;
}

bool take_deferred(FaultKind& kind)
{
    if (!deferred)
        return false;
    deferred = false;
    kind = deferred_kind;
    return true;
}

std::int64_t bytes_find(std::string_view s, std::string_view part, Bound start, Bound end)
{
    std::int64_t a, b;
    byte_adjust(start, end, static_cast<std::int64_t>(s.size()), a, b);
    if (b - a < static_cast<std::int64_t>(part.size()))
        return -1;
    const std::size_t at = s.substr(0, static_cast<std::size_t>(b)).find(part, static_cast<std::size_t>(a));
    return at == std::string_view::npos ? -1 : static_cast<std::int64_t>(at);
}

std::int64_t bytes_count(std::string_view s, std::string_view part, Bound start, Bound end)
{
    std::int64_t a, b;
    byte_adjust(start, end, static_cast<std::int64_t>(s.size()), a, b);
    if (b - a < 0)
        return 0;
    if (part.empty())
        return b - a + 1;
    std::int64_t n = 0;
    const std::string_view within = s.substr(static_cast<std::size_t>(a), static_cast<std::size_t>(b - a));
    for (std::size_t at = within.find(part); at != std::string_view::npos; at = within.find(part, at + part.size()))
        ++n;
    return n;
}

// CPython's tailmatch
bool bytes_startswith(std::string_view s, std::string_view part, Bound start, Bound end)
{
    const auto n = static_cast<std::int64_t>(s.size()), m = static_cast<std::int64_t>(part.size());
    std::int64_t a, b;
    byte_adjust(start, end, n, a, b);
    if (a > n - m || b - a < m)
        return false;
    return s.substr(static_cast<std::size_t>(a), part.size()) == part;
}

bool bytes_endswith(std::string_view s, std::string_view part, Bound start, Bound end)
{
    const auto n = static_cast<std::int64_t>(s.size()), m = static_cast<std::int64_t>(part.size());
    std::int64_t a, b;
    byte_adjust(start, end, n, a, b);
    if (b - a < m || a > n)
        return false;
    if (b - m > a)
        a = b - m;
    return s.substr(static_cast<std::size_t>(a), part.size()) == part;
}

std::string bytes_replace(std::string_view s, std::string_view old, std::string_view replacement, std::int64_t count)
{
    std::string out;
    if (count < 0)
        count = INT64_MAX;
    if (old.empty()) {
        // the replacement before each byte and after the last, at most count times
        std::int64_t done = 0;
        for (std::size_t i = 0; i <= s.size(); ++i) {
            if (done < count) {
                out += replacement;
                ++done;
            }
            if (i < s.size())
                out += s[i];
        }
        return out;
    }
    std::size_t from = 0;
    std::int64_t done = 0;
    while (done < count) {
        const std::size_t at = s.find(old, from);
        if (at == std::string_view::npos)
            break;
        out += s.substr(from, at - from);
        out += replacement;
        from = at + old.size();
        ++done;
    }
    out += s.substr(from);
    return out;
}

std::string_view bytes_strip(std::string_view s, bool left, bool right)
{
    std::size_t a = 0, b = s.size();
    if (left)
        while (a < b && byte_is_space(static_cast<unsigned char>(s[a])))
            ++a;
    if (right)
        while (b > a && byte_is_space(static_cast<unsigned char>(s[b - 1])))
            --b;
    return s.substr(a, b - a);
}

std::string_view bytes_strip(std::string_view s, std::string_view chars, bool left, bool right)
{
    std::size_t a = 0, b = s.size();
    if (left)
        while (a < b && chars.find(s[a]) != std::string_view::npos)
            ++a;
    if (right)
        while (b > a && chars.find(s[b - 1]) != std::string_view::npos)
            --b;
    return s.substr(a, b - a);
}

std::string bytes_upper(std::string_view s)
{
    std::string out(s);
    for (char& c : out)
        if (c >= 'a' && c <= 'z')
            c = static_cast<char>(c - 'a' + 'A');
    return out;
}

std::string bytes_lower(std::string_view s)
{
    std::string out(s);
    for (char& c : out)
        if (c >= 'A' && c <= 'Z')
            c = static_cast<char>(c - 'A' + 'a');
    return out;
}

std::string bytes_hex(std::string_view s)
{
    static const char digits[] = "0123456789abcdef";
    std::string out;
    out.reserve(s.size() * 2);
    for (const char c : s) {
        const auto b = static_cast<unsigned char>(c);
        out += digits[b >> 4];
        out += digits[b & 15];
    }
    return out;
}

namespace {
int hex_value(unsigned char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}
void fault_fromhex(std::int64_t position)
{
    if (position < 0) {
        const std::string_view m = "fromhex() arg must contain an even number of hexadecimal digits";
        detail::defer_fault(FaultKind::ValueError, m.data(), m.size());
        return;
    }
    defer_built(FaultKind::ValueError, [&] {
        return "non-hexadecimal number found in fromhex() arg at position " + std::to_string(position);
    });
}
}  // namespace

// CPython's _PyBytes_FromHex: pairs of hex digits, ASCII whitespace between pairs; a position
// in code points (the first non-ASCII character's, where there is one)
std::string bytes_fromhex(std::string_view text)
{
    for (std::size_t i = 0, points = 0; i < text.size(); ++i) {
        const auto c = static_cast<unsigned char>(text[i]);
        if (c >= 0x80) {
            fault_fromhex(static_cast<std::int64_t>(points));
            return std::string();
        }
        if ((c & 0xC0) != 0x80)
            ++points;
    }
    std::string out;
    std::size_t at = 0;
    const std::size_t n = text.size();
    while (at < n) {
        if (byte_is_space(static_cast<unsigned char>(text[at]))) {
            while (at < n && byte_is_space(static_cast<unsigned char>(text[at])))
                ++at;
            if (at >= n)
                break;
        }
        const int top = hex_value(static_cast<unsigned char>(text[at]));
        if (top < 0) {
            fault_fromhex(static_cast<std::int64_t>(at));
            return std::string();
        }
        ++at;
        const int bot = at < n ? hex_value(static_cast<unsigned char>(text[at])) : -1;
        if (bot < 0) {
            fault_fromhex(at >= n ? -1 : static_cast<std::int64_t>(at));
            return std::string();
        }
        ++at;
        out += static_cast<char>((top << 4) | bot);
    }
    return out;
}

std::vector<std::string_view> bytes_split_whitespace(std::string_view s, std::int64_t maxsplit)
{
    std::vector<std::string_view> out;
    std::size_t i = 0;
    const std::size_t n = s.size();
    if (maxsplit < 0)
        maxsplit = INT64_MAX;
    while (true) {
        while (i < n && byte_is_space(static_cast<unsigned char>(s[i])))
            ++i;
        if (i >= n)
            break;
        if (static_cast<std::int64_t>(out.size()) >= maxsplit) {
            out.push_back(s.substr(i));   // the rest: CPython keeps its trailing whitespace
            break;
        }
        std::size_t j = i;
        while (j < n && !byte_is_space(static_cast<unsigned char>(s[j])))
            ++j;
        out.push_back(s.substr(i, j - i));
        i = j;
    }
    return out;
}

std::vector<std::string_view> bytes_split(std::string_view s, std::string_view separator, std::int64_t maxsplit)
{
    std::vector<std::string_view> out;
    if (maxsplit < 0)
        maxsplit = INT64_MAX;
    std::size_t from = 0;
    while (static_cast<std::int64_t>(out.size()) < maxsplit) {
        const std::size_t at = s.find(separator, from);
        if (at == std::string_view::npos)
            break;
        out.push_back(s.substr(from, at - from));
        from = at + separator.size();
    }
    out.push_back(s.substr(from));
    return out;
}

std::string bytes_repr(std::string_view s, bool array)
{
    // single quotes unless the bytes hold one and no double quote, as CPython chooses
    const char quote = s.find('\'') != std::string_view::npos && s.find('"') == std::string_view::npos ? '"' : '\'';
    std::string out = "b";
    out += quote;
    for (const char ch : s) {
        const auto c = static_cast<unsigned char>(ch);
        // (CPython's bytearray escapes a ' between double quotes too)
        if (c == static_cast<unsigned char>(quote) || c == '\\' || (array && c == '\'')) {
            out += '\\';
            out += ch;
        } else if (c == '\t')
            out += "\\t";
        else if (c == '\n')
            out += "\\n";
        else if (c == '\r')
            out += "\\r";
        else if (c < 0x20 || c >= 0x7F) {
            char hex[5];
            std::snprintf(hex, sizeof hex, "\\x%02x", static_cast<unsigned>(c));
            out += hex;
        } else
            out += ch;
    }
    out += quote;
    return out;
}

// The decoding with an error handler: CPython looks the handler up only when the codec
// meets an error, then applies it. "strict" stages the codec's error, an unsupported handler its
// LookupError (both stop, the fault deferred); "ignore" drops the error's bytes, "replace"
// writes U+FFFD once for the error range, "backslashreplace" each of its bytes.
str decode_utf8_with(std::string_view s, Handler handler, std::string_view hname)
{
    const std::size_t n = s.size();
    const auto at = [&](std::size_t i) { return static_cast<unsigned char>(s[i]); };
    const std::size_t ascii = ascii_prefix(s);
    if (ascii == n)
        return str(s);
    std::string out;
    out.reserve(n);
    // (surrogatepass goes on after the three bytes of the surrogate at start: `end` says where)
    const auto failed = [&](std::size_t start, std::size_t& end, const char* why) {
        switch (handler) {
        case Handler::Strict: fault_decode("utf-8", s, start, end, why); return false;
        case Handler::Unknown: fault_handler(hname); return false;
        case Handler::Ignore: break;
        case Handler::Replace: out += "\xEF\xBF\xBD"; break;
        case Handler::BackslashReplace:
            for (std::size_t k = start; k < end; ++k)
                append_byte_escape(out, at(k));
            break;
        case Handler::SurrogateEscape:
            for (std::size_t k = start; k < end; ++k)
                append_utf8(out, 0xDC00u + at(k));
            break;
        case Handler::SurrogatePass:
            if (start + 2 >= n || at(start) != 0xED || (at(start + 1) & 0xE0) != 0xA0 || (at(start + 2) & 0xC0) != 0x80)
                return fault_decode("utf-8", s, start, end, why), false;
            out.append(s.data() + start, 3);
            end = start + 3;
            break;
        }
        return true;
    };
    for (std::size_t i = 0; i < n;) {
        const unsigned char c = at(i);
        if (c < 0x80) {
            const std::size_t end = ascii_prefix(s, i);
            out.append(s.data() + i, end - i);
            i = end;
            continue;
        }
        int need;
        unsigned char lo = 0x80, hi = 0xBF;   // the second byte's range
        if (c >= 0xC2 && c <= 0xDF)
            need = 1;
        else if (c >= 0xE0 && c <= 0xEF) {
            need = 2;
            if (c == 0xE0)
                lo = 0xA0;
            else if (c == 0xED)
                hi = 0x9F;   // no surrogates
        } else if (c >= 0xF0 && c <= 0xF4) {
            need = 3;
            if (c == 0xF0)
                lo = 0x90;
            else if (c == 0xF4)
                hi = 0x8F;
        } else {
            std::size_t end = i + 1;
            if (!failed(i, end, "invalid start byte"))
                return str();
            i = end;
            continue;
        }
        std::size_t end = i;
        const char* why = nullptr;
        for (int k = 1; k <= need; ++k) {
            if (i + k >= n) {
                end = n;
                why = "unexpected end of data";
                break;
            }
            const unsigned char b = at(i + k);
            const bool ok = k == 1 ? (b >= lo && b <= hi) : (b >= 0x80 && b <= 0xBF);
            if (!ok) {
                end = i + k;
                why = "invalid continuation byte";
                break;
            }
        }
        if (why == nullptr) {
            out.append(s.data() + i, static_cast<std::size_t>(need) + 1);
            i += static_cast<std::size_t>(need) + 1;
            continue;
        }
        if (!failed(i, end, why))
            return str();
        i = end;
    }
    return str(out);
}

str decode_ascii_with(std::string_view s, Handler handler, std::string_view hname)
{
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        const auto ch = static_cast<unsigned char>(s[i]);
        if (ch < 0x80) {
            out += static_cast<char>(ch);
            continue;
        }
        switch (handler) {
        case Handler::Strict: fault_decode("ascii", s, i, i + 1, "ordinal not in range(128)"); return str();
        case Handler::Unknown: fault_handler(hname); return str();
        case Handler::Ignore: break;
        case Handler::Replace: out += "\xEF\xBF\xBD"; break;
        case Handler::BackslashReplace: append_byte_escape(out, ch); break;
        case Handler::SurrogateEscape: append_utf8(out, 0xDC00u + ch); break;
        case Handler::SurrogatePass: fault_decode("ascii", s, i, i + 1, "ordinal not in range(128)"); return str();
        }
    }
    return str(out);
}

// CPython's UTF-8 decoder: a sequence it rejects is reported from its first byte: a byte no
// sequence starts with (invalid start byte), a sequence cut short by a byte that cannot follow
// (invalid continuation byte, the bytes before that one), or by the end (unexpected end of data)
str decode_utf8(std::string_view s) { return decode_utf8_with(s, Handler::Strict, "strict"); }

str decode_ascii(std::string_view s) { return decode_ascii_with(s, Handler::Strict, "strict"); }

str decode_latin1(std::string_view s)
{
    std::string out;
    out.reserve(s.size());
    for (const char ch : s) {
        const auto c = static_cast<unsigned char>(ch);
        if (c < 0x80)
            out += ch;
        else {
            out += static_cast<char>(0xC0 | (c >> 6));
            out += static_cast<char>(0x80 | (c & 0x3F));
        }
    }
    return str(out);
}

std::int64_t compare_bytes(std::string_view a, std::string_view b)
{
    const int c = a.compare(b);   // std::char_traits<char>::compare is memcmp: unsigned bytes
    return c < 0 ? -1 : (c > 0 ? 1 : 0);
}

std::string repeat_bytes(std::string_view s, Int times, bool of_bytes)
{
    if (times.repeat_count() <= 0 || s.empty())
        return std::string();
    // CPython: a bytes past 2**63 - 1 is an OverflowError, a bytearray's a MemoryError
    const std::uint64_t count = request_bytes(s.size(), static_cast<std::uint64_t>(times.repeat_count()));
    if (!bytes_fit(count, of_bytes ? std::uint64_t{INT64_MAX} : UINT64_MAX, "repeated bytes are too long")) [[unlikely]]
        return std::string();
    std::string out;
    out.reserve(s.size() * static_cast<std::size_t>(times.repeat_count()));
    for (std::int64_t k = 0; k < times.repeat_count(); ++k)
        out += s;
    return out;
}

bytes encode_utf8_with(const str& s, Handler handler, std::string_view hname)
{
    const std::string_view t = s.view();
    // a lone surrogate (chr(0xD800)) is the three-byte form ED A0..BF xx
    bool surrogate = false;
    for (std::size_t i = t.find('\xED'); i + 1 < t.size() && i != std::string_view::npos && !surrogate; i = t.find('\xED', i + 1))
        surrogate = static_cast<unsigned char>(t[i + 1]) >= 0xA0;
    if (!surrogate || handler == Handler::SurrogatePass)
        return bytes(t);
    const std::vector<char32_t> points = points_of(t);
    std::string out;
    out.reserve(t.size());
    for (std::size_t i = 0; i < points.size();) {
        if (!is_surrogate(points[i])) {
            append_utf8(out, points[i]);
            ++i;
            continue;
        }
        std::size_t end = i + 1;
        while (end < points.size() && is_surrogate(points[end]))
            ++end;
        switch (handler) {
        case Handler::Strict: fault_encode("utf-8", t, points, i, end, "surrogates not allowed"); return bytes();
        case Handler::Unknown: fault_handler(hname); return bytes();
        case Handler::Ignore: break;
        case Handler::Replace: out.append(end - i, '?'); break;
        case Handler::BackslashReplace:
            for (std::size_t k = i; k < end; ++k)
                append_escape(out, points[k]);
            break;
        case Handler::SurrogatePass: break;   // (returned above)
        case Handler::SurrogateEscape:
            i = append_escaped_bytes(out, points, i, end);
            if (i < end)
                return fault_encode("utf-8", t, points, i, end, "surrogates not allowed"), bytes();
            break;
        }
        i = end;
    }
    return bytes(out);
}

bytes encode_utf8(const str& s) { return encode_utf8_with(s, Handler::Strict, "strict"); }

bytes encode_ascii(const str& s)
{
    return encode_narrow_with(s, 0x80, "ascii", "ordinal not in range(128)", Handler::Strict, "strict");
}

bytes encode_latin1(const str& s)
{
    return encode_narrow_with(s, 0x100, "latin-1", "ordinal not in range(256)", Handler::Strict, "strict");
}

// -- codecs named when the program runs ----------------------------------------------

namespace {

enum class Codec : std::uint8_t { Utf8, Ascii, Latin1, Unknown };

// A codec's name as CPython's registry finds it: lower case, then encodings.normalize_encoding
// (each run of characters other than letters, digits and '.' one '_', none at the start; a
// non-ASCII character counts as a letter, which CPython drops: Snakehead takes every one so),
// then encodings.aliases (the name, then with each '.' a '_'), then the codecs' own module names
// (utf_8, ascii, latin_1; a name with a '.' is no module). The compiler's Bytes_check.codec_of_name
// is the same, for a literal name.
Codec codec_named(std::string_view name)
{
    std::string n;
    n.reserve(name.size());
    bool gap = false;
    for (const char ch : name) {
        auto c = static_cast<unsigned char>(ch);
        if (c >= 0x80 && c < 0xC0)
            continue;   // a continuation byte: the character was taken at its first byte
        if (c >= 'A' && c <= 'Z')
            c = static_cast<unsigned char>(c - 'A' + 'a');
        const bool kept = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.';
        if (kept || c >= 0xC0) {
            if (gap && !n.empty())
                n += '_';
            gap = false;
            if (kept)
                n += static_cast<char>(c);
        } else
            gap = true;
    }
    static constexpr std::string_view utf8[] = {"utf8", "u8", "utf", "utf8_ucs2", "utf8_ucs4", "cp65001"};
    static constexpr std::string_view ascii[] = {"646", "ansi_x3.4_1968", "ansi_x3_4_1968", "ansi_x3.4_1986", "cp367", "csascii",
                                                 "ibm367", "iso646_us", "iso_646.irv_1991", "iso_ir_6", "us", "us_ascii"};
    static constexpr std::string_view latin1[] = {"8859", "cp819", "csisolatin1", "ibm819", "iso8859", "iso8859_1",
                                                  "iso_8859_1", "iso_8859_1_1987", "iso_ir_100", "l1", "latin", "latin1"};
    const auto alias = [&](std::string_view k) {
        for (const std::string_view a : utf8)
            if (a == k)
                return Codec::Utf8;
        for (const std::string_view a : ascii)
            if (a == k)
                return Codec::Ascii;
        for (const std::string_view a : latin1)
            if (a == k)
                return Codec::Latin1;
        return Codec::Unknown;
    };
    Codec c = alias(n);
    if (c != Codec::Unknown)
        return c;
    std::string under = n;
    for (char& ch : under)
        if (ch == '.')
            ch = '_';
    c = alias(under);
    if (c != Codec::Unknown || n.find('.') != std::string::npos)
        return c;
    if (n == "utf_8")
        return Codec::Utf8;
    if (n == "ascii")
        return Codec::Ascii;
    if (n == "latin_1")
        return Codec::Latin1;
    return Codec::Unknown;
}

// The arguments, as CPython takes them: neither holds a NUL (ValueError), then the codec is
// looked up (LookupError: unknown encoding). Codec::Unknown with the fault deferred.
Codec named_codec(const str& encoding, const str& errors)
{
    const std::string_view e = encoding.view();
    if (e.find('\0') != std::string_view::npos || errors.view().find('\0') != std::string_view::npos) {
        defer_fault(FaultKind::ValueError, "embedded null character", 23);
        return Codec::Unknown;
    }
    const Codec c = codec_named(e);
    if (c == Codec::Unknown)
        defer_built(FaultKind::LookupError, [&] { return "unknown encoding: " + std::string(e); });
    return c;
}

}  // namespace

bytes encode_named(const str& s, const str& encoding, const str& errors)
{
    const Codec c = named_codec(encoding, errors);
    if (c == Codec::Unknown)
        return bytes();
    const Handler h = handler_named(errors.view());
    switch (c) {
    case Codec::Utf8: return encode_utf8_with(s, h, errors.view());
    case Codec::Ascii:
        return encode_narrow_with(s, 0x80, "ascii", "ordinal not in range(128)", h, errors.view());
    case Codec::Latin1:
        return encode_narrow_with(s, 0x100, "latin-1", "ordinal not in range(256)", h, errors.view());
    case Codec::Unknown: break;
    }
    return bytes();
}

str decode_named(std::string_view s, const str& encoding, const str& errors)
{
    const Codec c = named_codec(encoding, errors);
    if (c == Codec::Unknown)
        return str();
    const Handler h = handler_named(errors.view());
    switch (c) {
    case Codec::Utf8: return decode_utf8_with(s, h, errors.view());
    case Codec::Ascii: return decode_ascii_with(s, h, errors.view());
    case Codec::Latin1: return decode_latin1(s);   // never meets an error: the handler is not looked up
    case Codec::Unknown: break;
    }
    return str();
}

}  // namespace detail

str repr(const bytes& b) { return str(detail::bytes_repr(b.view())); }

str repr(const bytearray& b) { return str(to_text(b)); }

std::string to_text(const bytes& b) { return detail::bytes_repr(b.view()); }

std::string to_text(const bytearray& b) { return "bytearray(" + detail::bytes_repr(b.view(), true) + ")"; }

std::int64_t detail::hash_binary(const bytes& b)
{
    const std::string_view v = b.view();
    return detail::hash_byte_string(reinterpret_cast<const unsigned char*>(v.data()), v.size());
}

Int hash_bytes(const bytes& b) { return detail::hash_binary(b); }

std::uint64_t hash_key(const bytes& b) { return static_cast<std::uint64_t>(detail::hash_binary(b)); }

bytes int_to_bytes(Int n, Int length, const str& byteorder, bool is_signed)
{
    if (length > Int(INT64_MAX) || length < Int(INT64_MIN))
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C ssize_t"), bytes();
    const bool little = byteorder == "little";
    if (!little && byteorder != "big")
        return raise_kind(FaultKind::ValueError, "byteorder must be either 'little' or 'big'"), bytes();
    if (length < Int(0))
        return raise_kind(FaultKind::ValueError, "length argument must be non-negative"), bytes();
    const bool negative = n < Int(0);
    if (negative && !is_signed)
        return raise_kind(FaultKind::OverflowError, "can't convert negative int to unsigned"), bytes();
    // the bits of the value itself, and a signed one's sign (0 and b'' go together)
    const std::int64_t bits = int_bit_length(negative ? n + Int(1) : n).value();
    const std::int64_t needed = bits + (is_signed && n != Int(0) ? 1 : 0);
    if (length < Int((needed + 7) / 8))
        return raise_kind(FaultKind::OverflowError, "int too big to convert"), bytes();
    if (request_bytes(1, static_cast<std::uint64_t>(length.value())) > detail::max_own_bytes)
        return raise_kind(FaultKind::MemoryError, ""), bytes();
    // little-endian, 7 bytes at a time (a part fits 64 bits), then the sign's
    std::string out(static_cast<std::size_t>(length.value()), negative ? '\xff' : '\0');
    const auto size = static_cast<std::int64_t>(out.size());
    for (std::int64_t at = 0; at * 8 < needed; at += 7) {
        std::int64_t part = (rshift(n, Int(at * 8)) & Int((std::int64_t{1} << 56) - 1)).value();
        for (std::int64_t k = at; k < size && k < at + 7; ++k, part >>= 8)
            out[static_cast<std::size_t>(k)] = static_cast<char>(part & 0xff);
    }
    if (!little)
        std::reverse(out.begin(), out.end());
    return bytes(std::string_view(out));
}

// -- the standard output's bytes ---------------------------------------------------------

Int write_output(Int which, const bytes& data)
{
    const shadow::Kept<bytes> kept(data);
    const threading::Blocked waiting;   // (a pipe's reader may be slow: threads.hpp)
    write_raw(which.value() == 2 ? stderr : stdout, data.view());
    return -detail::take_output_error(static_cast<int>(which.value()));
}
Int flush_output(Int which)
{
    const threading::Blocked waiting;
    flush_stream(which.value() == 2 ? stderr : stdout);
    return -detail::take_output_error(static_cast<int>(which.value()));
}

}  // namespace snakehead
