# The texts of floats and back: repr(), format() and round() of values that are hard to round, and
# float() of long texts and of the middles between two doubles. CPython writes the same.


def show(x: float) -> None:
    print(repr(x), f"{x:.2f}", f"{x:.0f}", f"{x:.3e}", f"{x:g}", f"{x:.17g}", f"{x:.4}", f"{x:,.1f}", f"{x:#.0f}", f"{x:.1%}")


def edges() -> None:
    for x in [0.0, 0.1, 0.5, 1.5, 2.5, 0.125, 0.375, 9.995, 99.5, 999.5, 0.05, 1e15, 1e16, 1e17, 123456789012345680.0, 1e22, 1e23,
              0.0001, 0.00001, 5e-324, 1e-323, 2.2250738585072014e-308, 2.225073858507201e-308, 1.7976931348623157e308,
              9007199254740991.0, 9007199254740992.0, 9007199254740994.0, 4503599627370497.5, 0.3, 2.0 / 3.0]:
        show(x)
        show(-x)


def powers() -> None:
    x = 1.0
    y = 1.0
    for i in range(330):
        print(repr(x), repr(y), f"{x:.12e}", f"{y:.5g}", f"{y:.3f}")
        x *= 10.0
        y /= 10.0
    x = 1.0
    y = 1.0
    for i in range(1080):
        print(repr(x), repr(y), f"{y:.0e}")
        x *= 2.0
        y /= 2.0


def some() -> None:
    state = 20261223
    for i in range(3000):
        high = state = (state * 1103515245 + 12345) % 2147483648
        state = (state * 1103515245 + 12345) % 2147483648
        m = float(high * 4194304 + state // 512)
        state = (state * 1103515245 + 12345) % 2147483648
        x = m * 2.0 ** (state // 1024 % 1900 - 1000)
        places = i % 23
        print(repr(x), f"{x:.{places}e}", f"{x:.{places}g}", float(repr(x)) == x)
        c = float(high % 100000000) / 1000.0
        print(repr(c), f"{c:.{places}f}", f"{c:>+24,.2f}|", repr(round(c, 2)), repr(round(c, places - 6)))


def long_ones() -> None:
    print(f"{0.1:.60f}")
    print(f"{5e-324:.1080f}")
    print(f"{5e-324:.800e}")
    print(f"{1.7976931348623157e308:.3f}")
    print(f"{1.7976931348623157e308:,.0f}")
    print(f"{1e300:.400g}")
    print(f"{0.5:020_.3f}", f"{1234.5:012,.2f}", f"{1234.5:*^20.1f}", f"{-0.0001:z.2f}", f"{12345.678:<15.1e}|")


def texts() -> None:
    middle = "9007199254740993"
    for t in [middle, middle + ".0", middle + "." + "0" * 400 + "1", "9007199254740992." + "9" * 800, "9007199254740995",
              "2.4703282292062327e-324", "2.4703282292062328e-324", "1.7976931348623158e308", "1.7976931348623159e308", "1e400", "1e-400",
              "0" * 500 + "1.5", "1" + "0" * 400 + "e-400", "0." + "0" * 400 + "1e401", "1_000.5e1_0", " -Infinity ", "+nan", "1e99999999999999999999",
              "0e99999999999999999999", "123456789012345678901234567890", ".5", "5.", "1.e3"]:
        print(repr(float(t)))
    for t in ["", ".", "e5", "1e", "1e+", "_1", "1_", "1__0", "1_.5", "1._5", "1e_5", "1e5_", "--1", "1 2", "infinit", "0x10"]:
        try:
            print(float(t))
        except ValueError as e:
            print(e)


def rounds() -> None:
    for x in [2.675, 2.665, 1.005, 0.5, 1.5, 2.5, 0.125, 1234.5, 15.0, 25.0, 5e-324, 1.7976931348623157e308, 1e16 + 2.0]:
        print([repr(round(x, n)) for n in [-309, -2, -1, 0, 1, 2, 3, 10, 22, 323, 324]])
        print(round(-x, 1), round(x, -1))


edges()
powers()
some()
long_ones()
texts()
rounds()
