// snakehead::i128 (docs/design/integers.md section 3; task C9b) in the form MSVC gets, the
// struct of two words (SNAKEHEAD_I128_STRUCT forces it here), against clang's __int128: sums,
// differences and products of 64-bit values, which is what the compiler computes on it, and
// Int::from_i128 of each result against the decimal text of the native value. Also
// snakehead::proven (-X assert-ranges) where the range holds. Built and run by
// tests/runtime_test.py; exits 0 when every check holds.
#define SNAKEHEAD_I128_STRUCT 1
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <limits>
#include <string>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what, std::int64_t a, std::int64_t b)
{
    if (!ok) {
        std::printf("FAIL %s of %lld and %lld\n", what, static_cast<long long>(a), static_cast<long long>(b));
        ++failures;
    }
}

#if SNAKEHEAD_BIGINT && defined(__SIZEOF_INT128__)
using native = __int128;

std::string decimal(native v)
{
    if (v == 0)
        return "0";
    const bool negative = v < 0;
    unsigned __int128 u = negative ? 0 - static_cast<unsigned __int128>(v) : static_cast<unsigned __int128>(v);
    std::string out;
    while (u != 0) {
        out.insert(out.begin(), static_cast<char>('0' + static_cast<int>(u % 10)));
        u /= 10;
    }
    return negative ? "-" + out : out;
}

bool same(i128 s, native n)
{
    return i128_lo(s) == static_cast<std::uint64_t>(n) && i128_hi(s) == static_cast<std::int64_t>(n >> 64);
}

void check(std::int64_t a, std::int64_t b)
{
    const native na = a, nb = b;
    expect(same(i128(a) + b, na + nb), "+", a, b);
    expect(same(i128(a) - b, na - nb), "-", a, b);
    expect(same(i128(a) * b, na * nb), "*", a, b);
    expect(same(-i128(a), -na), "unary -", a, b);
    expect(to_text(Int::from_i128(i128(a) * b)) == decimal(na * nb), "Int::from_i128 of *", a, b);
    expect(to_text(Int::from_i128(i128(a) + b)) == decimal(na + nb), "Int::from_i128 of +", a, b);
    expect(to_text(Int::from_i128(i128(a) - b)) == decimal(na - nb), "Int::from_i128 of -", a, b);
}
#endif

}  // namespace

int main()
{
#if SNAKEHEAD_BIGINT && defined(__SIZEOF_INT128__)
    constexpr std::int64_t top = std::numeric_limits<std::int64_t>::max();
    constexpr std::int64_t low = std::numeric_limits<std::int64_t>::min();
    const std::int64_t edges[] = {0, 1, -1, 2, -2, 3, 7, 1000003, -999983, std::int64_t{1} << 31, -(std::int64_t{1} << 31),
                                  (std::int64_t{1} << 32) - 1, std::int64_t{1} << 32, bigint::small_max, bigint::small_min,
                                  bigint::small_max + 1, bigint::small_min - 1, top, low, top - 1, low + 1,
                                  0x123456789abcdefLL, -0x0fedcba987654321LL};
    for (std::int64_t a : edges)
        for (std::int64_t b : edges)
            check(a, b);
    // a fixed pseudo-random sequence (xorshift64)
    std::uint64_t x = 0x9E3779B97F4A7C15ULL;
    const auto next = [&x]() {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        return static_cast<std::int64_t>(x);
    };
    for (int i = 0; i < 20000; ++i) {
        const std::int64_t a = next(), b = next() >> (i % 64);
        check(a, b);
    }
    // -X assert-ranges: a range that holds gives the value back
    expect(proven(Int(5) * Int(7), 0, 100, 1) == 35, "proven", 5, 7);
    expect(proven(Int(-3), -3, -3, 1) == -3, "proven at the edge", -3, -3);
#endif
    if (failures != 0) {
        std::printf("%d failures\n", failures);
        return 1;
    }
    std::printf("int_i128: ok\n");
    return 0;
}
