// SPDX-License-Identifier: MIT
// Snakehead runtime, text: to_text (float repr in Python's spelling), print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <cerrno>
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
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/os.hpp"
#include "snakehead/str.hpp"
#if defined(SNAKEHEAD_HOST_TRACE)
#include "snakehead/trace.hpp"
#endif
#include "snakehead/bigint.hpp"
#include "snakehead/core/number.hpp"
#endif

#include "message.hpp"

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
std::string to_text(std::uint64_t v)
{
    char buf[snk_int_text_max];
    return std::string(buf, snk_u64_text(buf, v));
}

std::string to_text(std::int64_t v)
{
    char buf[snk_int_text_max];
    return std::string(buf, snk_i64_text(buf, v));
}

// repr(float), by the core (snakehead/core/number.hpp)
std::string to_text(double v)
{
    char buf[snk_float_repr_max];
    return std::string(buf, snk_float_repr(buf, v));
}

std::string fixed(double v, int digits)
{
    if (!std::isfinite(v))   // CPython never writes a sign for a nan, whatever its sign bit
        return to_text(v);
    const snk_float_form form{'f', false, digits < 0 ? 6 : digits};
    const double a = std::fabs(v);
    const std::size_t sign = std::signbit(v) ? 1 : 0, room = snk_float_text_room(a, form) + 1;
    char here[512];
    if (room <= sizeof here) {
        here[0] = '-';
        return std::string(here, sign + snk_float_text(here + sign, a, form));
    }
    std::string out(room, '-');
    out.resize(sign + snk_float_text(out.data() + sign, a, form));
    return out;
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
            char esc[snk_escape_max];
            text.append(esc, snk_escape_hex(esc, surrogate_value(piece, at)));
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
    const std::size_t n = count == 1
        ? detail::message(message, "'utf-8' codec can't encode character '\\u", detail::Hex{surrogate_value(piece, at), 4},
                          "' in position ", position, ": surrogates not allowed")
        : detail::message(message, "'utf-8' codec can't encode characters in position ", position, "-", position + count - 1,
                          ": surrogates not allowed");
    detail::stage_unicode_error("utf-8", piece, position, position + count, "surrogates not allowed");
    fault_message(FaultKind::UnicodeEncodeError, message, n);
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
            std::fwrite(line.data(), 1, line.size(), stream);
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
            std::fwrite(text.data(), 1, text.size(), stream);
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

bool detail::stand_alone = false;

void detail::write_whole(bool err, std::string_view text)
{
    std::lock_guard<snakehead::os::mutex> hold(output_lock);
#if defined(__EMSCRIPTEN__)
    snakehead_write_bytes(err ? 2 : 1, text.data(), static_cast<int>(text.size()));
#else
    // (a signal's handler may interrupt the write after some of it or none: the rest is written then, as CPython does)
    std::FILE* stream = err ? stderr : stdout;
    while (!text.empty()) {
        errno = 0;
        text.remove_prefix(std::fwrite(text.data(), 1, text.size(), stream));
        if (!text.empty()) {
            if (errno != EINTR)
                break;
            std::clearerr(stream);
        }
    }
#endif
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
