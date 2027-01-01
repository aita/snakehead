// snakehead::Int as the word (SNAKEHEAD_BIGINT 1, docs/design/integers.md section 1; task C9a):
// the fast paths and the boundaries of the small range against exact results (the library,
// int_big.cpp, is checked against CPython there), what int_wrap.cpp checks of int = "native" made
// exact, the comparisons with C++ integers and floats that core.cpp checks at compile time with
// int = "native", the conversions (str, format, int(), round, hash) and the trace of a big int held
// in a list. Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <limits>
#include <string>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what);
        ++failures;
    }
}

std::string text(Int v) { return to_text(v); }

constexpr std::int64_t top = std::numeric_limits<std::int64_t>::max();
constexpr std::int64_t low = std::numeric_limits<std::int64_t>::min();
constexpr std::int64_t small_max = bigint::small_max;
constexpr std::int64_t small_min = bigint::small_min;

}  // namespace

int main()
{
    const Int t = top, l = low, one = 1;
    // the edges of the small range: one form per value
    expect(Int(small_max).is_small() && !Int(small_max + 1).is_small(), "2**62 - 1 is small, 2**62 is big");
    expect(Int(small_min).is_small() && !Int(small_min - 1).is_small(), "-2**62 is small, -2**62 - 1 is big");
    expect((Int(small_max) + one).value() == small_max + 1 && (Int(small_max + 1) - one).is_small(), "across the edge and back");
    expect((Int(small_min) - one).value() == small_min - 1 && (-Int(small_min)).value() == -small_min, "the low edge");
    expect(Int(small_max + 1) == Int(small_max) + one, "a big int made two ways is equal");
    // exact where int = "native" wraps (int_wrap.cpp)
    expect(text(t + one) == "9223372036854775808", "top + 1");
    expect(text(l - one) == "-9223372036854775809", "low - 1");
    expect(text(t * Int(2)) == "18446744073709551614", "top * 2");
    expect(text(-l) == "9223372036854775808" && text(abs_int(l)) == "9223372036854775808", "-low, abs(low)");
    expect(text(floordiv(l, Int(-1))) == "9223372036854775808" && (l % Int(-1)) == Int(0), "low // -1, low % -1");
    expect(text(lshift(one, Int(64))) == "18446744073709551616" && text(lshift(Int(-1), Int(100))) == "-1267650600228229401496703205376", "<<");
    expect(rshift(lshift(Int(5), Int(200)), Int(200)) == Int(5) && rshift(Int(-1), Int(1000)) == Int(-1), ">> back");
    expect(text(ipow(Int(2), std::int64_t(100))) == "1267650600228229401496703205376", "2 ** 100");
    expect(text(ipow(Int(3), Int(64))) == "3433683820292512484657849089281", "3 ** 64 (run-time exponent)");
    expect(text(round_int_digits(t, Int(-19))) == "10000000000000000000", "round(top, -19)");
    expect(round_int_digits(Int(-15), Int(-1)) == Int(-20) && round_int_digits(Int(25), Int(-1)) == Int(20), "round(n, -1): a half to even");
    {
        Int acc = t;
        acc += one;
        acc *= Int(3);
        acc -= Int(3) * t;
        expect(acc == Int(3), "augmented forms are exact");
    }
    {
        const auto [q, r] = divmod_int(l, Int(-1));
        expect(text(q) == "9223372036854775808" && r == Int(0), "divmod(low, -1)");
        const Int big = ipow(Int(10), std::int64_t(30));
        const auto [q2, r2] = divmod_int(big + Int(7), Int(-10));
        expect(text(q2) == "-100000000000000000000000000001" && r2 == Int(-3), "divmod of a big int, Python's floor");
    }
    // the bit operations of small words stay small, of big ones exact
    expect((Int(-6) & Int(5)) == Int(0) + Int(0) && (Int(-6) | Int(5)) == Int(-1) && (Int(-6) ^ Int(5)) == Int(-1) - Int(0),
           "& | ^ of negatives");
    expect(~Int(5) == Int(-6) && ~Int(-1) == Int(0) && ~Int(small_max) == Int(small_min), "~");
    expect(text(lshift(one, Int(70)) | one) == "1180591620717411303425" && (lshift(one, Int(70)) & one) == Int(0), "| & of a big int");
    expect(lshift_masked(Int(-1) - lshift(one, Int(80)), Int(13), 0xFFFFFFFF) == Int(std::int64_t{0xFFFFE000}), "a masked shift of a big int");
    // comparisons: against Int, C++ integers and floats (core.cpp's static checks, run here)
    constexpr std::int64_t two53 = std::int64_t(1) << 53;
    expect(!(Int(two53) == two53 + 1) && Int(two53) != two53 + 1 && Int(two53) < two53 + 1, "2**53 against 2**53 + 1");
    expect(Int(top) == top && Int(top) > top - 1 && top - 1 < Int(top), "the int64 limits (big words)");
    expect(Int(low) == low && Int(low) < low + 1 && low <= Int(low), "the int64 limits, low");
    expect(Int(top) < 0x8000000000000000ULL && Int(top) != 0x8000000000000000ULL && Int(top) == 0x7fffffffffffffffULL, "against a u64");
    expect(t + one == 0x8000000000000000ULL && t + one > top, "2**63 equals the u64 2**63");
    expect(Int(-1) < 0xffffffffffffffffULL && !(Int(-1) >= 0ULL) && Int(3) == std::size_t(3), "negative against unsigned");
    expect(lshift(one, Int(100)) > 1e29 && lshift(one, Int(100)) == 1267650600228229401496703205376.0, "a big int against a float, exactly");
    expect(lshift(one, Int(100)) + one != 1267650600228229401496703205376.0, "one more is not the float");
    expect(-lshift(one, Int(2000)) < -1e308 && lshift(one, Int(2000)) < std::numeric_limits<double>::infinity(), "past every finite float");
    expect(cmp_lt(std::uint64_t(5), t + one) && cmp_gt(t + t + Int(2), std::uint64_t(0xffffffffffffffffULL)) && cmp_lt(t + t, std::uint64_t(0xffffffffffffffffULL)), "a u64 against a big int");
    expect(Int(-5) < lshift(one, Int(64)) && -lshift(one, Int(64)) < Int(-5), "small against big, both signs");
    // conversions
    expect(text(Int::of_word(bigint::from_digits("123456789012345678901234567890", 10, true))) == "-123456789012345678901234567890", "str of a big int");
    expect(format_int(lshift(one, Int(64)), "x").text() == "10000000000000000" && format_int(-lshift(one, Int(64)), "#X").text() == "-0X10000000000000000",
           "format: x, #X");
    expect(format_int(t + one, ",").text() == "9,223,372,036,854,775,808" && format_int(t + one, ">25").text() == "      9223372036854775808",
           "format: grouping, width");
    expect(parse_int(str("  -123_456_789_012_345_678_901 ")) == -Int::of_word(bigint::from_digits("123456789012345678901", 10, false)), "int(s) past 64 bits");
    expect(parse_int_base(str("0x1_0000_0000_0000_0000"), Int(0)) == lshift(one, Int(64)), "int(s, 0) past 64 bits");
    expect(text(to_int(1e20)) == "100000000000000000000" && text(to_int(-1e30)) == "-1000000000000000019884624838656", "int(float)");
    expect(text(round_float(1e19)) == "10000000000000000000", "round(float) past 64 bits");
    expect(to_float(lshift(one, Int(64))) == 18446744073709551616.0 && truediv(lshift(one, Int(64)), Int(4)) == 4611686018427387904.0,
           "float(), / of a big int");
    expect(hash_int(lshift(one, Int(61)) - one) == Int(0) && hash_int(lshift(one, Int(61))) == Int(1), "hash: modulo 2**61 - 1");
    expect(hash_key(t + one) == hash_key(lshift(one, Int(63))), "equal big ints, equal keys");
    expect(pow_mod(Int(3), lshift(one, Int(80)), t) == pow_mod(Int(3), lshift(one, Int(80)), Int(top)), "pow with a big exponent");
    expect(!detail::truthy(Int(0)) && detail::truthy(lshift(one, Int(64))), "truthy");
    // a big int in a list is traced: it survives a collection with the list alive
    {
        Handle<list<Int>> keep(list<Int>{});
        keep.get().append(ipow(Int(7), std::int64_t(50)));
        snakehead::collect();
        snakehead::collect();
        expect(text(keep.get()[0]) == text(ipow(Int(7), std::int64_t(50))), "a traced Big survives");
    }
    // a range() loop's bounds past 64 bits (section 8): counted from a base, or a raw counter's cut at the edge
    {
        const Int big = lshift(one, Int(64));
        std::int64_t a = 1, b = 1;
        Int base(0);
        range_bounds(big, big + Int(5), 2, a, b, &base);
        expect(base == big && a == 0 && b == 6, "a range past 64 bits counts from its start");
        bool cut = false;
        range_bounds(Int(0), big, 1, a, b, nullptr, &cut);
        expect(a == 0 && b == INT64_MAX && cut, "a raw counter's stop past 64 bits: cut at the edge, flagged");
        range_bounds(big, Int(0), 1, a, b, nullptr, &cut);
        expect(a == 0 && b == 0, "an empty range past 64 bits runs not at all");
        base = Int(0);
        range_bounds(Int(top) - Int(2), big, 1, a, b, &base);
        expect(base == Int(top) - Int(2) && a == 0 && b == INT64_MAX, "a stop near the edge: counted from a base");
        expect(range_count(Int(top) - Int(4), Int(top), Int(1)) == 4 && range_last(Int(top) - Int(4), Int(top), Int(1)) == Int(top) - Int(1),
               "reversed(range()) near the edge");
    }
    if (failures == 0)
        std::printf("ok\n");
    return failures == 0 ? 0 : 1;
}
