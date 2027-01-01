// snakehead::Int wraps modulo 2**64, as i64 does, and never raises OverflowError (SPEC.md 3.3,
// 8.1 item 20): + - * and unary minus, abs(), // and % of the most negative int by -1, divmod(),
// << past 64 bits, ** (both forms) and round(n, -k); and the range() helpers that must not wrap
// (range_last across most of the 64-bit span, range_step near the limit). Built and run by
// tests/runtime_test.py with SNAKEHEAD_BIGINT 0 (runtime_test: no-bigint), the build option
// int = "native": with big integers every one of these is exact (int_word.cpp).
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <limits>

using namespace snakehead;

namespace {

constexpr std::int64_t top = std::numeric_limits<std::int64_t>::max();
constexpr std::int64_t low = std::numeric_limits<std::int64_t>::min();

// constant evaluation rejects signed overflow: these compile only because nothing overflows
static_assert((Int(top) + Int(1)).value() == low);
static_assert((Int(low) - Int(1)).value() == top);
static_assert((Int(std::int64_t(1) << 62) * Int(4)).value() == 0);
static_assert((-Int(low)).value() == low);

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what);
        ++failures;
    }
}

}  // namespace

int main()
{
    Int t = top, l = low, one = 1;
    expect((t + one).value() == low, "top + 1 wraps to the most negative int");
    expect((l - one).value() == top, "low - 1 wraps to top");
    expect((t * Int(2)).value() == -2, "top * 2 wraps");
    expect((l * Int(-1)).value() == low, "low * -1 wraps to itself");
    expect((-l).value() == low, "-low wraps to itself");
    Int acc = t;
    acc += one;
    acc -= Int(0);
    acc *= Int(3);
    expect(acc.value() == low, "augmented forms wrap (low * 3 is low)");
    expect(abs_int(l).value() == low, "abs(low) wraps to itself");
    expect(abs_int(Int(-5)).value() == 5, "abs(-5)");
    expect(floordiv(l, Int(-1)).value() == low, "low // -1 is low");
    expect((l % Int(-1)).value() == 0, "low % -1 is 0");
    expect(floordiv(Int(-7), Int(2)).value() == -4 && (Int(-7) % Int(2)).value() == 1, "Python's floor");
    const auto [q, r] = divmod_int(l, Int(-1));
    expect(q.value() == low && r.value() == 0, "divmod(low, -1) is (low, 0)");
    expect(lshift(one, Int(63)).value() == low, "1 << 63 is the most negative int");
    expect(lshift(one, Int(64)).value() == 0 && lshift(Int(-1), Int(200)).value() == 0, "<< 64 or more is 0");
    expect(lshift(Int(3), Int(62)).value() == low + (std::int64_t(1) << 62), "<< keeps the low 64 bits");
    expect(rshift(Int(-1), Int(64)).value() == -1 && rshift(t, Int(64)).value() == 0, ">> 64 leaves the sign");
    expect(ipow(Int(2), std::int64_t(64)).value() == 0, "2 ** 64 is 0");
    expect(ipow(Int(2), Int(63)).value() == low, "2 ** 63 (run-time exponent) is the most negative int");
    expect(ipow(Int(3), std::int64_t(64)).value() == std::int64_t(8733086111712066817), "3 ** 64 wraps");
    expect(round_int_digits(t, Int(-19)).value() == std::int64_t(-8446744073709551616), "round(top, -19) wraps 10**19");
    expect(round_int_digits(Int(-15), Int(-1)).value() == -20 && round_int_digits(Int(25), Int(-1)).value() == 20,
           "round(n, -1): a half to even");
    // reversed(range(low, top)) starts at top - 1, though top - low passes 64 bits
    expect(range_last(l, t, one).value() == top - 1, "range_last over the whole span");
    {
        // the last value of range(top, low, -3): top - 3 * k, k = (top - low - 1) // 3 taken on 64 unsigned bits
        const std::uint64_t k = (static_cast<std::uint64_t>(top) - static_cast<std::uint64_t>(low) - 1) / 3;
        const auto last = static_cast<std::int64_t>(static_cast<std::uint64_t>(top) - 3 * k);
        expect(range_last(t, l, Int(-3)).value() == last && last > low && last - low <= 3, "range_last of a negative step over the whole span");
    }
    expect(range_count(Int(5), Int(5), Int(2)) == 0 && range_last(Int(5), Int(5), Int(2)).value() == 3, "an empty range runs not at all (its first value is the loop's stop, start - step)");
    // range(top - 5, top, 4) gives top - 5, top - 1 and stops: the step must not wrap
    std::int64_t steps = 0, i = top - 5;
    for (; i < top; i = range_step(i, 4, Int(top)))
        ++steps;
    expect(steps == 2 && i == top, "range_step stops at the stop near the limit");
    steps = 0;
    for (i = low + 5; i > low; i = range_step(i, -4, Int(low)))
        ++steps;
    expect(steps == 2 && i == low, "range_step with a negative step stops near the limit");
    steps = 0;
    for (i = 0; i < 10; i = range_step(i, 3, Int(10)))
        ++steps;
    expect(steps == 4, "range_step: range(0, 10, 3) gives four values");
    if (failures == 0)
        std::printf("ok\n");
    return failures == 0 ? 0 : 1;
}
