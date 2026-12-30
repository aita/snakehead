// SPDX-License-Identifier: MIT
// Snakehead runtime, bytes and bytearray: construction, the methods' work over the bytes,
// the codecs (UTF-8, ASCII, Latin-1) with CPython's errors, repr() and hash().
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/builtins.hpp"
#include "snakehead/bytes.hpp"
#include "snakehead/bigint.hpp"
#include "snakehead/threads.hpp"
#include "snakehead/os.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/text.hpp"
#endif
#include "bounds.hpp"
#include "message.hpp"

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
snakehead::os::mutex lent_lock;
std::unordered_map<const void*, int> lent_count;
}  // namespace

void count_lent(const Object* o, int change)
{
    std::lock_guard<snakehead::os::mutex> hold(lent_lock);
    if ((lent_count[o] += change) <= 0)
        lent_count.erase(o);
}

bool still_lent(const Object* o)
{
    std::lock_guard<snakehead::os::mutex> hold(lent_lock);
    return lent_count.count(o) != 0;
}

void raise_lent() { raise_kind(FaultKind::BufferError, "Existing exports of data: object cannot be re-sized"); }
}  // namespace detail

namespace {

// A new bytes object of n zeros: one allocation, the bytes and a NUL after the header.
BytesObject* bytes_in(void* p, std::size_t n)
{
    Object* typed = detail::typed_cell<BytesObject>(p);   // the cell is zeroed: the NUL is there
    detail::adopt(p, typed);
    auto* o = detail::construct_typed<BytesObject>(p);
    o->size = n;
    return o;
}
BytesObject* new_zero_bytes(std::size_t n) { return bytes_in(allocate(sizeof(BytesObject) + n + 1), n); }
// ... whose bytes the caller writes at once, all of them
BytesObject* new_unset_bytes(std::size_t n) { return bytes_in(allocate_text(sizeof(BytesObject) + n + 1, sizeof(BytesObject), n), n); }

// The two hexadecimal digits of each byte of s into `o`: eight at a time, each in a byte of a word, by sums that carry
// into no other byte
void hex_digits(unsigned char* o, std::string_view s)
{
    constexpr std::uint64_t ones = 0x0101010101010101u;
    std::size_t i = 0;
    if constexpr (std::endian::native == std::endian::little)
        for (; s.size() - i >= 4; i += 4, o += 8) {
            std::uint32_t four;
            std::memcpy(&four, s.data() + i, 4);
            std::uint64_t x = four;
            x = (x | x << 16) & 0x0000FFFF0000FFFFu;
            x = (x | x << 8) & 0x00FF00FF00FF00FFu;
            x = (x >> 4 | x << 8) & (ones * 15);
            x += ones * '0' + ((x + ones * 6) >> 4 & ones) * ('a' - '0' - 10);
            std::memcpy(o, &x, 8);
        }
    for (; i < s.size(); ++i) {
        const auto b = static_cast<std::uint8_t>(s[i]);
        *o++ = static_cast<unsigned char>("0123456789abcdef"[b >> 4]);
        *o++ = static_cast<unsigned char>("0123456789abcdef"[b & 15]);
    }
}
constexpr int digit_value(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
// The bytes that the pairs of digits in s say, up to a pair that is none: how many
std::size_t from_hex_digits(unsigned char* out, std::string_view s)
{
    constexpr std::uint64_t ones = 0x0101010101010101u;
    const std::size_t size = s.size() / 2;
    std::size_t n = 0;
    if constexpr (std::endian::native == std::endian::little)
        for (; size - n >= 4; n += 4) {
            std::uint64_t x;
            std::memcpy(&x, s.data() + 2 * n, 8);
            if ((x & ones * 0x80) != 0)
                break;
            const std::uint64_t lower = x | ones * 32;
            const std::uint64_t digit = (x + ones * (0x80 - '0')) & ~(x + ones * (0x80 - '9' - 1));   // (in the top bit of each)
            const std::uint64_t letter = (lower + ones * (0x80 - 'a')) & ~(lower + ones * (0x80 - 'f' - 1));
            if (((digit | letter) & ones * 0x80) != ones * 0x80)
                break;
            x = (x & ones * 15) + (letter >> 7 & ones) * 9;
            x = (x << 4 | x >> 8) & 0x00FF00FF00FF00FFu;
            x = (x | x >> 8) & 0x0000FFFF0000FFFFu;
            const auto four = static_cast<std::uint32_t>(x | x >> 16);
            std::memcpy(out + n, &four, 4);
        }
    for (; n < size; ++n) {
        const int high = digit_value(s[2 * n]), low = digit_value(s[2 * n + 1]);
        if (high < 0 || low < 0)
            break;
        out[n] = static_cast<unsigned char>(high << 4 | low);
    }
    return n;
}

// The bytes objects of one byte, outside every heap as a literal's: one of each, as CPython has (and
// not const, as there: C code may be given one's bytes and write to them).
using OneByte = detail::BytesConstant<2>;
template <std::size_t... I>
constexpr std::array<OneByte, 256> one_byte_objects(std::index_sequence<I...>)
{
    return {{OneByte{{&BytesObject::gc_type, 1}, detail::ByteText<2>(static_cast<char>(I))}...}};
}
constinit std::array<OneByte, 256> one_bytes = one_byte_objects(std::make_index_sequence<256>());

BytesObject* new_bytes_object(std::string_view raw)
{
    if (raw.size() == 1)
        return &one_bytes[static_cast<unsigned char>(raw[0])].o;
    BytesObject* o = new_unset_bytes(raw.size());
    if (!raw.empty())
        std::memcpy(o->data(), raw.data(), raw.size());
    return o;
}

// The most bytes(n) gives: CPython's _PyBytes_FromSize refuses n past PY_SSIZE_T_MAX less its
// header (PyBytesObject_SIZE, 33 bytes on a 64-bit platform) with an OverflowError.
constexpr std::uint64_t max_bytes_object = std::uint64_t{INT64_MAX} - 33;

// SPEC.md 4.3's memory rule (check_request, core.hpp) for `count` bytes made at once, the error
// pending (false): past `limit` CPython's own size check, the OverflowError `overflow` (none:
// no such check); above 2**60 bytes a MemoryError; beyond what the heap can ever hold the fatal
// error.
bool bytes_fit(std::uint64_t count, std::uint64_t limit, const char* overflow)
{
    if (overflow != nullptr && count > limit) [[unlikely]] {
        raise_kind(FaultKind::OverflowError, overflow);
        return false;
    }
    return check_request(count, count);
}

// The core's operations (snakehead/core/bytes.hpp, text.hpp) over views
std::size_t byte_find_in(std::string_view s, std::string_view part, std::size_t from)
{
    return snk_bytes_find(s.data(), s.size(), part.data(), part.size(), from);
}

std::string decode_error(const char* codec, std::string_view s, std::size_t start, std::size_t end, const char* why)
{
    char text[200];
    if (end - start == 1)
        detail::message(text, "'", codec, "' codec can't decode byte 0x", detail::Hex{static_cast<unsigned char>(s[start]), 2}, " in position ", start, ": ", why);
    else
        detail::message(text, "'", codec, "' codec can't decode bytes in position ", start, "-", end - 1, ": ", why);
    return text;
}

void raise_decode(const char* codec, std::string_view s, std::size_t start, std::size_t end, const char* why)
{
    detail::stage_unicode_error(codec, s, start, end, why);
    raise_built(FaultKind::UnicodeDecodeError, [&] { return decode_error(codec, s, start, end, why); });
}

// The code points of a str (UTF-8 here; a lone surrogate from chr() in the three-byte form)
std::vector<char32_t> points_of(std::string_view t)
{
    std::vector<char32_t> out;
    out.reserve(t.size());
    for (std::size_t at = 0; at < t.size();) {
        const snk_utf8_point p = snk_utf8_decode(t.data(), t.size(), at);
        out.push_back(p.code);
        at = p.next;
    }
    return out;
}

bool is_surrogate(char32_t c) { return c >= 0xD800 && c <= 0xDFFF; }

// CPython's UnicodeEncodeError: the characters from start to end (in code points) that the
// codec cannot take, a run of them together.
void raise_encode(const char* codec, std::string_view text, const std::vector<char32_t>& points, std::size_t start,
                  std::size_t end, const char* why)
{
    detail::stage_unicode_error(codec, text, start, end, why);
    raise_built(FaultKind::UnicodeEncodeError, [&] {
        char text[200];
        if (end - start == 1) {
            const char32_t c = points[start];
            char shown[snk_escape_max];
            const std::string_view escape(shown, snk_escape_hex(shown, c));
            detail::message(text, "'", codec, "' codec can't encode character '", escape, "' in position ", start, ": ", why);
        } else
            detail::message(text, "'", codec, "' codec can't encode characters in position ", start, "-", end - 1, ": ", why);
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

// CPython's LookupError for a handler it does not know; the codec stops
void raise_handler(std::string_view h)
{
    raise_built(FaultKind::LookupError, [&] { return "unknown error handler name '" + std::string(h) + "'"; });
}

// backslashreplace's escape of a code point an encoder could not take: \xNN, \uNNNN or \UNNNNNNNN
void append_escape(std::string& out, char32_t c)
{
    char hex[snk_escape_max];
    out.append(hex, snk_escape_hex(hex, c));
}

// backslashreplace's escape of a byte a decoder could not take: \xNN
void append_byte_escape(std::string& out, unsigned char b)
{
    append_escape(out, b);
}

// The UTF-8 form of a code point (a str's bytes are these already, but a handler keeps the
// points that the codec can take)
void append_utf8(std::string& out, char32_t c)
{
    char encoded[snk_utf8_max];
    const std::size_t n = snk_utf8_encode(c, encoded, 0);
    if (n == 1)
        out += encoded[0];
    else
        out.append(encoded, n);
}

// surrogateescape on the run points[i, end) an encoder could not take: the bytes of those at its
// start that stand for one; gives where the first that does not is (end: none)
std::size_t append_escaped_bytes(std::string& out, const std::vector<char32_t>& points, std::size_t i, std::size_t end)
{
    for (; i < end && points[i] >= 0xDC80 && points[i] <= 0xDCFF; ++i)
        out += static_cast<char>(points[i] - 0xDC00);
    return i;
}

// One byte or a narrow code point: ASCII (limit 128) or Latin-1 (256), with an error handler:
// a run of code points the codec cannot take is the error range (as in CPython's message), and
// "replace" writes one '?' per code point of it, "backslashreplace" its escapes
bytes encode_narrow_with(const str& s, char32_t limit, const char* codec, const char* why, Handler handler,
                         std::string_view hname)
{
    const std::string_view t = s.view();
    if (snk_bytes_is_ascii(t.data(), t.size()))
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
        case Handler::Strict: raise_encode(codec, t, points, i, end, why); return bytes();
        case Handler::Unknown: raise_handler(hname); return bytes();
        case Handler::Ignore: break;
        case Handler::Replace: out.append(end - i, '?'); break;
        case Handler::BackslashReplace:
            for (std::size_t k = i; k < end; ++k)
                append_escape(out, points[k]);
            break;
        case Handler::SurrogateEscape: i = append_escaped_bytes(out, points, i, end); [[fallthrough]];
        case Handler::SurrogatePass:
            if (i < end)
                return raise_encode(codec, t, points, i, end, why), bytes();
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
    std::int64_t count;
    if (!detail::count_fits(n, count)) [[unlikely]]
        return bytes();
    if (count < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative count"), bytes();
    if (!bytes_fit(static_cast<std::uint64_t>(count), max_bytes_object, "byte string is too large")) [[unlikely]]
        return bytes();
    return count == 0 ? bytes() : bytes::of_object(new_zero_bytes(static_cast<std::size_t>(count)));
}

bytes bytes::mapped(std::string_view raw, const char* table)
{
    if (raw.size() <= 1) {
        const char one = raw.empty() ? '\0' : table[static_cast<unsigned char>(raw[0])];
        return bytes(std::string_view(&one, raw.size()));
    }
    BytesObject* const o = new_zero_bytes(raw.size());
    unsigned char* const to = o->data();
    for (std::size_t i = 0; i < raw.size(); i++)
        to[i] = static_cast<unsigned char>(table[static_cast<unsigned char>(raw[i])]);
    return bytes::of_object(o);
}

bytes bytes::make_ints(const list<Int>& given)
{
    const list<Int> xs = given.stable();   // (at one moment, T7)
    std::string out;
    out.reserve(static_cast<std::size_t>(xs.size().value()));
    for (const Int& x : xs) {
        if (!detail::is_byte(x)) [[unlikely]] {
            raise_kind(FaultKind::ValueError, "bytes must be in range(0, 256)");
            return bytes();
        }
        out += static_cast<char>(x.value());
    }
    return bytes(out);
}

bytearray bytearray::make_count(Int n)
{
    bytearray out;
    std::int64_t count;
    if (!detail::count_fits(n, count)) [[unlikely]]
        return out;
    if (count < 0) [[unlikely]]
        return raise_kind(FaultKind::ValueError, "negative count"), out;
    if (!bytes_fit(static_cast<std::uint64_t>(count), UINT64_MAX, nullptr)) [[unlikely]]
        return out;
    out.o_->items.assign(static_cast<std::size_t>(count), 0);
    return out;
}

bytearray bytearray::make_ints(const list<Int>& given)
{
    const list<Int> xs = given.stable();
    bytearray out;
    out.o_->items.reserve(static_cast<std::size_t>(xs.size().value()));
    for (const Int& x : xs) {
        if (!detail::is_byte(x)) [[unlikely]] {
            raise_kind(FaultKind::ValueError, "byte must be in range(0, 256)");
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
    for (std::int64_t k = 0; k < r.count; ++k)
        o_->items[static_cast<std::size_t>(r.start + k * r.step)] = v[k];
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
}  // namespace

// A codec's UnicodeDecodeError or UnicodeEncodeError, staged with its message: the exception's
// own attributes, put into it when it is made (errors.cpp, raise_kind)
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
    raise_kind(FaultKind::TypeError, "this UnicodeError has no encoding, object, start, end or reason: it was made without the five arguments (encoding, object, start, end, reason) of CPython's types");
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

std::int64_t bytes_find(std::string_view s, std::string_view part, Bound start, Bound end)
{
    std::int64_t a, b;
    detail::adjust(start, end, static_cast<std::int64_t>(s.size()), a, b);
    if (b - a < static_cast<std::int64_t>(part.size()))
        return -1;
    const std::size_t at = byte_find_in(s.substr(0, static_cast<std::size_t>(b)), part, static_cast<std::size_t>(a));
    return at == std::string_view::npos ? -1 : static_cast<std::int64_t>(at);
}

std::int64_t bytes_count(std::string_view s, std::string_view part, Bound start, Bound end)
{
    std::int64_t a, b;
    detail::adjust(start, end, static_cast<std::int64_t>(s.size()), a, b);
    if (b - a < 0)
        return 0;
    if (part.empty())
        return b - a + 1;
    return snk_bytes_count(s.data() + a, static_cast<std::size_t>(b - a), part.data(), part.size());
}

// CPython's tailmatch
bool bytes_startswith(std::string_view s, std::string_view part, Bound start, Bound end)
{
    const auto n = static_cast<std::int64_t>(s.size()), m = static_cast<std::int64_t>(part.size());
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
    if (a > n - m || b - a < m)
        return false;
    return s.substr(static_cast<std::size_t>(a), part.size()) == part;
}

bool bytes_endswith(std::string_view s, std::string_view part, Bound start, Bound end)
{
    const auto n = static_cast<std::int64_t>(s.size()), m = static_cast<std::int64_t>(part.size());
    std::int64_t a, b;
    detail::adjust(start, end, n, a, b);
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
    out.reserve(s.size() + s.size() / 8);
    while (done < count) {
        const std::size_t at = byte_find_in(s, old, from);
        if (at == std::string_view::npos)
            break;
        out.append(s, from, at - from);
        out += replacement;
        from = at + old.size();
        ++done;
    }
    out += s.substr(from);
    return out;
}

std::string_view bytes_strip(std::string_view s, bool left, bool right)
{
    const snk_range r = snk_bytes_strip(s.data(), s.size(), left, right);
    return s.substr(r.begin, r.end - r.begin);
}

std::string_view bytes_strip(std::string_view s, std::string_view chars, bool left, bool right)
{
    const snk_range r = snk_bytes_strip_set(s.data(), s.size(), chars.data(), chars.size(), left, right);
    return s.substr(r.begin, r.end - r.begin);
}

std::string bytes_upper(std::string_view s)
{
    std::string out(s);
    snk_bytes_upper(out.data(), out.data(), out.size());
    return out;
}

std::string bytes_lower(std::string_view s)
{
    std::string out(s);
    snk_bytes_lower(out.data(), out.data(), out.size());
    return out;
}

std::string bytes_hex(std::string_view s)
{
    std::string out(s.size() * 2, '\0');
    hex_digits(reinterpret_cast<unsigned char*>(out.data()), s);
    return out;
}

std::string bytes_translate(std::string_view s, const char* table, std::string_view deleted)
{
    bool drop[256] = {};
    for (const char c : deleted)
        drop[static_cast<unsigned char>(c)] = true;
    std::string out;
    out.reserve(s.size());
    for (const char c : s) {
        const auto b = static_cast<unsigned char>(c);
        if (!drop[b])
            out += table != nullptr ? table[b] : c;
    }
    return out;
}

// CPython's _PyBytes_FromHex, a position in code points
std::string bytes_fromhex(std::string_view text)
{
    std::string out(text.size() / 2, '\0');
    if (text.size() % 2 == 0 && from_hex_digits(reinterpret_cast<unsigned char*>(out.data()), text) == out.size())   // (no spaces)
        return out;
    const snk_unhexed r = snk_bytes_from_hex(out.data(), text.data(), text.size());
    switch (r.status) {
    case SNK_OK: out.resize(r.size); return out;
    case SNK_ERR_ODD_LENGTH: {
        const std::string_view m = "fromhex() arg must contain an even number of hexadecimal digits";
        raise_kind(FaultKind::ValueError, m.data(), m.size());
        break;
    }
    default:
        raise_built(FaultKind::ValueError, [&] {
            return "non-hexadecimal number found in fromhex() arg at position " + std::to_string(r.size);
        });
    }
    return std::string();
}

std::vector<std::string_view> bytes_split_whitespace(std::string_view s, std::int64_t maxsplit)
{
    std::vector<std::string_view> out;
    std::size_t i = 0;
    const std::size_t n = s.size();
    if (maxsplit < 0)
        maxsplit = INT64_MAX;
    while (true) {
        while (i < n && snk_ascii_is_space(s[i]))
            ++i;
        if (i >= n)
            break;
        if (static_cast<std::int64_t>(out.size()) >= maxsplit) {
            out.push_back(s.substr(i));   // the rest: CPython keeps its trailing whitespace
            break;
        }
        std::size_t j = i;
        while (j < n && !snk_ascii_is_space(s[j]))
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
        const std::size_t at = byte_find_in(s, separator, from);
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
    char piece[256];
    for (std::size_t at = 0; at < s.size();) {
        const snk_piece p = snk_bytes_repr(piece, sizeof piece, s.data(), s.size(), quote, array, at);
        out.append(piece, p.size);
        at = p.at;
    }
    out += quote;
    return out;
}

// The decoding with an error handler: CPython looks the handler up only when the codec
// meets an error, then applies it. "strict" stages the codec's error, an unsupported handler its
// LookupError (both stop, the error pending); "ignore" drops the error's bytes, "replace"
// writes U+FFFD once for the error range, "backslashreplace" each of its bytes.
str decode_utf8_with(std::string_view s, Handler handler, std::string_view hname)
{
    if (snk_bytes_is_ascii(s.data(), s.size()))
        return str::of_counted(s, static_cast<std::int64_t>(s.size()));
    std::string out;
    std::size_t from = 0;   // what is decoded already
    for (;;) {
        const auto [start, end, count, fault] = snk_utf8_scan(s.data(), s.size(), from);
        if (fault == SNK_UTF8_OK) {
            if (from == 0)   // (a fault that starts at 0 ends past it)
                return str::of_counted(s, count);
            break;
        }
        if (from == 0)
            out.reserve(s.size());
        out += s.substr(from, start - from);
        if (handler == Handler::SurrogatePass && s.size() - start >= 3 && s[start] == '\xED'
            && static_cast<unsigned char>(s[start + 1]) >= 0xA0 && static_cast<unsigned char>(s[start + 1]) <= 0xBF
            && snk_utf8_is_continuation(s[start + 2])) {
            out += s.substr(start, 3);
            from = start + 3;
            continue;
        }
        switch (handler) {
        case Handler::SurrogatePass:
        case Handler::Strict:
            raise_decode("utf-8", s, start, end,
                         fault == SNK_UTF8_INVALID_START ? "invalid start byte"
                         : fault == SNK_UTF8_INVALID_CONTINUATION ? "invalid continuation byte" : "unexpected end of data");
            return str();
        case Handler::Unknown: raise_handler(hname); return str();
        case Handler::Ignore: break;
        case Handler::Replace: out += "\xEF\xBF\xBD"; break;
        case Handler::BackslashReplace:
            for (std::size_t k = start; k < end; ++k)
                append_byte_escape(out, static_cast<unsigned char>(s[k]));
            break;
        case Handler::SurrogateEscape:
            for (std::size_t k = start; k < end; ++k)
                append_utf8(out, 0xDC00u + static_cast<unsigned char>(s[k]));
            break;
        }
        from = end;
    }
    out += s.substr(from);
    return str(out);
}

str decode_ascii_with(std::string_view s, Handler handler, std::string_view hname)
{
    if (snk_bytes_is_ascii(s.data(), s.size()))
        return str::of_counted(s, static_cast<std::int64_t>(s.size()));
    std::string out;
    out.reserve(s.size());
    for (std::size_t i = 0; i < s.size(); ++i) {
        const auto ch = static_cast<unsigned char>(s[i]);
        if (ch < 0x80) {
            out += static_cast<char>(ch);
            continue;
        }
        switch (handler) {
        case Handler::Strict: raise_decode("ascii", s, i, i + 1, "ordinal not in range(128)"); return str();
        case Handler::Unknown: raise_handler(hname); return str();
        case Handler::Ignore: break;
        case Handler::Replace: out += "\xEF\xBF\xBD"; break;
        case Handler::BackslashReplace: append_byte_escape(out, ch); break;
        case Handler::SurrogateEscape: append_utf8(out, 0xDC00u + ch); break;
        case Handler::SurrogatePass: raise_decode("ascii", s, i, i + 1, "ordinal not in range(128)"); return str();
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
    if (snk_bytes_is_ascii(s.data(), s.size()))
        return str(s);
    std::string out(s.size() * 2, '\0');
    out.resize(snk_utf8_from_latin1(out.data(), s.data(), s.size()));
    return str(out);
}

std::int64_t compare_bytes(std::string_view a, std::string_view b)
{
    const int c = a.compare(b);   // std::char_traits<char>::compare is memcmp: unsigned bytes
    return c < 0 ? -1 : (c > 0 ? 1 : 0);
}

// a + b of two bytes: one object of the result's size, their bytes copied into it, as str's is. (The
// mini collector may collect and compact inside the allocation: a and b are pointers into their cells,
// which its conservative scan of the stack and registers keeps in place.)
bytes concat_bytes(std::string_view a, std::string_view b)
{
    if (a.empty() && b.empty())
        return bytes();
    BytesObject* o = new_unset_bytes(a.size() + b.size());
    if (!a.empty())
        std::memcpy(o->data(), a.data(), a.size());
    if (!b.empty())
        std::memcpy(o->data() + a.size(), b.data(), b.size());
    return bytes::of_object(o);
}

std::string repeat_bytes(std::string_view s, Int times, bool of_bytes)
{
    std::int64_t n;
    if (!detail::count_fits(times, n) || n <= 0 || s.empty())
        return std::string();
    // CPython: a bytes past 2**63 - 1 is an OverflowError, a bytearray's a MemoryError
    const std::uint64_t count = request_bytes(s.size(), static_cast<std::uint64_t>(n));
    if (!bytes_fit(count, of_bytes ? std::uint64_t{INT64_MAX} : UINT64_MAX, "repeated bytes are too long")) [[unlikely]]
        return std::string();
    std::string out;
    out.reserve(s.size() * static_cast<std::size_t>(n));
    for (std::int64_t k = 0; k < n; ++k)
        out += s;
    return out;
}

bytes encode_utf8_with(const str& s, Handler handler, std::string_view hname)
{
    const std::string_view t = s.view();
    if (s.size() == Int(static_cast<std::int64_t>(t.size())) || handler == Handler::SurrogatePass || !snk_utf8_has_surrogate(t.data(), t.size()))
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
        case Handler::Strict: raise_encode("utf-8", t, points, i, end, "surrogates not allowed"); return bytes();
        case Handler::Unknown: raise_handler(hname); return bytes();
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
                return raise_encode("utf-8", t, points, i, end, "surrogates not allowed"), bytes();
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
    if (name == "utf-8")
        return Codec::Utf8;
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

// The arguments, as CPython takes them: neither holds a surrogate (UnicodeEncodeError) or a NUL (ValueError), then the codec is
// looked up (LookupError: unknown encoding). Codec::Unknown with the error pending.
Codec named_codec(const str& encoding, const str& errors)
{
    const std::string_view e = encoding.view();
    for (const str* const name : {&encoding, &errors}) {
        if (name->size().value() != static_cast<std::int64_t>(name->view().size())) {
            (void)encode_utf8_with(*name, Handler::Strict, "strict");   // (as a C string: UnicodeEncodeError for a surrogate)
            if (raised())
                return Codec::Unknown;
        }
        if (name->view().find('\0') != std::string_view::npos) {
            raise_kind(FaultKind::ValueError, "embedded null character");
            return Codec::Unknown;
        }
    }
    const Codec c = codec_named(e);
    if (c == Codec::Unknown)
        raise_built(FaultKind::LookupError, [&] { return "unknown encoding: " + std::string(e); });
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
    BytesObject* const o = b.object();
    if (o != nullptr)
        if (const std::int64_t h = o->kept_hash(); h != 0) [[likely]]
            return h;
    const std::string_view v = b.view();
    std::int64_t h;
#if ATOMIC_LLONG_LOCK_FREE == 2   // (a small board has no such atomic, nor the room for them)
    static constinit std::atomic<std::int64_t> kept[256] = {};   // (each byte's, once asked for: 0 is no hash of one)
    if (v.size() == 1) {
        std::atomic<std::int64_t>& known = kept[static_cast<unsigned char>(v[0])];
        h = known.load(std::memory_order_relaxed);
        if (h == 0) [[unlikely]] {
            h = snk_hash_bytes(v.data(), 1);
            known.store(h, std::memory_order_relaxed);
        }
    } else
#endif
        h = snk_hash_bytes(v.data(), v.size());
    if (o != nullptr)
        o->keep_hash(h);
    return h;
}

Int hash_bytes(const bytes& b) { return detail::hash_seen(detail::hash_binary(b)); }

std::uint64_t hash_key(const bytes& b)
{
    const std::string_view v = b.view();
    return snk_hash_key_bytes(v.data(), v.size());
}

bytes int_to_bytes(Int n, Int length, const str& byteorder, bool is_signed)
{
    if (length > INT64_MAX || length < INT64_MIN)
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
    std::string out(static_cast<std::size_t>(length.value()), negative ? '\xff' : '\0');
#if SNAKEHEAD_BIGINT
    bigint::to_bytes(n.word(), little, out.data(), out.size());
#else
    // little-endian, 7 bytes at a time (a part fits 64 bits), then the sign's
    const auto size = static_cast<std::int64_t>(out.size());
    for (std::int64_t at = 0; at * 8 < needed; at += 7) {
        std::int64_t part = (rshift(n, Int(at * 8)) & Int::wrapped((std::int64_t{1} << 56) - 1)).value();
        for (std::int64_t k = at; k < size && k < at + 7; ++k, part >>= 8)
            out[static_cast<std::size_t>(k)] = static_cast<char>(part & 0xff);
    }
    if (!little)
        std::reverse(out.begin(), out.end());
#endif
    return bytes(std::string_view(out));
}

// -- the standard output's bytes ---------------------------------------------------------

Int write_output(Int which, const bytes& data)
{
    const shadow::Kept<bytes> kept(data);
    write_raw(which.value() == 2 ? Stream::err : Stream::out, data.view());
    return -detail::take_output_error(static_cast<int>(which.value()));
}
Int flush_output(Int which)
{
    flush_stream(which.value() == 2 ? Stream::err : Stream::out);
    return -detail::take_output_error(static_cast<int>(which.value()));
}

void output_lines(Int which, bool on)
{
    if (which.value() == 1)
        set_line_buffering(on);
}

Int open_kept_output() { return detail::open_kept(); }
void close_kept_output(Int number) { detail::close_kept(number.value()); }
str take_kept_output(Int number)
{
    const std::string text = detail::take_kept(number.value());
    return str(std::string_view(text));
}
void push_output(Int which, Int to) { detail::push_redirect(which.value() == 2 ? Stream::err : Stream::out, to.value()); }
void pop_output(Int which, Int to) { detail::pop_redirect(which.value() == 2 ? Stream::err : Stream::out, to.value()); }

Int int_from_bytes(ByteView b, const str& byteorder, bool is_signed)
{
    const bool little = byteorder == "little";
    if (!little && byteorder != "big")
        return raise_kind(FaultKind::ValueError, "byteorder must be either 'little' or 'big'"), Int(0);
#if SNAKEHEAD_BIGINT
    constexpr std::size_t word_bytes = 8;
#else
    constexpr std::size_t word_bytes = sizeof(detail::int_word) - 1;   // (one more may wrap)
#endif
    if (b.size <= word_bytes) {
        std::uint64_t word = 0;
        for (std::size_t i = 0; i < b.size; i++)
            word = word << 8 | b.data[little ? b.size - 1 - i : i];
        if (!is_signed || b.size == 0)
            return Int::from_u64(word);
        const int shift = 64 - 8 * static_cast<int>(b.size);
        return Int(static_cast<std::int64_t>(word << shift) >> shift);
    }
#if SNAKEHEAD_BIGINT
    return Int::of_word(bigint::from_bytes(b.view(), little, is_signed));
#else
    std::string raw(b.view());
    if (little)
        std::reverse(raw.begin(), raw.end());
    Int v = 0;
    for (std::size_t i = 0; i < raw.size();) {   // (six bytes at a time)
        std::int64_t part = 0, unit = 1;
        for (int k = 0; k < 6 && i < raw.size(); k++, i++) {
            part = part * 256 + static_cast<unsigned char>(raw[i]);
            unit *= 256;
        }
        v = v * Int(unit) + Int(part);
    }
    if (is_signed && !raw.empty() && static_cast<unsigned char>(raw[0]) >= 128) {
        Int whole_range = 1;
        for (std::size_t i = 0; i < raw.size(); i++)
            whole_range = whole_range * Int(256);
        v = v - whole_range;
    }
    return v;
#endif
}

namespace binascii {

namespace {
constexpr char base64_alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
struct ValueTable {
    std::uint8_t of[256];   // 255: not in the alphabet
};
constexpr ValueTable base64_values = [] {
    ValueTable t{};
    for (std::uint8_t& v : t.of)
        v = 255;
    for (std::uint8_t i = 0; i < 64; ++i)
        t.of[static_cast<std::uint8_t>(base64_alphabet[i])] = i;
    return t;
}();
constexpr ValueTable hex_values = [] {
    ValueTable t{};
    for (std::uint8_t& v : t.of)
        v = 255;
    for (std::uint8_t i = 0; i < 16; ++i)
        t.of[static_cast<std::uint8_t>("0123456789abcdef"[i])] = t.of[static_cast<std::uint8_t>("0123456789ABCDEF"[i])] = i;
    return t;
}();
}  // namespace

bytes hex_text(const bytes& data)
{
    const std::string_view s = data.view();
    BytesObject* const made = new_unset_bytes(2 * s.size());
    hex_digits(made->data(), s);
    return bytes::of_object(made);
}

bytes hex_data(const bytes& text)
{
    const std::string_view s = text.view();
    BytesObject* const made = new_unset_bytes(s.size() / 2);
    const std::size_t n = from_hex_digits(made->data(), s);
    return n == s.size() / 2 ? bytes::of_object(made) : bytes(std::string_view(reinterpret_cast<const char*>(made->data()), n));
}

// Quoted-printable, as CPython's Modules/binascii.c has it
bytes qp_data(const bytes& data, bool header)
{
    const std::string_view s = data.view();
    const std::size_t n = s.size();
    std::string out;
    out.reserve(n);
    for (std::size_t at = 0; at < n;) {
        const char c = s[at];
        if (c == '=') {
            if (++at >= n)
                break;
            const char d = s[at];
            if (d == '\n' || d == '\r') {   // a soft line break
                if (d != '\n')
                    at = std::min(s.find('\n', at), n);
                if (at < n)
                    ++at;
            } else if (d == '=') {   // (a broken case from a broken qp)
                out += '=';
                ++at;
            } else {
                const std::uint8_t high = hex_values.of[static_cast<std::uint8_t>(d)], low = at + 1 < n ? hex_values.of[static_cast<std::uint8_t>(s[at + 1])] : 255;
                if ((high | low) > 15) {
                    out += '=';
                } else {
                    out += static_cast<char>(high << 4 | low);
                    at += 2;
                }
            }
        } else if (header) {
            out += c == '_' ? ' ' : c;
            ++at;
        } else {
            const std::size_t end = std::min(s.find('=', at), n);
            out.append(s, at, end - at);
            at = end;
        }
    }
    return bytes(out);
}

bytes qp_text(const bytes& data, bool quotetabs, bool istext, bool header)
{
    constexpr std::size_t longest = 76;
    const std::string_view s = data.view();
    const std::size_t n = s.size(), first = s.find('\n');
    const bool crlf = first != std::string_view::npos && first > 0 && s[first - 1] == '\r';   // the line ends follow the first one's
    std::string out;
    out.reserve(n + n / 8 + 16);
    std::size_t length = 0;   // of the line under way
    const auto quoted = [&](char x) {
        const auto b = static_cast<std::uint8_t>(x);
        out += '=';
        out += "0123456789ABCDEF"[b >> 4];
        out += "0123456789ABCDEF"[b & 15];
    };
    const auto soft_break = [&] {
        out += crlf ? "=\r\n" : "=\n";
        length = 0;
    };
    for (std::size_t at = 0; at < n;) {
        const auto c = static_cast<std::uint8_t>(s[at]);
        const bool last = at + 1 == n;
        const char next = last ? '\0' : s[at + 1];
        if (c > 126 || c == '=' || (header && c == '_') || (c == '.' && length == 0 && (last || next == '\n' || next == '\r' || next == '\0'))
            || (!istext && (c == '\r' || c == '\n')) || ((c == '\t' || c == ' ') && last)
            || (c < 33 && c != '\r' && c != '\n' && (quotetabs || (c != '\t' && c != ' ')))) {
            if (length + 3 >= longest)
                soft_break();
            quoted(s[at]);
            ++at;
            length += 3;
        } else if (istext && (c == '\n' || (!last && c == '\r' && next == '\n'))) {
            length = 0;
            // protect against whitespace at the end of a line
            if (!out.empty() && (out.back() == ' ' || out.back() == '\t')) {
                const char x = out.back();
                out.pop_back();
                quoted(x);
            }
            out += crlf ? "\r\n" : "\n";
            at += c == '\r' ? 2 : 1;
        } else {
            if (!last && next != '\n' && length + 1 >= longest)
                soft_break();
            ++length;
            out += header && c == ' ' ? '_' : s[at];
            ++at;
        }
    }
    return bytes(out);
}

bytes base64_text(const bytes& data, bool newline)
{
    const std::string_view s = data.view();
    const std::size_t n = s.size();
    std::string out((n + 2) / 3 * 4 + (newline ? 1 : 0), '=');
    char* o = out.data();
    const auto at = [&](std::size_t i) { return static_cast<std::uint32_t>(static_cast<std::uint8_t>(s[i])); };
    std::size_t i = 0;
    for (; n - i >= 3; i += 3) {
        const std::uint32_t v = at(i) << 16 | at(i + 1) << 8 | at(i + 2);
        *o++ = base64_alphabet[v >> 18];
        *o++ = base64_alphabet[v >> 12 & 63];
        *o++ = base64_alphabet[v >> 6 & 63];
        *o++ = base64_alphabet[v & 63];
    }
    if (n != i) {   // (one byte or two, and what is left of the group stays "=")
        const std::uint32_t v = at(i) << 16 | (n - i == 2 ? at(i + 1) << 8 : 0);
        o[0] = base64_alphabet[v >> 18];
        o[1] = base64_alphabet[v >> 12 & 63];
        if (n - i == 2)
            o[2] = base64_alphabet[v >> 6 & 63];
    }
    if (newline)
        out.back() = '\n';
    return bytes(out);
}

bytes base64_data(const bytes& text)
{
    const std::string_view s = text.view();
    std::string out(s.size() / 4 * 3, '\0');
    char* o = out.data();
    const auto of = [&](std::size_t i) { return static_cast<std::uint32_t>(base64_values.of[static_cast<std::uint8_t>(s[i])]); };
    for (std::size_t i = 0; s.size() - i >= 4; i += 4) {
        const std::uint32_t a = of(i), b = of(i + 1), c = of(i + 2), d = of(i + 3);
        if ((a | b | c | d) > 63)
            break;
        const std::uint32_t v = a << 18 | b << 12 | c << 6 | d;
        *o++ = static_cast<char>(v >> 16);
        *o++ = static_cast<char>(v >> 8);
        *o++ = static_cast<char>(v);
    }
    return bytes(std::string_view(out).substr(0, static_cast<std::size_t>(o - out.data())));
}

}  // namespace binascii

}  // namespace snakehead
