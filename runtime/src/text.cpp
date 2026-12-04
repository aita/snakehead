// Snakehead runtime, text: to_text (float repr in Python's spelling), print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#endif

namespace snakehead {

std::string to_text(const str& s) { return s.text(); }
std::string to_text(const char* s) { return s; }
std::string to_text(bool v) { return v ? "True" : "False"; }
std::string to_text(int v) { return to_text(static_cast<std::int64_t>(v)); }
std::string to_text(Int v) { return to_text(v.value()); }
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
    auto r = std::to_chars(buf, buf + sizeof buf, v, std::chars_format::scientific);
    std::string s(buf, r.ptr);   // "-d.ddde+XX"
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
    char buf[512];
    auto r = std::to_chars(buf, buf + sizeof buf, v, std::chars_format::fixed, digits);
    return std::string(buf, r.ptr);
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
// The calling thread's sink for print()'s lines (set_line_sink): null, the stream itself.
thread_local LineSink line_sink = nullptr;
thread_local void* line_sink_data = nullptr;
// With a sink: the start of a line print(end=...) wrote, until its newline (stdout's, stderr's).
thread_local std::string sink_pending[2];

std::string& pending_of(std::FILE* stream) { return sink_pending[stream == stderr ? 1 : 0]; }
}  // namespace

void set_line_sink(LineSink sink, void* data)
{
    line_sink = sink;
    line_sink_data = data;
}

void write_line(std::FILE* stream, const std::string& line)
{
    if (line_sink != nullptr) {
        std::string& pending = pending_of(stream);
        if (pending.empty())
            line_sink(stream, line, line_sink_data);
        else {
            const std::string whole = pending + line;
            pending.clear();
            line_sink(stream, whole, line_sink_data);
        }
        return;
    }
#if defined(__EMSCRIPTEN__)
    const std::string text = line + "\n";
    snakehead_write_bytes(stream == stderr ? 2 : 1, text.data(), static_cast<int>(text.size()));
#else
    std::fwrite(line.data(), 1, line.size(), stream);
    std::fputc('\n', stream);
#endif
}

void write_text(std::FILE* stream, const std::string& text)
{
    if (line_sink != nullptr) {
        std::string& pending = pending_of(stream);
        pending += text;
        std::size_t start = 0;
        for (std::size_t nl = pending.find('\n'); nl != std::string::npos; nl = pending.find('\n', start)) {
            line_sink(stream, pending.substr(start, nl - start), line_sink_data);
            start = nl + 1;
        }
        pending.erase(0, start);
        return;
    }
#if defined(__EMSCRIPTEN__)
    snakehead_write_bytes(stream == stderr ? 2 : 1, text.data(), static_cast<int>(text.size()));
#else
    std::fwrite(text.data(), 1, text.size(), stream);
#endif
}

}  // namespace snakehead
