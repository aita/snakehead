// SPDX-License-Identifier: MIT
// The core's texts of numbers (snakehead/core/number.hpp) against the C++ library's: the shortest digits,
// so many digits, and a text's double, of random bits, of every power of two and of ten and their
// neighbours, and of texts at and beside the middle of two doubles.
#include "snakehead/core/number.hpp"

#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>

namespace {

int checked = 0, failures = 0;
std::mt19937_64 rng(20261223);

void expect(bool ok, const char* what, double v, const std::string& got)
{
    ++checked;
    if (!ok && ++failures <= 20)
        std::printf("FAIL: %s of %a: %.80s\n", what, v, got.c_str());
}

double from_bits(std::uint64_t b)
{
    double v;
    std::memcpy(&v, &b, sizeof v);
    return v;
}
bool same(double a, double b) { return std::memcmp(&a, &b, sizeof a) == 0; }

std::string library(double v, char type, int precision)
{
    static char out[2000];
    return std::string(out, std::to_chars(out, out + sizeof out, v, type == 'f' ? std::chars_format::fixed : std::chars_format::scientific,
                                          precision).ptr);
}

// The digits of a text and its exponent, without the point and the zeros at both ends
std::string plain(std::string_view t)
{
    std::string digits;
    long point = 0;
    bool pointed = false;
    std::size_t i = 0;
    for (; i < t.size() && t[i] != 'e'; ++i) {
        if (t[i] == '.') {
            pointed = true;
            continue;
        }
        if (digits.empty() && t[i] == '0') {
            point -= pointed ? 1 : 0;
            continue;
        }
        digits += t[i];
        point += pointed ? 0 : 1;
    }
    if (i < t.size())
        point += std::atol(std::string(t.substr(i + 1)).c_str());
    while (!digits.empty() && digits.back() == '0')
        digits.pop_back();
    return digits + "e" + std::to_string(point);
}

void value(double v, int forms)
{
    static char out[2000];
    std::size_t n = snk_float_repr(out, v);
    const std::string repr(out, n);
    char shortest[64];
    const auto end = std::to_chars(shortest, shortest + sizeof shortest, v, std::chars_format::scientific).ptr;
    expect(n <= snk_float_repr_max && plain(repr) == plain(std::string_view(shortest, static_cast<std::size_t>(end - shortest))), "repr", v, repr);
    const snk_parsed_float back = snk_text_parse_float(out, n);
    expect(back.status == SNK_OK && same(back.value, v), "repr read back", v, repr);
    for (int i = 0; i < forms; ++i) {
        const char type = rng() % 2 == 0 ? 'e' : 'f';
        const int precision = static_cast<int>(rng() % (i % 4 == 0 ? 1100 : 22));
        const snk_float_form form = {type, false, precision};
        const std::size_t room = snk_float_text_room(v, form);
        n = snk_float_text(out, v, form);
        expect(n <= room && std::string_view(out, n) == library(v, type, precision), type == 'e' ? "%e" : "%f", v, std::string(out, n));
    }
}

void text(const std::string& t)
{
    const snk_parsed_float got = snk_text_parse_float(t.data(), t.size());
    expect(got.status == SNK_OK && same(got.value, std::strtod(t.c_str(), nullptr)), "float()", got.value, t);
}

// The middle of v and the next double, and a little to both sides of it
void middle(double v)
{
    int e = 0;
    const double m = std::frexp(v, &e);
    // v + ulp / 2, printed exactly: its digits are those of 2 * m + 1 units, which a double holds in two parts
    const int unit = (e > -1021 ? e : -1021) - 53;
    const auto units = static_cast<std::uint64_t>(std::ldexp(m, e - unit)) * 2 + 1;
    std::string digits = std::to_string(units);
    // times 2 ** (unit - 1), one step at a time
    long point = static_cast<long>(digits.size());
    for (int k = unit - 1; k > 0; --k) {
        int carry = 0;
        for (std::size_t i = digits.size(); i-- > 0;) {
            const int d = (digits[i] - '0') * 2 + carry;
            digits[i] = static_cast<char>('0' + d % 10);
            carry = d / 10;
        }
        if (carry != 0) {
            digits.insert(digits.begin(), '1');
            ++point;
        }
    }
    for (int k = unit - 1; k < 0; ++k) {
        int rest = 0;
        digits += '0';
        for (char& c : digits) {
            const int d = rest * 10 + (c - '0');
            c = static_cast<char>('0' + d / 2);
            rest = d % 2;
        }
    }
    const std::string exponent = "e" + std::to_string(point);
    text("0." + digits + exponent);
    text("0." + digits + std::string(900, '0') + "1" + exponent);
    while (digits.back() == '0')
        digits.pop_back();
    digits.back() = static_cast<char>(digits.back() - 1);
    text("0." + digits + "99" + exponent);
}

}  // namespace

int main()
{
    for (std::uint64_t e = 0; e < 2047; ++e)
        for (const std::uint64_t m : {std::uint64_t{0}, std::uint64_t{1}, (std::uint64_t{1} << 52) - 1})
            if ((e | m) != 0)
                value(from_bits(e << 52 | m), 1);
    for (int k = -323; k <= 308; ++k) {
        const double v = std::strtod(("1e" + std::to_string(k)).c_str(), nullptr);
        value(v, 2);
        value(std::nextafter(v, 1e308), 2);
        text("1e" + std::to_string(k));
    }
    for (int i = 0; i < 40000; ++i) {
        const std::uint64_t bits = rng() >> 1;
        if (bits >> 52 != 2047 && bits != 0)
            value(from_bits(bits), i % 8 == 0 ? 4 : 1);
        value(static_cast<double>(rng() % 100000000 + 1) / 1000, 2);
        std::string t = std::to_string(rng()) + "." + std::to_string(rng());
        t.resize(1 + rng() % t.size());
        text(t + "e" + std::to_string(static_cast<int>(rng() % 700) - 350));
    }
    for (int i = 0; i < 300; ++i)
        middle(from_bits(rng() % (std::uint64_t{2046} << 52)));
    for (int i = 0; i < 300; ++i)   // near 1, where a middle has few digits
        middle(1.0 + static_cast<double>(rng() % 4096) / 4096);
    middle(5e-324);
    middle(1.7976931348623157e308);
    std::printf("number texts: %d of %d checks failed\n", failures, checked);
    return failures == 0 ? 0 : 1;
}
