"""The line a traceback names for an operation that fails on a later line of its statement: the operation's."""

import traceback


def fails(k: int, big: int, zero: int, xs: list[int], s: str) -> None:
    if k == 0:
        print("a" + s +
              str(big) +
              s)
    elif k == 1:
        print("a", s,
              repr([big]),
              s)
    elif k == 2:
        print(s, 1.0 +
              float(big))
    elif k == 3:
        print(s,
              big / 3)
    elif k == 4:
        print(s,
              1.0 / zero)
    elif k == 5:
        print(s, len(xs) +
              xs[7] +
              len(s))
    elif k == 6:
        print(s,
              1 << (zero - 1))
    elif k == 7:
        print(s,
              big // zero,
              len(s))
    elif k == 8:
        print(s,
              big % zero)
    elif k == 9:
        print(s, [
            0.0 ** (zero - 1),
            1.0,
        ])


for k in range(10):
    try:
        fails(k, 10**5000, 0, [1], "s")
    except (ArithmeticError, ValueError, LookupError) as e:
        print(k, type(e).__name__, traceback.extract_tb(e.__traceback__)[1].lineno)
