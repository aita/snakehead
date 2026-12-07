# expect: wrapped: 0 -9223372036854775808 9223372036854775807 -9223372036854775808 -9223372036854775808 0 -9223372036854775808 0 -1 0 8733086111712066817 8733086111712066817 0 -9223372036854775808 0 2 -8446744073709551616 1505813374405535736 1419307541377510912 -9223372036854775806 120
"""Int arithmetic wraps modulo 2**64, as i64's does, and never raises OverflowError (SPEC.md 3.3,
8.1 item 20): + - * and their augmented forms, unary minus, abs(), // and % of the most negative
int by -1, divmod(), <<, ** (constant and run-time exponents), sum(), math.factorial() and
round(n, -k). The values come at run time (from argv), so nothing is folded. CPython gives the
larger ints, so the line is printed on stderr and the program stops with exit status 1 (the
expect form); a negative shift count is still CPython's ValueError."""
import math
import sys


def main() -> None:
    one = len(sys.argv)                 # 1
    top = (1 << 62) * one - 1 + (1 << 62) * one   # 2**63 - 1, built without wrapping
    low = -top - one                    # -2**63
    big = one << 62
    acc = top
    acc += one                          # wraps to -2**63
    e = 64 * one
    xs = [top, one]
    shift = 64 * one
    q, r = divmod(low, -one)
    values = [
        big * 4,                        # 0
        top + one,                      # -2**63
        low - one,                      # 2**63 - 1
        -low,                           # -2**63
        abs(low),                       # -2**63
        low % -one,                     # 0
        low // -one,                    # -2**63
        one << shift,                   # 0
        -one >> shift,                  # -1
        (2 * one) ** e,                 # 0
        (3 * one) ** 64,                # 3**64 modulo 2**64, a signed value
        (3 * one) ** e,                 # the same, its exponent known only when it runs
        q - low + r,                    # 0: divmod(-2**63, -1) is (-2**63, 0)
        acc,                            # -2**63
        sum(xs) - low,                  # 0: sum([2**63 - 1, 1]) wraps to -2**63
        math.factorial(21 * one) - math.factorial(21 * one) + 2 * one,   # 2
        round(top, -19 * one),          # 10**19 modulo 2**64, a signed value
        math.comb(70 * one, 35),        # CPython's value modulo 2**64 (no division of a wrapped product)
        math.comb(10**9 * one, 3),
        math.lcm(top, top - one),       # likewise, the sign right
        math.comb(10 * one, 3),         # 120: small values are CPython's
    ]
    print("wrapped:", " ".join([str(v) for v in values]), file=sys.stderr)
    try:
        print(one << -one)
    except ValueError as err:
        print("negative shift count:", err)
    sys.exit(1)


if __name__ == "__main__":
    main()
