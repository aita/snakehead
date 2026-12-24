// SPDX-License-Identifier: MIT
// Snakehead runtime, text: to_text (float repr in Python's spelling), print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <cerrno>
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
#if defined(_WIN32)
#include <fcntl.h>   // _O_BINARY
#include <io.h>      // _setmode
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

namespace {

bool marks_escaped = false;

#if !defined(__EMSCRIPTEN__)
bool put(std::FILE* stream, const std::string& text)
{
    if (!marks_escaped || stream != stdout || text.find('\x1e') == std::string::npos)
        return std::fwrite(text.data(), 1, text.size(), stream) == text.size();
    for (const char c : text)
        if (std::fputc(c, stream) == EOF || (c == '\x1e' && std::fputc(c, stream) == EOF))
            return false;
    return true;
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

std::atomic<bool> detail::output_errors_raise{false};

namespace {

std::atomic<int> output_error[2];
// the last error of stdout that was told: what it kept from being written is lost, which the end says too
// (CPython still has the bytes, and fails to write them again)
std::atomic<int> output_lost{0};

// A write to a standard stream, [ok] or not: the first error is kept until it is told (a flush, a safe
// point, the program's end). The stream may be written again after it, as CPython's.
#if defined(SNAKEHEAD_OUTPUT_CANNOT_FAIL)   // (a board whose writes report no error: runtime/mcu/bare)
void note_output(std::FILE*, bool) {}
#else
void note_output(std::FILE* stream, bool ok)
{
    if (ok) [[likely]]
        return;
#if defined(_WIN32)
    if (_fileno(stream) < 0)   // no console and no redirection: there is no output (set_stand_alone)
        return;
#endif
    const int code = errno != 0 ? errno : EIO;
    std::clearerr(stream);
    int none = 0;
    output_error[stream == stderr ? 1 : 0].compare_exchange_strong(none, code);
#if !defined(__EMSCRIPTEN__)
    if (stream == stdout && detail::output_errors_raise.load(std::memory_order_relaxed))
        detail::interrupt_state.fetch_or(detail::interrupt_output, std::memory_order_relaxed);
#endif
}
#endif

}  // namespace

int detail::take_output_error(int which)
{
    if (which == 1)
        interrupt_state.fetch_and(~interrupt_output, std::memory_order_relaxed);
    const int code = output_error[which == 2 ? 1 : 0].exchange(0);
    if (code != 0 && which == 1)
        output_lost.store(code, std::memory_order_relaxed);
    return code;
}

int finish_output(int status)
{
    flush_stream(stdout);
#if defined(SNAKEHEAD_OUTPUT_CANNOT_FAIL)
    return status;
#endif
    static_cast<void>(detail::take_output_error(1));
    const int code = output_lost.load(std::memory_order_relaxed);
    if (code == 0) {
#if defined(_WIN32)
        if (_fileno(stderr) < 0)
            return status;
#endif
        // (nobody can be told of an error of stderr's, but by the status)
        return std::fflush(stderr) != 0 || std::ferror(stderr) != 0 || detail::take_output_error(2) != 0 ? 120 : status;
    }
    std::fprintf(stderr, "Exception ignored while flushing sys.stdout:\n%s: [Errno %d] %s\n",
                 descriptor_of(detail::system_error(code))->name, code, std::strerror(code));
    std::fflush(stderr);
    return 120;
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
            note_output(stream, put(stream, line) && std::fputc('\n', stream) != EOF);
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

void flush_printed(bool err)
{
#if !defined(__EMSCRIPTEN__)
    flush_stream(err ? stderr : stdout);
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
            note_output(stream, put(stream, text));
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

int detail::write_whole(bool err, std::string_view text)
{
    std::lock_guard<snakehead::os::mutex> hold(output_lock);
#if defined(__EMSCRIPTEN__)
    snakehead_write_bytes(err ? 2 : 1, text.data(), static_cast<int>(text.size()));
    return 0;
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
    if (text.empty()) [[likely]]
        return 0;
    const int code = errno != 0 ? errno : EIO;
    std::clearerr(stream);
#if defined(_WIN32)
    if (_fileno(stream) < 0)
        return 0;
#endif
    if (!err)
        output_lost.store(code, std::memory_order_relaxed);   // (the program's end says it, as CPython's)
    return code;
#endif
}

void write_raw(std::FILE* stream, std::string_view data)
{
    {
        std::lock_guard<snakehead::os::mutex> hold(output_lock);
        if (line_sink == nullptr) {
#if defined(__EMSCRIPTEN__)
            snakehead_write_bytes(stream == stderr ? 2 : 1, data.data(), static_cast<int>(data.size()));
#elif defined(_WIN32)
            // the stream translates "\n": its bytes as they are, for this write
            std::fflush(stream);
            const int before = _setmode(_fileno(stream), _O_BINARY);
            note_output(stream, std::fwrite(data.data(), 1, data.size(), stream) == data.size() && std::fflush(stream) == 0);
            if (before != -1)
                _setmode(_fileno(stream), before);
#else
            note_output(stream, std::fwrite(data.data(), 1, data.size(), stream) == data.size());
#endif
            return;
        }
    }
    write_text(stream, std::string(data));
}

void flush_stream(std::FILE* stream)
{
    note_output(stream, std::fflush(stream) == 0);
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
