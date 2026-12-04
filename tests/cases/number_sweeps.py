"""Sweeps of the number operations around 2**53 and the 64-bit limits, printed so that CPython's
answers are the oracle: int / int is the exact quotient rounded (every pair of a list of
integers and divisors, a zero divisor checked first, as a fault cannot be caught), float / float with infinities, NaN and
signed zeros, and an int against a float (the float itself, about an ulp either side, half a unit away,
infinities, NaN) in all twelve comparisons."""
TOP = 9223372036854775807   # 2**63 - 1: 2**63 itself does not fit an int
BOTTOM = -TOP - 1
INTS = [0, 1, -1, 2, 3, -3, 7, 2**53, 2**53 + 1, -(2**53) - 1, 2**53 + 3, 2**62, TOP, BOTTOM,
        -TOP, 9007199254740993, 3 * 2**54 + 1, 123456789012345678, -987654321098765432,
        72057594037927935, -72057594037927937, 4611686018427387905, 999999999999999999]
DIVISORS = [1, -1, 2, 3, 7, -10, 0, 2**53 + 1, TOP, BOTTOM, 10**17 + 3, 6700417, -123456789]
INF = float("inf")
NAN = float("nan")
FLOATS = [0.0, -0.0, 1.5, -2.5, 1e300, -1e-300, INF, -INF, NAN, 3.0]


def quotient(a: int, b: int) -> None:
    if b == 0:   # a fault in Snakehead, not an exception to catch: the divisor is checked
        print(a, b, "ZeroDivisionError")
    else:
        print(a, b, a / b)


def float_quotient(x: float, y: float) -> None:
    if y == 0.0:
        print(x, y, "ZeroDivisionError")
    else:
        print(x, y, x / y)


def compare(a: int, x: float) -> None:
    print(a, x, a == x, a != x, a < x, a <= x, a > x, a >= x, x == a, x != a, x < a, x <= a, x > a, x >= a)


def main() -> None:
    for a in INTS:
        for b in DIVISORS:
            quotient(a, b)
    for x in FLOATS:
        for y in FLOATS:
            float_quotient(x, y)
    for a in INTS:
        f = float(a)
        for x in [f, f * (1.0 + 2.0**-52), f * (1.0 - 2.0**-53), f + 0.5,
                  INF, -INF, NAN, 2.0**63, -(2.0**63), 0.0, -0.0]:
            compare(a, x)


if __name__ == "__main__":
    main()
