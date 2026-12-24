"""math from snakehead's standard modules (stdlib/math.py, libm through the runtime), against
CPython's. The values printed are ones libm rounds alike on every platform the tests run on
(exact results, or ones far from a rounding boundary); math's errors are in tests/expect/stdlib."""

import math
from math import ceil, comb, floor, fsum, gcd, hypot, inf, isclose, isqrt, nan, perm, sqrt


def show(x: float) -> str:
    return f"{x:.12g}"


def powers() -> None:
    print(sqrt(16.0), math.sqrt(2), math.sqrt(-0.0), math.sqrt(inf), show(math.cbrt(27.0)), show(math.cbrt(-8.0)))
    print(math.exp(0.0), show(math.exp(1.0)), math.exp(-1000.0), math.exp2(10.0), math.exp2(-1.0), show(math.expm1(1e-10)))
    print(math.log(1.0), show(math.log(10.0)), math.log(8.0, 2.0), show(math.log(100, 10)), math.log(inf))
    print(math.log2(1024.0), math.log10(1000.0), math.log10(1e-5), show(math.log1p(1e-10)), math.log2(3) > 1.5)
    print(math.pow(2.0, 10.0), math.pow(2, -1), math.pow(-2.0, 3.0), math.pow(0.0, 0.0), math.pow(1.0, nan))
    print(math.pow(nan, 0.0), math.pow(inf, -1.0), math.pow(-inf, 3.0), math.pow(0.5, -inf), math.pow(2.0, -inf))
    print(math.isnan(math.log(nan)), math.isnan(math.pow(nan, 1.0)))


def trigonometry() -> None:
    print(math.sin(0.0), math.cos(0.0), math.tan(0.0), show(math.sin(math.pi / 6)), show(math.cos(math.pi / 3)))
    print(math.asin(1.0) == math.pi / 2, math.acos(1.0), math.atan(0.0), math.atan(inf) == math.pi / 2)
    print(math.atan2(0.0, -1.0) == math.pi, math.atan2(-0.0, 1.0), math.atan2(1.0, 0.0) == math.pi / 2, math.atan2(0.0, 0.0))
    print(math.sinh(0.0), math.cosh(0.0), math.tanh(inf), math.tanh(-inf), math.asinh(0.0), math.acosh(1.0), math.atanh(0.0))
    print(math.degrees(math.pi), math.radians(180.0) == math.pi, math.degrees(1), math.radians(90))
    print(hypot(3.0, 4.0), hypot(), hypot(-5.0), hypot(1, 2, 2), hypot(inf, nan), math.isnan(hypot(nan, 1.0)))
    print(hypot(3e300, 4e300), hypot(3e-320, 4e-320), math.dist([0.0, 0.0], [3.0, 4.0]), math.dist([1.0, 1.0, 1.0], [2.0, 3.0, 3.0]))
    # two and three coordinates: the runtime's own call, CPython's sum to the bit
    for x, y, z in [(1.0, 1.0, 1.0), (0.1, 0.2, 0.3), (-7.3, 1e-9, 2e5), (1e308, 1e308, 0.0), (5e-324, 5e-324, 0.0)]:
        print(repr(hypot(x, y)), repr(math.hypot(x, y, z)), repr(hypot(y, z)))
    print(hypot(3, 4), hypot(inf, nan), math.hypot(nan, inf, 1.0), hypot(True, 2, 2))


def special() -> None:
    print(math.erf(0.0), math.erfc(0.0), math.erf(inf), math.erfc(-inf), math.isnan(math.erf(nan)))
    print(math.gamma(1.0), math.gamma(5.0), show(math.gamma(0.5)), math.gamma(inf))
    print(math.lgamma(1.0), math.lgamma(2.0), math.lgamma(inf), math.lgamma(-inf), show(math.lgamma(10.0)))


def parts() -> None:
    print(floor(2.5), floor(-2.5), floor(7), ceil(2.5), ceil(-2.5), ceil(-7), math.trunc(-2.7), math.trunc(9))
    print(floor(-0.0), ceil(1e15 + 0.5), floor(2**53), math.trunc(-0.5))
    print(math.fabs(-3), math.fabs(-0.0), math.copysign(3.0, -0.0), math.copysign(-1, 2), math.copysign(1.0, nan))
    print(math.fmod(7.0, 3.0), math.fmod(-7.0, 3.0), math.fmod(5.0, inf), math.fmod(-0.0, 1.0))
    print(math.remainder(7.0, 2.0), math.remainder(5.0, 2.0), math.remainder(-7.0, 3.0))
    print(math.ldexp(0.75, 4), math.ldexp(1.0, -1075), math.ldexp(-0.0, 5), math.ldexp(inf, -5), math.ldexp(1.0, -100000))
    print(math.frexp(8.0), math.frexp(-0.1), math.frexp(0.0), math.frexp(inf), math.frexp(-inf))
    print(math.modf(2.5), math.modf(-2.5), math.modf(inf), math.modf(-inf), math.modf(-0.0))
    print(math.nextafter(1.0, 2.0), math.nextafter(1.0, 0.0), math.nextafter(0.0, -1.0), math.nextafter(2.0, 2.0))
    print(math.nextafter(1.0, 2.0, steps=3), math.nextafter(1.0, 2.0, steps=0), math.nextafter(0.0, 1.0, steps=2))
    print(math.nextafter(-5e-324, 1.0, steps=3), math.nextafter(1.0, 1.0000000000000004, steps=10))
    print(math.ulp(1.0), math.ulp(-2.0), math.ulp(0.0), math.ulp(inf), math.ulp(1.7976931348623157e308))
    print(math.isnan(nan), math.isnan(1.0), math.isinf(-inf), math.isinf(1e308), math.isfinite(0.0), math.isfinite(nan))
    print(isclose(1.0, 1.0 + 1e-10), isclose(1.0, 1.1), isclose(1e-12, 0.0), isclose(1e-12, 0.0, abs_tol=1e-9))
    print(isclose(inf, inf), isclose(inf, 1e308), isclose(nan, nan), isclose(100.0, 105.0, rel_tol=0.05))


def sums() -> None:
    empty: list[float] = []
    print(fsum([0.1] * 10), sum([0.1] * 10, 0.0), fsum([1e100, 1.0, -1e100, 1e-100, 1e50, -1.0, -1e50]))
    print(fsum(empty), fsum([]), fsum([inf, 1.0]), fsum([-inf, -inf]), math.isnan(fsum([nan, 1.0])), fsum([0.5, 0.25]))
    print(fsum([1.0, 1e-16, 1e-16]), fsum([2.0**53, 1.0, 2.0**-100]), fsum([x * 0.1 for x in [1.0, 2.0, 3.0]]))
    print(fsum([1.7e308, -1.7e308, 1.0]), fsum([1.0, -1.0, 1e-300]))


def integers() -> None:
    print(math.factorial(0), math.factorial(1), math.factorial(10), math.factorial(20))
    print(gcd(), gcd(12), gcd(-12, 18), gcd(0, 0), gcd(12, 18, 27), gcd(7, 0))
    print(math.lcm(), math.lcm(4, 6), math.lcm(-4, 6), math.lcm(3, 0, 5), math.lcm(2, 3, 4))
    print([isqrt(n) for n in [0, 1, 3, 4, 15, 16, 17, 99, 10**12, 10**12 - 1]], isqrt(2**62), isqrt(9223372036854775807))
    print(comb(5, 2), comb(10, 0), comb(10, 10), comb(3, 5), comb(60, 30), comb(66, 33))
    print(perm(5), perm(5, 2), perm(5, 0), perm(3, 5), perm(20, 20))


def arguments() -> None:
    # a fixed tuple for an Iterable[float], a bool for an int or a float, as CPython takes them
    print(math.dist((0.0, 1.0), (5.0, 1.0)), math.fsum((1.0, 2.0)), math.fsum((1, 2.5)))
    # what CPython's C code converts: ints and bools in a list literal or in a list, bool for an int
    ints = [1, 2, 3]
    flags = [True, False, True]
    print(math.dist([1, 2], [4, 6]), math.fsum([1, 2.5]), math.fsum([True, False]), math.fsum([True, 2, 0.5]))
    print(math.fsum(ints), math.fsum(flags), math.fsum([]), math.nextafter(1, 2, steps=True))
    p = (3.0, 4.0)
    print(math.dist(p, (0.0, 0.0)), math.fsum(p))
    print(math.floor(True), math.ceil(False), math.trunc(True), math.sqrt(True), math.factorial(True))
    # 64-bit edges: no temporary past 64 bits where the result fits
    big = 9223372036854775807
    print(perm(big, 1), perm(big, 0), comb(big, 1), comb(big, big - 1))
    print(gcd(-big - 1, 6), gcd(-4, -6), gcd(-big - 1, -1), gcd(0, -5), math.lcm(-big - 1, 0))


def values() -> None:
    print(math.pi, math.e, math.tau, math.inf, -math.inf, math.nan, inf > 1e308)
    f = math.sqrt
    print(f(25.0), list(map(math.fabs, [1.5, -2.5])), sorted([3.7, -1.2], key=math.fabs))


def main() -> None:
    powers()
    trigonometry()
    special()
    parts()
    sums()
    integers()
    arguments()
    values()


if __name__ == "__main__":
    main()
