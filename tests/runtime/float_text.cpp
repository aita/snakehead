// The runtime's own float text (runtime/src/float_text.hpp, a microcontroller's build) against
// std::to_chars, byte for byte: the shortest digits, and precisions in scientific and fixed form,
// of edge cases, every power of two and of ten with its neighbours, and random values. Built and
// run by tests/runtime_test.py; exits 0 when every text is the same.
#include "../../runtime/src/float_text.hpp"

#include <algorithm>
#include <bit>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <random>

namespace {

long texts = 0, failures = 0;

using form = std::chars_format;

void compare(const char* got, const char* end, const char* want, std::to_chars_result r, const char* what, int precision, double v)
{
    ++texts;
    const auto n = end - got, m = r.ptr - want;
    if (n == m && std::memcmp(got, want, static_cast<std::size_t>(n)) == 0)
        return;
    if (failures++ < 10)
        std::printf("FAIL %s %d of %a: %.*s, not %.*s\n", what, precision, v, static_cast<int>(std::min<std::ptrdiff_t>(n, 80)), got,
                    static_cast<int>(std::min<std::ptrdiff_t>(m, 80)), want);
}

void check(double v, bool long_ones = false)
{
    static char a[1500], b[1500];
    compare(a, snakehead::small_float::scientific(a, v, -1), b, std::to_chars(b, b + sizeof b, v, form::scientific), "shortest", 0, v);
    const auto both = [&](int p) {
        compare(a, snakehead::small_float::scientific(a, v, p), b, std::to_chars(b, b + sizeof b, v, form::scientific, p), "scientific", p, v);
        compare(a, snakehead::small_float::fixed(a, v, p), b, std::to_chars(b, b + sizeof b, v, form::fixed, p), "fixed", p, v);
    };
    for (int p : {0, 1, 2, 3, 6, 15, 16, 17, 20, 40})
        both(p);
    if (long_ones)
        both(1074);
}

}  // namespace

int main()
{
    for (double v : {0.0, 0.1, 0.5, 1.5, 2.5, 0.05, 0.25, 9.5, 99.5, 999.5, 0.95, 9.995, 4.35, 1e22, 1e23, 9.999999999999999e22,
                     5e-324, 2.2250738585072014e-308, 1.7976931348623157e308, 123456789012345680.0}) {
        check(v, true);
        check(-v);
    }
    for (int e = -1074; e < 1024; e++) {
        const double v = std::ldexp(1.0, e);
        check(v, e % 64 == 0);
        check(std::nextafter(v, 0.0));
        check(std::nextafter(v, std::numeric_limits<double>::infinity()));
    }
    for (int e = -323; e < 309; e++) {
        char text[8];
        std::snprintf(text, sizeof text, "1e%d", e);
        check(std::strtod(text, nullptr));
    }
    std::mt19937_64 random(20);
    for (int i = 0; i < 20000; i++) {
        const double any = std::bit_cast<double>(random());
        if (std::isfinite(any))
            check(any, i % 200 == 0);
        check(static_cast<double>(static_cast<std::int64_t>(random() % 2000001) - 1000000) / 1000);
        check(static_cast<double>(random() % 100000) / 8);   // (halves at the last digit kept)
        check(static_cast<double>(random() >> 11) * 0x1p-53);
    }
    std::printf("float_text: %ld texts, %ld differ\n", texts, failures);
    return failures == 0 ? 0 : 1;
}
