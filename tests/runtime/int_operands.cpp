// SPDX-License-Identifier: MIT
// Every operator of an int with a std::int64_t (or a long long) for one of its operands gives what it gives with two ints:
// C++ may narrow the operand on its way to an overload that takes an int (Int * int was one, and xs[0] *= 2**40 gave 0).
// int_operands_wrap.cpp is the same with an int of 64 bits.
#include "snakehead/snakehead.hpp"

#include <cstdio>

using snakehead::Int;

namespace {

constexpr std::int64_t values[] = {0, 1, -1, 3, -7, 2147483647, 2147483648, -2147483648, -2147483649, 4294967296, 4294967301, std::int64_t(1) << 40, -(std::int64_t(1) << 40),
                                   (std::int64_t(1) << 53) + 1, (std::int64_t(1) << 62) - 1, std::int64_t(1) << 62, -(std::int64_t(1) << 62), INT64_MAX, INT64_MIN};
int checks = 0, wrong = 0;

void check(const char* what, std::int64_t a, std::int64_t b, Int got, Int want)
{
    ++checks;
    if (got == want)
        return;
    ++wrong;
    std::printf("%s of %lld and %lld: %s, not %s\n", what, static_cast<long long>(a), static_cast<long long>(b), snakehead::to_text(got).c_str(), snakehead::to_text(want).c_str());
}

// f(a, b) with both ints, and with either one a C++ integer, where C++ takes that
template <class F>
void each(const char* what, std::int64_t a, std::int64_t b, F f)
{
    const Int x = a, y = b;
    const Int want = f(x, y);
    const auto with = [&](auto p, auto q) {
        if constexpr (requires { f(p, q); })
            check(what, a, b, Int(f(p, q)), want);
    };
    with(x, b);
    with(a, y);
    with(x, static_cast<long long>(b));
    with(static_cast<long long>(a), y);
}

// (its result in the parameter's requirement, so that `requires` above may ask for it)
#define EACH(what, expression) each(what, a, b, [](auto x, auto y) -> decltype(expression) { return expression; })
#define EACH_TRUTH(what, expression) each(what, a, b, [](auto x, auto y) -> decltype(static_cast<int>(expression)) { return static_cast<int>(expression); })

void pair(std::int64_t a, std::int64_t b)
{
    EACH("+", x + y);
    EACH("-", x - y);
    EACH("*", x * y);
    EACH("&", x & y);
    EACH("|", x | y);
    EACH("^", x ^ y);
    if (b != 0) {
        EACH("%", x % y);
        EACH("mod", snakehead::mod(x, y));
        EACH("floordiv", snakehead::floordiv(x, y));
        EACH("truediv", Int(static_cast<int>(snakehead::truediv(x, y) * 8 > 1)));
    }
    if (b >= 0 && b < 200)
        EACH("<<", snakehead::lshift(x, y));
    if (b >= 0)
        EACH(">>", snakehead::rshift(x, y));
    if (b >= 0 && b < 8)
        EACH("**", snakehead::ipow(x, y));
    EACH_TRUTH("==", x == y);
    EACH_TRUTH("!=", x != y);
    EACH_TRUTH("<", x < y);
    EACH_TRUTH("<=", x <= y);
    EACH_TRUTH(">", x > y);
    EACH_TRUTH(">=", x >= y);
    Int sum = a, difference = a, product = a, given;
    sum += b;
    difference -= b;
    product *= b;
    given = b;
    check("+=", a, b, sum, Int(a) + Int(b));
    check("-=", a, b, difference, Int(a) - Int(b));
    check("*=", a, b, product, Int(a) * Int(b));
    check("=", a, b, given, Int(b));
    check("Bound", a, b, Int(snakehead::Bound(b).value), Int(b));
    check("Any::of_int", a, b, snakehead::Any::of_int(b).int_value(), Int(b));
    check("to_text", a, b, Int(static_cast<int>(snakehead::to_text(b) == snakehead::to_text(Int(b)))), Int(1));
}

}  // namespace

int main()
{
    for (const std::int64_t a : values)
        for (const std::int64_t b : values)
            pair(a, b);
    std::printf("%d checks, %d wrong\n", checks, wrong);
    return wrong != 0;
}
