// Snakehead runtime, text: snakehead::str, float repr in Python's spelling, print.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/str.hpp"
#endif

namespace snakehead {

const Descriptor StrObject::descriptor{"str", nullptr, sizeof(StrObject)};

str::str(const char* text) : o_(make<StrObject>())
{
    o_->text = text;
}

str::str(std::string text) : o_(make<StrObject>())
{
    o_->text = std::move(text);
}

str::str(std::string_view text) : o_(make<StrObject>())
{
    o_->text.assign(text.data(), text.size());
}

std::string_view str::view() const
{
    return text();
}

const std::string& str::text() const
{
    static const std::string empty;
    return o_ != nullptr ? o_->text : empty;
}

std::string to_text(const str& s) { return s.text(); }
std::string to_text(const char* s) { return s; }
std::string to_text(bool v) { return v ? "True" : "False"; }
std::string to_text(int v) { return to_text(static_cast<std::int64_t>(v)); }
std::string to_text(Int v) { return to_text(v.value()); }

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

void write_line(std::FILE* stream, const std::string& line)
{
    std::fwrite(line.data(), 1, line.size(), stream);
    std::fputc('\n', stream);
}

}  // namespace snakehead
