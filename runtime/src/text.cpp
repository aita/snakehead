// SPDX-License-Identifier: MIT
// Snakehead runtime, text: to_text (float repr in Python's spelling), print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif
#if defined(_WIN32)
#include <io.h>      // _get_osfhandle
#define WIN32_LEAN_AND_MEAN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#elif !defined(__EMSCRIPTEN__)
#include <unistd.h>
#if !defined(SNAKEHEAD_MCU)
#include <climits>   // PIPE_BUF
#include <fcntl.h>
#include <poll.h>
#include <sys/stat.h>
#endif
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/core/output.hpp"
#include "snakehead/os.hpp"
#include "snakehead/str.hpp"
#include "snakehead/threads.hpp"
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
// a big one: its decimal digits; past 4300 CPython's ValueError, left pending
std::string to_text(Int v)
{
    return v.is_small() ? to_text(v.value()) : bigint::to_decimal(v.word());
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

void detail::put_repr(std::string& out, std::int64_t v)
{
    char buf[snk_int_text_max];
    out.append(buf, snk_i64_text(buf, v));
}

void detail::put_repr(std::string& out, double v)
{
    char buf[snk_float_repr_max];
    out.append(buf, snk_float_repr(buf, v));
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
// Under node, the bytes as they are: Emscripten's stdout is line-based and ends a line at a NUL byte, which a
// Python str may hold. Elsewhere (a browser) its line-based output. How many bytes went out, or less than 0
// for an error, by its place in wasm_errors. (A pipe of node's may be one that does not wait: then this does.)
EM_JS(int, snakehead_write_bytes, (int fd, const char* data, int size), {
    var bytes = HEAPU8.subarray(data, data + size);
    if (typeof process !== 'undefined' && typeof require !== 'undefined') {
        for (;;) {
            try {
                return require('fs').writeSync(fd, Buffer.from(bytes));
            } catch (e) {
                if (e.code === 'EAGAIN') {
                    if (typeof SharedArrayBuffer !== 'undefined')
                        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 5);
                } else if (e.code !== 'EINTR') {
                    return -1 - ['EIO', 'EPIPE', 'ENOSPC', 'EBADF', 'EFBIG', 'EDQUOT'].indexOf(e.code);
                }
            }
        }
    }
    var text = UTF8ArrayToString(bytes, 0, size);
    if (text.endsWith('\n')) text = text.slice(0, -1);
    (fd == 2 ? err : out)(text);
    return size;
});
#endif

// -- the outputs' writes (docs/design/output.md) ---------------------------------------------------
//
// The core has the buffers and says when they go out (snakehead/core/output.hpp); here are the system's write,
// the lock, a host's sink, and the errors.

namespace {
// The process's sink for print()'s lines (set_stream_sink): null, the stream itself. Every thread's
// print goes to it (a job's too), one whole line per call, so lines of two threads never mix
// within a line. Each stream has its lock, for its buffer and the sink, which only a thread with both changes: a
// thread that waits for stdout's reader holds up none that writes to stderr, as under CPython. The sink itself
// is called after the lock is released (a sink that prints, or one a fatal error leaves, holds no
// lock), so it may be called from two threads at once.
struct Sink {
    void (*call)(detail::AnySink sink, Stream stream, const std::string& line, void* data) = nullptr;
    detail::AnySink sink = nullptr;
    void* data = nullptr;
};
Sink line_sink;
snakehead::os::mutex output_locks[2];
snakehead::os::mutex& mutex_of(Stream stream) { return output_locks[stream == Stream::err ? 1 : 0]; }
// The process ends, or there is no memory: this thread's writes are no wait another thread may collect in.
thread_local bool last_words = false;

// A stream's lock, for as long as it lives. Whoever has it may wait for a slow reader, so a thread that waits for it is
// blocked, as for any lock (threads.hpp).
class Writing {
public:
    explicit Writing(Stream stream) : lock(mutex_of(stream))
    {
        if (!lock.try_lock()) {
            const threading::Blocked waiting;
            lock.lock();
        }
    }
    ~Writing() { lock.unlock(); }
    Writing(const Writing&) = delete;
    Writing& operator=(const Writing&) = delete;

private:
    snakehead::os::mutex& lock;
};

constexpr std::int32_t number_of(Stream stream) { return stream == Stream::err ? snk_output_err : snk_output_out; }

#if !defined(SNAKEHEAD_MCU)
// Where redirect_stdout and redirect_stderr send what is printed (bytes.hpp, push_output): the last of a stream's
// counts. Read without the lock where a stream has none, which is nearly always.
struct Redirects {
    snakehead::os::mutex lock;
    std::vector<std::int64_t> to[2];
    std::unordered_map<std::int64_t, std::string> kept;
    std::int64_t last = 0;
};
Redirects& redirects()
{
    static Redirects* const all = new Redirects;   // (never destroyed: a thread may print as the process ends)
    return *all;
}
std::atomic<bool> redirected[2];

// Whether the text is kept; [stream] becomes the one it goes to otherwise
bool redirect(Stream& stream, std::string_view text, bool line)
{
    if (last_words)
        return false;
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    const std::vector<std::int64_t>& to = all.to[stream == Stream::err ? 1 : 0];
    if (to.empty())
        return false;
    if (to.back() < 0) {
        stream = to.back() == -2 ? Stream::err : Stream::out;
        return false;
    }
    std::string& kept = all.kept[to.back()];
    kept += text;
    if (line)
        kept += '\n';
    return true;
}
inline bool is_redirected(Stream& stream, std::string_view text, bool line)
{
    return redirected[stream == Stream::err ? 1 : 0].load(std::memory_order_relaxed) && redirect(stream, text, line);
}
#else
inline bool is_redirected(Stream&, std::string_view, bool) { return false; }
#endif

// With a sink: the start of a line print(end=...) wrote on this thread, until its newline
// (stdout's, stderr's), or until the thread's job ends (flush_partial_lines).
thread_local std::string sink_pending[2];

std::string& pending_of(Stream stream) { return sink_pending[stream == Stream::err ? 1 : 0]; }

[[maybe_unused]] snk_written all_but(std::size_t size, int error, bool kept)
{
    snk_written w;
    w.size = size;
    w.error = error;
    w.kept = kept;
    return w;
}

#if defined(__EMSCRIPTEN__)
snk_written write_now(int fd, const char* t, std::size_t n)
{
    constexpr int wasm_errors[] = {EIO, EIO, EPIPE, ENOSPC, EBADF, EFBIG, EDQUOT};
    std::size_t done = 0;
    while (done < n) {
        const int r = snakehead_write_bytes(fd, t + done, static_cast<int>((std::min)(n - done, std::size_t{1} << 30)));
        if (r < 0)
            return all_but(done, wasm_errors[r >= -7 ? -r : 0], false);
        done += static_cast<std::size_t>(r);
    }
    return all_but(done, 0, false);
}
#elif defined(SNAKEHEAD_MCU)
// (the board's own output, by its C library's name)
snk_written write_now(int fd, const char* t, std::size_t n)
{
    std::size_t done = 0;
    while (done < n) {
        const auto r = ::write(fd, t + done, n - done);
        if (r < 0 && errno == EINTR)   // (a tick)
            continue;
        if (r <= 0)
            return all_but(done, r < 0 && errno != 0 ? errno : EIO, false);
        done += static_cast<std::size_t>(r);
    }
    return all_but(done, 0, false);
}
#elif defined(_WIN32)
// The C library's handle of a descriptor, whatever became of it: -1 for one that is closed, -2 where there is no
// console and no redirection. (Its write would change "\n", and what it is told of a closed one ends the program.)
std::intptr_t handle_of(int fd)
{
    const auto before = _set_thread_local_invalid_parameter_handler(
        [](const wchar_t*, const wchar_t*, const wchar_t*, unsigned, std::uintptr_t) {});
    const std::intptr_t h = _get_osfhandle(fd);
    _set_thread_local_invalid_parameter_handler(before);
    return h;
}
int code_of(DWORD error)
{
    switch (error) {
    case ERROR_BROKEN_PIPE:
    case ERROR_NO_DATA:
    case ERROR_PIPE_NOT_CONNECTED: return EPIPE;
    case ERROR_DISK_FULL:
    case ERROR_HANDLE_DISK_FULL: return ENOSPC;
    case ERROR_INVALID_HANDLE:
    case ERROR_ACCESS_DENIED: return EBADF;   // (as the C library's: a handle that is not for writing)
    case ERROR_NOT_ENOUGH_MEMORY: return ENOMEM;
    default: return EIO;
    }
}
snk_written write_now(int fd, const char* t, std::size_t n)
{
    const std::intptr_t h = handle_of(fd);
    if (h == -2)
        return all_but(n, 0, false);
    if (h == -1)
        return all_but(0, EBADF, false);
    std::size_t done = 0;
    while (done < n) {
        // (a console takes no more than this at a time on older systems)
        const auto piece = static_cast<DWORD>((std::min)(n - done, std::size_t{32000}));
        DWORD wrote = 0;
        if (!WriteFile(reinterpret_cast<HANDLE>(h), t + done, piece, &wrote, nullptr))
            return all_but(done, code_of(GetLastError()), false);
        if (wrote == 0)   // (a pipe that does not wait is full)
            return all_but(done, EAGAIN, true);
        done += wrote;
    }
    return all_but(done, 0, false);
}
bool on_terminal(int fd)
{
    const std::intptr_t h = handle_of(fd);
    DWORD mode = 0;
    return h != -1 && h != -2 && GetConsoleMode(reinterpret_cast<HANDLE>(h), &mode) != 0;
}
#else
// What is no file on a disk may have a slow reader. There a Ctrl+C ends the wait, by the rule of the files'
// writes (stdlib/snakehead_system_build.py, sys_write_waiting), and what waited is given up, or the program's end
// would wait for it again: poll() first, then no more than PIPE_BUF bytes,
// for which it promises room. A descriptor that does not wait (O_NONBLOCK) gets no poll().
snk_written write_now(int fd, const char* t, std::size_t n)
{
    struct stat about;
    const bool disk = fstat(fd, &about) == 0 && (S_ISREG(about.st_mode) || S_ISBLK(about.st_mode));
    const int flags = disk ? -1 : fcntl(fd, F_GETFL);
    const bool waits = flags >= 0 && (flags & O_NONBLOCK) == 0;
    std::size_t done = 0;
    while (done < n) {
        std::size_t piece = n - done;
        if (waits) {
            pollfd ready = {fd, POLLOUT, 0};
            // (what is there already is written, Ctrl+C or not; and no poll() is for long, so that one that comes
            // just before it is seen)
            for (int wait = 0; poll(&ready, 1, wait) <= 0; wait = 100)
                if (interrupt_pending() && takes_interrupts() && !last_words)
                    return all_but(done, snk_output_interrupted, false);
            piece = (std::min)(piece, static_cast<std::size_t>(PIPE_BUF));
        }
        const ssize_t r = ::write(fd, t + done, piece);
        if (r >= 0) {
            done += static_cast<std::size_t>(r);
            continue;
        }
        const int error = errno;
        if (error != EINTR)
            return all_but(done, error, error == EAGAIN || error == EWOULDBLOCK);
    }
    return all_but(done, 0, false);
}
bool on_terminal(int fd) { return isatty(fd) != 0; }
#endif

}  // namespace

extern "C" snk_written snk_rt_output(std::int32_t which, const char* t, std::size_t n)
{
    if (last_words)
        return write_now(which, t, n);
    const threading::Blocked waiting;   // (no stop waits for a pipe's reader)
    return write_now(which, t, n);
}

void detail::set_sink(void (*call)(AnySink sink, Stream stream, const std::string& line, void* data), AnySink sink, void* data)
{
    const Writing out(Stream::out), err(Stream::err);
    line_sink = sink != nullptr ? Sink{call, sink, data} : Sink{};
}

void set_stream_sink(StreamSink sink, void* data)
{
    detail::set_sink([](detail::AnySink s, Stream stream, const std::string& line, void* d) {
        reinterpret_cast<StreamSink>(s)(stream, line, d);
    }, reinterpret_cast<detail::AnySink>(sink), data);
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

}  // namespace

void escape_marks(bool on) noexcept { marks_escaped = on; }

bool print_piece(Stream stream, std::string& text, const std::string& piece)
{
    if (raised()) [[unlikely]] {   // (making the piece raised)
        if (!text.empty())
            write_text(stream, text);
        return false;
    }
    if (!has_surrogate(piece)) {
        text += piece;
        return true;
    }
    if (stream == Stream::err) {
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
        return true;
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
    raise_kind(FaultKind::UnicodeEncodeError, message, n);
    return false;
}

std::atomic<bool> detail::output_errors_raise{false};

namespace {

std::atomic<int> output_error[2];
// the last error of stdout that was told: what it kept from being written is lost, which the end says too
// (CPython still has the bytes, and fails to write them again)
std::atomic<int> output_lost{0};
// A Ctrl+C ended a write's wait.
std::atomic<bool> output_cut{false};

// What a write to a standard stream gave: the first error is kept until it is told (a flush, a safe
// point, the program's end). The stream may be written again after it, as CPython's. A Ctrl+C that ended a wait
// is told by its own request, at the next safe point or by finish_output.
void note_output(Stream stream, std::int32_t code)
{
    if (code == 0) [[likely]]
        return;
    if (code == snk_output_interrupted)
        return output_cut.store(true, std::memory_order_relaxed);
    int none = 0;
    output_error[stream == Stream::err ? 1 : 0].compare_exchange_strong(none, code);
#if !defined(__EMSCRIPTEN__)
    if (stream == Stream::out && detail::output_errors_raise.load(std::memory_order_relaxed))
        detail::interrupt_state.fetch_or(detail::interrupt_output, std::memory_order_relaxed);
#endif
}

#if !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
void at_exit()
{
    snakehead::os::mutex& lock = mutex_of(Stream::out);
    if (!lock.try_lock())   // (a thread that will not run again may have it)
        return detail::flush_last();
    last_words = true;
    static_cast<void>(snk_output_flush(snk_output_out));
    snk_output_set_mode(snk_output_out, SNK_OUTPUT_AT_ONCE);   // (what a later exit function prints)
    last_words = false;
    lock.unlock();
}
#endif

// The first write to the standard output (the lock held): when it goes out, and that the process's end writes
// what is left, in a host's process too, which calls nothing at its end.
bool opened = false;
void open_output()
{
    opened = true;
#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)
    snk_output_set_mode(snk_output_out, SNK_OUTPUT_AT_ONCE);
#else
    if (on_terminal(1))
        snk_output_set_mode(snk_output_out, SNK_OUTPUT_LINES);
    static_cast<void>(std::atexit(at_exit));
#endif
}

struct How {
    bool raw = false;     // "\n" stays on Windows
    bool marked = true;   // escape_marks() holds
};

// A piece of a text into the stream (the lock held). On Windows "\n" becomes "\r\n", as in CPython's,
// but not where a host reads the output (escape_marks): it takes answers from it and writes the lines' ends itself.
std::int32_t put_piece(Stream stream, std::string_view t, How how)
{
#if defined(_WIN32)
    const bool lines = !how.raw && !(marks_escaped && stream == Stream::out);
#else
    constexpr bool lines = false;
#endif
    const bool marks = marks_escaped && how.marked && stream == Stream::out;
    const std::int32_t which = number_of(stream);
    if (!lines && !marks) [[likely]]
        return snk_output_put(which, t.data(), t.size());
    std::int32_t error = 0;
    const auto put = [&](std::string_view piece) {
        if (const std::int32_t e = snk_output_put(which, piece.data(), piece.size()); error == 0)
            error = e;
    };
    std::size_t from = 0;
    for (std::size_t at = 0; at < t.size(); ++at) {
        const bool line = lines && t[at] == '\n';
        if (!line && !(marks && t[at] == '\x1e'))
            continue;
        put(t.substr(from, at - from));
        put(line ? std::string_view("\r") : std::string_view("\x1e"));
        from = at;   // (the character itself goes with what follows it)
    }
    put(t.substr(from));
    return error;
}

// Before a text goes to the stream (the lock held): whether it is written.
static inline bool may_write(Stream stream)
{
    if (stream != Stream::out)
        return true;
    if (!opened) [[unlikely]]
        open_output();
    if (!output_cut.load(std::memory_order_relaxed) || !takes_interrupts()) [[likely]]
        return true;
    // From a wait that a Ctrl+C ended to the safe point that raises KeyboardInterrupt: CPython has raised it
    // already, and prints nothing more.
    if (interrupt_pending())
        return false;
    output_cut.store(false, std::memory_order_relaxed);
    return true;
}

// One text, whole beside other threads' (the lock held).
void put_text(Stream stream, std::string_view t, How how)
{
    if (!may_write(stream))
        return;
    const std::int32_t error = put_piece(stream, t, how), end = snk_output_end(number_of(stream));
    note_output(stream, error != 0 ? error : end);
}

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
    flush_stream(Stream::out);
#if defined(SNAKEHEAD_MCU)   // (a board's output has no errors to tell)
    return status;
#else
    static_cast<void>(detail::take_output_error(1));
    const int code = output_lost.load(std::memory_order_relaxed);
    if (output_cut.load(std::memory_order_relaxed) && interrupt_pending()) {   // (while the end waited: nobody was told)
        detail::write_report("Exception ignored while flushing sys.stdout:\nKeyboardInterrupt: \n", true);
        return 120;
    }
    if (code == 0)   // (nobody can be told of an error of stderr's, but by the status)
        return detail::take_output_error(2) != 0 ? 120 : status;
    detail::write_report(std::string("Exception ignored while flushing sys.stdout:\n") + descriptor_of(detail::system_error(code))->name
                         + ": [Errno " + std::to_string(code) + "] " + std::strerror(code) + "\n");
    return 120;
#endif
}

void detail::write_report(std::string_view text, bool last)
{
    if (last) {
        flush_last();
        last_words = true;
        snakehead::os::mutex& lock = mutex_of(Stream::err);
        if (lock.try_lock()) {
            put_text(Stream::err, text, {});
            lock.unlock();
        } else {   // (the thread that has the lock may not run again)
            static_cast<void>(snk_rt_output(snk_output_err, text.data(), text.size()));
        }
        last_words = false;
        return;
    }
    flush_stream(Stream::out);
    const Writing hold(Stream::err);
    put_text(Stream::err, text, {});
}

// (the thread that has the lock may not run again)
void detail::flush_last()
{
    last_words = true;
    snakehead::os::mutex& lock = mutex_of(Stream::out);
    if (lock.try_lock()) {
        note_output(Stream::out, snk_output_flush(snk_output_out));
        lock.unlock();
    } else {
        snk_output_rescue(snk_output_out);
    }
    last_words = false;
}

void detail::write_mark(std::string_view bytes)
{
    const Writing hold(Stream::out);
    put_text(Stream::out, bytes, How{.raw = false, .marked = false});
}

void write_line(Stream stream, const std::string& line)
{
#if defined(SNAKEHEAD_HOST_TRACE)
    host_trace::host_line(stream, line);
#endif
    if (is_redirected(stream, line, true)) [[unlikely]]
        return;
    Sink sink;
    {
        const Writing hold(stream);
        if (line_sink.sink == nullptr) [[likely]] {
#if defined(_WIN32) || defined(__EMSCRIPTEN__)   // (its newline is changed; a browser's output is by whole lines)
            return put_text(stream, line + "\n", {});
#else
            if (marks_escaped) [[unlikely]]
                return put_text(stream, line + "\n", {});
            if (may_write(stream))
                note_output(stream, snk_output_line(number_of(stream), line.data(), line.size()));
            return;
#endif
        }
        sink = line_sink;
    }
    std::string& pending = pending_of(stream);
    if (pending.empty()) {
        sink.call(sink.sink, stream, line, sink.data);
        return;
    }
    const std::string whole = pending + line;
    pending.clear();
    sink.call(sink.sink, stream, whole, sink.data);
}

#if !defined(SNAKEHEAD_MCU)
std::int64_t detail::open_kept()
{
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    all.kept[++all.last];
    return all.last;
}
void detail::close_kept(std::int64_t number)
{
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    all.kept.erase(number);
}
std::string detail::take_kept(std::int64_t number)
{
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    return std::exchange(all.kept[number], std::string());
}
void detail::push_redirect(Stream stream, std::int64_t to)
{
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    const int i = stream == Stream::err ? 1 : 0;
    all.to[i].push_back(to);
    redirected[i].store(true, std::memory_order_relaxed);
}
void detail::pop_redirect(Stream stream, std::int64_t to)
{
    Redirects& all = redirects();
    const std::lock_guard hold(all.lock);
    const int i = stream == Stream::err ? 1 : 0;
    std::vector<std::int64_t>& of = all.to[i];
    for (std::size_t k = of.size(); k-- > 0;)
        if (of[k] == to) {
            of.erase(of.begin() + static_cast<std::ptrdiff_t>(k));
            break;
        }
    redirected[i].store(!of.empty(), std::memory_order_relaxed);
}
#else   // (a board's program has no contextlib.redirect_stdout)
std::int64_t detail::open_kept() { return 0; }
void detail::close_kept(std::int64_t) {}
std::string detail::take_kept(std::int64_t) { return {}; }
void detail::push_redirect(Stream, std::int64_t) {}
void detail::pop_redirect(Stream, std::int64_t) {}
#endif

void flush_printed(bool err) { flush_stream(err ? Stream::err : Stream::out); }

void write_text(Stream stream, const std::string& text)
{
    if (is_redirected(stream, text, false)) [[unlikely]]
        return;
    Sink sink;
    {
        const Writing hold(stream);
        if (line_sink.sink == nullptr) [[likely]]
            return put_text(stream, text, {});
        sink = line_sink;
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
    for (const std::string& l : lines)
        sink.call(sink.sink, stream, l, sink.data);
}

bool detail::stand_alone = false;

extern "C++" int detail::write_whole(bool err, std::string_view text)
{
    const Stream stream = err ? Stream::err : Stream::out;
    const Writing hold(stream);
    if (!may_write(stream))
        return 0;
    std::int32_t code = put_piece(stream, text, How{.raw = false, .marked = false});
    if (const std::int32_t end = snk_output_end(number_of(stream)); code == 0)
        code = end;
    if (code == 0) [[likely]]
        return 0;
    if (code == snk_output_interrupted) {
        note_output(stream, code);
        return 0;
    }
    output_lost.store(code, std::memory_order_relaxed);   // (the program's end says it, as CPython's)
    return code;
}

void write_raw(Stream stream, std::string_view data)
{
    if (is_redirected(stream, data, false)) [[unlikely]]
        return;
    {
        const Writing hold(stream);
        if (line_sink.sink == nullptr) [[likely]]
            return put_text(stream, data, How{.raw = true, .marked = false});
    }
    write_text(stream, std::string(data));
}

void flush_stream(Stream stream)
{
    const Writing hold(stream);
    note_output(stream, snk_output_flush(number_of(stream)));
}

void set_line_buffering([[maybe_unused]] bool on)
{
    const Writing hold(Stream::out);
    if (!opened)
        open_output();
#if !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)   // (there each text goes out at once)
    snk_output_set_mode(snk_output_out, on ? SNK_OUTPUT_LINES : SNK_OUTPUT_FULL);
#endif
}

void flush_partial_lines()
{
    Sink sink;
    {
        const Writing hold(Stream::out);
        sink = line_sink;
    }
    for (const Stream stream : {Stream::out, Stream::err}) {
        std::string& pending = pending_of(stream);
        if (pending.empty())
            continue;
        const std::string line = std::move(pending);
        pending.clear();
        if (sink.sink != nullptr)
            sink.call(sink.sink, stream, line, sink.data);
        else
            write_text(stream, line);   // (the sink was taken away meanwhile: to the stream)
    }
}

}  // namespace snakehead
