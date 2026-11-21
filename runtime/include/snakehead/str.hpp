// snakehead::str and text output: print(), repr of floats in Python's spelling, f-string
// pieces. Step 0 keeps strings as UTF-8 std::string inside a heap object.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <cstdio>
#include <string>
#include <string_view>
#endif

#include "core.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

struct StrObject : Object {
    static const Descriptor descriptor;
    std::string text;
};

class str {
public:
    str() : o_(nullptr) {}
    str(const char* text);
    str(std::string text);
    str(std::string_view text);   // the host boundary: UTF-8 with a length
    const std::string& text() const;
    std::string_view view() const;

private:
    StrObject* o_;
};

// The text of a value, as print() and f-strings show it.
std::string to_text(const str& s);
std::string to_text(std::int64_t v);
std::string to_text(Int v);
std::string to_text(int v);
std::string to_text(double v);          // repr(): shortest round trip, Python's spelling
std::string to_text(bool v);
std::string to_text(const char* s);

template <class T>
auto to_text(T* object) -> decltype(object->repr_(), std::string())
{
    return object->repr_().text();
}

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
