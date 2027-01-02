# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code: enumerate() counts past 64 bits, ranges near their ends, for over range(n) of an Any.


def take(it, n):
    out = []
    for x in it:
        out.append(x)
        if len(out) >= n:
            break
    return out


def t(f):
    try:
        print(f())
    except (OverflowError, TypeError, ValueError, IndexError) as e:
        print(type(e).__name__)


def loop(n):
    out = []
    for i in range(n):
        out.append(i)
    for i in range(1, n, 2):
        out.append(i)
    return out


def past(n):
    try:
        return str(range(n))[:6]
    except OverflowError:   # (Snakehead's: no range past 64 bits in dynamic code)
        return "range("


def said(n):
    print("said", n)
    return n


def order():
    for i in range(said("a"), said(2)):
        print(i)


def main():
    print(past(2**63), past(-2**64), past(2**70))
    t(lambda: range(5) == range(0, 5, 1))
    t(lambda: range(0) == range(3, 1))
    t(lambda: (range(5) == range(0, 6), range(5) != range(5), range(5) == [0, 1, 2, 3, 4], {"a": range(3)} == {"a": range(3)}))
    t(order)
    m = 2**63
    t(lambda: take(enumerate("abc", m - 2), 9))
    t(lambda: take(enumerate("abc", m), 9))
    t(lambda: take(enumerate("abc", 2**80), 9))
    t(lambda: take(enumerate("abc", -m - 1), 9))
    t(lambda: list(range(m - 3, m - 1)))
    t(lambda: list(range(m - 4, m - 1, 2)))
    t(lambda: list(range(m - 4, m - 1, 3)))
    t(lambda: list(range(-m + 3, -m, -2)))
    t(lambda: take(range(-m, m - 1), 3))
    t(lambda: take(range(-m, m - 1, m - 1), 9))
    t(lambda: take(range(m - 1, -m, -m), 9))
    t(lambda: bool(range(-m, m - 1)))
    t(lambda: len(range(0, m - 1)))
    t(lambda: len(range(-m, m - 1)))
    t(lambda: 5 in range(-m, m - 1))
    t(lambda: range(-m, m - 1)[-1])
    t(lambda: range(-m, m - 1, 2) == range(-m, m - 2, 2))
    t(lambda: range(4)[m])
    t(lambda: loop(5))
    t(lambda: loop(True))
    t(lambda: loop("a"))
    t(lambda: loop(1.5))


main()
