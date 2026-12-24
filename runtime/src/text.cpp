// SPDX-License-Identifier: MIT
// Snakehead runtime, text: to_text (float repr in Python's spelling), print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/os.hpp"
#include "snakehead/str.hpp"
#if defined(SNAKEHEAD_HOST_TRACE)
#include "snakehead/trace.hpp"
#endif
#include "snakehead/bigint.hpp"
#endif
#include "float_text.hpp"

namespace snakehead {

std::string to_text(const str& s) { return s.text(); }
std::string to_text(const char* s) { return s; }
std::string to_text(bool v) { return v ? "True" : "False"; }
std::string to_text(int v) { return to_text(static_cast<std::int64_t>(v)); }
#if SNAKEHEAD_BIGINT
// a big one: its decimal digits. CPython's ValueError past 4300 goes on to the innermost guard at
// once, as what a __repr__ raises inside a container's text does: no code tests after a text is made.
std::string to_text(Int v)
{
    if (v.is_small())
        return to_text(v.value());
    std::string text = bigint::to_decimal(v.word());
    onward_if_raised();
    return text;
}
void int_text_big(Int v) { (void)to_text(v); }
#else
std::string to_text(Int v) { return to_text(v.value()); }
#endif
std::string to_text(std::uint64_t v) { return std::to_string(v); }

std::string to_text(std::int64_t v)
{
    char buf[24];
    auto r = std::to_chars(buf, buf + sizeof buf, v);
    return std::string(buf, r.ptr);
}

// repr(float): the shortest digits that round-trip, laid out as CPython's
// float_repr_style 'short' does: fixed notation when the decimal point falls
// within [-4, 16), scientific otherwise, and always a '.0' on whole numbers.
std::string to_text(double v)
{
    if (std::isnan(v))
        return "nan";
    if (std::isinf(v))
        return v < 0 ? "-inf" : "inf";
    if (v == 0.0)
        return std::signbit(v) ? "-0.0" : "0.0";

    char buf[64];
    std::string s(buf, detail::shortest_scientific(buf, buf + sizeof buf, v));   // "-d.ddde+XX"
    std::string sign;
    if (s[0] == '-') {
        sign = "-";
        s.erase(0, 1);
    }
    const auto e_at = s.find('e');
    const int exponent = std::stoi(s.substr(e_at + 1));
    std::string digits = s.substr(0, e_at);
    digits.erase(std::remove(digits.begin(), digits.end(), '.'), digits.end());
    const int decpt = exponent + 1;   // value = 0.digits * 10^decpt

    std::string out;
    if (decpt > -4 && decpt <= 16) {
        if (decpt <= 0) {
            out = "0." + std::string(static_cast<std::size_t>(-decpt), '0') + digits;
        } else if (static_cast<std::size_t>(decpt) >= digits.size()) {
            out = digits + std::string(static_cast<std::size_t>(decpt) - digits.size(), '0') + ".0";
        } else {
            out = digits.substr(0, static_cast<std::size_t>(decpt)) + "." +
                  digits.substr(static_cast<std::size_t>(decpt));
        }
    } else {
        out = digits.substr(0, 1);
        if (digits.size() > 1)
            out += "." + digits.substr(1);
        char ebuf[8];
        std::snprintf(ebuf, sizeof ebuf, "e%c%02d", exponent < 0 ? '-' : '+', std::abs(exponent));
        out += ebuf;
    }
    return sign + out;
}

std::string fixed(double v, int digits)
{
    if (std::isnan(v))   // CPython never writes a sign for a nan, whatever its sign bit
        return "nan";
    if (std::isinf(v))
        return v < 0 ? "-inf" : "inf";
    std::string buf(static_cast<std::size_t>(digits < 0 ? 6 : digits) + 400, '\0');
    buf.resize(static_cast<std::size_t>(
        detail::float_chars(buf.data(), buf.data() + buf.size(), v, std::chars_format::fixed, digits < 0 ? 6 : digits) - buf.data()));
    return buf;
}

#if defined(__EMSCRIPTEN__)
// Under node, the bytes as they are: Emscripten's stdout is line-based and ends a line at a
// NUL byte, which a Python str may hold. Elsewhere (a browser) its line-based output.
EM_JS(void, snakehead_write_bytes, (int fd, const char* data, int size), {
    var bytes = HEAPU8.subarray(data, data + size);
    if (typeof process !== 'undefined' && typeof require !== 'undefined') {
        require('fs').writeSync(fd, Buffer.from(bytes));
    } else {
        var text = UTF8ArrayToString(bytes, 0, size);
        if (text.endsWith('\n')) text = text.slice(0, -1);
        (fd == 2 ? err : out)(text);
    }
});
#endif

namespace {
// The process's sink for print()'s lines (set_line_sink): null, the stream itself. Every thread's
// print goes to it (a job's too), one whole line per call, so lines of two threads never mix
// within a line. The lock guards the sink's pointer and the writes to the stream; the sink itself
// is called after the lock is released (a sink that prints, or one a longjmp leaves, holds no
// lock), so it may be called from two threads at once.
LineSink line_sink = nullptr;
void* line_sink_data = nullptr;
snakehead::os::mutex output_lock;
// With a sink: the start of a line print(end=...) wrote on this thread, until its newline
// (stdout's, stderr's), or until the thread's job ends (flush_partial_lines).
thread_local std::string sink_pending[2];

std::string& pending_of(std::FILE* stream) { return sink_pending[stream == stderr ? 1 : 0]; }

// Each line to the sink, outside the lock.
void to_sink(LineSink sink, void* data, std::FILE* stream, const std::vector<std::string>& lines)
{
    for (const std::string& l : lines)
        sink(stream, l, data);
}
}  // namespace

void set_line_sink(LineSink sink, void* data)
{
    std::lock_guard<snakehead::os::mutex> hold(output_lock);
    line_sink = sink;
    line_sink_data = data;
}

namespace {

// A str may keep a lone surrogate (chr(0xD800)): in its UTF-8 bytes ED A0..BF and a continuation
// byte. Whether [s] holds one: only a string with an ED byte is looked at closely.
bool has_surrogate(const std::string& s)
{
    const char* end = s.data() + s.size();
    for (const char* p = s.data();
         (p = static_cast<const char*>(std::memchr(p, 0xED, static_cast<std::size_t>(end - p)))) != nullptr; ++p)
        if (p + 1 < end && static_cast<unsigned char>(p[1]) >= 0xA0)
            return true;
    return false;
}

bool surrogate_lead(const std::string& s, std::size_t at)
{
    return static_cast<unsigned char>(s[at]) == 0xED && at + 1 < s.size() && static_cast<unsigned char>(s[at + 1]) >= 0xA0;
}

char32_t surrogate_value(const std::string& s, std::size_t at)
{
    const unsigned c2 = at + 2 < s.size() ? static_cast<unsigned char>(s[at + 2]) : 0x80u;
    return static_cast<char32_t>(0xD000u | ((static_cast<unsigned char>(s[at + 1]) & 0x3Fu) << 6) | (c2 & 0x3Fu));
}

}  // namespace

namespace {

bool marks_escaped = false;

#if !defined(__EMSCRIPTEN__)
void put(std::FILE* stream, const std::string& text)
{
    if (!marks_escaped || stream != stdout || text.find('\x1e') == std::string::npos) {
        std::fwrite(text.data(), 1, text.size(), stream);
        return;
    }
    for (const char c : text) {
        std::fputc(c, stream);
        if (c == '\x1e')
            std::fputc(c, stream);
    }
}
#endif

}  // namespace

void escape_marks(bool on) noexcept { marks_escaped = on; }

void print_piece(std::FILE* stream, std::string& text, const std::string& piece)
{
    if (!has_surrogate(piece)) {
        text += piece;
        return;
    }
    if (stream == stderr) {
        // CPython's stderr errors are backslashreplace: the surrogate as \udxxx
        for (std::size_t at = 0; at < piece.size(); ++at) {
            if (!surrogate_lead(piece, at)) {
                text += piece[at];
                continue;
            }
            char esc[8];
            std::snprintf(esc, sizeof esc, "\\u%04x", static_cast<unsigned>(surrogate_value(piece, at)));
            text += esc;
            at += 2;
        }
        return;
    }
    // stdout's are strict: this piece's write fails, after the earlier ones went out; the
    // position is the code point's in the piece
    std::size_t position = 0, at = 0;
    for (; !surrogate_lead(piece, at); ++at)
        if ((static_cast<unsigned char>(piece[at]) & 0xC0) != 0x80)
            ++position;
    // the run of surrogates from there, which CPython reports together (each is 3 bytes)
    std::size_t count = 1;
    while (at + 3 * count < piece.size() && surrogate_lead(piece, at + 3 * count))
        ++count;
    if (!text.empty())
        write_text(stream, text);
    char message[160];
    const int n = count == 1
        ? std::snprintf(message, sizeof message,
              "'utf-8' codec can't encode character '\\u%04x' in position %lu: surrogates not allowed",
              static_cast<unsigned>(surrogate_value(piece, at)), static_cast<unsigned long>(position))
        : std::snprintf(message, sizeof message,
              "'utf-8' codec can't encode characters in position %lu-%lu: surrogates not allowed",
              static_cast<unsigned long>(position), static_cast<unsigned long>(position + count - 1));
    detail::stage_unicode_error("utf-8", piece, position, position + count, "surrogates not allowed");
    fault_message(FaultKind::UnicodeEncodeError, message, static_cast<std::size_t>(n));
}

void write_line(std::FILE* stream, const std::string& line)
{
#if defined(SNAKEHEAD_HOST_TRACE)
    host_trace::host_line(stream, line);
#endif
    LineSink sink = nullptr;
    void* data = nullptr;
    {
        std::lock_guard<snakehead::os::mutex> hold(output_lock);
        sink = line_sink;
        data = line_sink_data;
        if (sink == nullptr) {
#if defined(__EMSCRIPTEN__)
            const std::string text = line + "\n";
            snakehead_write_bytes(stream == stderr ? 2 : 1, text.data(), static_cast<int>(text.size()));
#else
            put(stream, line);
            std::fputc('\n', stream);
#endif
            return;
        }
    }
    std::string& pending = pending_of(stream);
    if (pending.empty()) {
        sink(stream, line, data);
        return;
    }
    const std::string whole = pending + line;
    pending.clear();
    sink(stream, whole, data);
}

void flush_output(bool err)
{
#if !defined(__EMSCRIPTEN__)
    std::fflush(err ? stderr : stdout);
#else
    (void)err;   // (written as it is printed)
#endif
}

void write_text(std::FILE* stream, const std::string& text)
{
    LineSink sink = nullptr;
    void* data = nullptr;
    {
        std::lock_guard<snakehead::os::mutex> hold(output_lock);
        sink = line_sink;
        data = line_sink_data;
        if (sink == nullptr) {
#if defined(__EMSCRIPTEN__)
            snakehead_write_bytes(stream == stderr ? 2 : 1, text.data(), static_cast<int>(text.size()));
#else
            put(stream, text);
#endif
            return;
        }
    }
    std::string& pending = pending_of(stream);
    pending += text;
    std::vector<std::string> lines;
    std::size_t start = 0;
    for (std::size_t nl = pending.find('\n'); nl != std::string::npos; nl = pending.find('\n', start)) {
        lines.push_back(pending.substr(start, nl - start));
        start = nl + 1;
    }
    pending.erase(0, start);
    to_sink(sink, data, stream, lines);
}

void flush_partial_lines()
{
    LineSink sink = nullptr;
    void* data = nullptr;
    {
        std::lock_guard<snakehead::os::mutex> hold(output_lock);
        sink = line_sink;
        data = line_sink_data;
    }
    for (std::FILE* stream : {stdout, stderr}) {
        std::string& pending = pending_of(stream);
        if (pending.empty())
            continue;
        const std::string line = std::move(pending);
        pending.clear();
        if (sink != nullptr)
            sink(stream, line, data);
        else
            write_text(stream, line);   // (the sink was taken away meanwhile: to the stream)
    }
}

}  // namespace snakehead
