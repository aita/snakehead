# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""Calls through values of no known type, of functions whose results and parameters have types: each result kind made a value of dynamic
code, arguments converted, defaults, keywords, errors through the calls, methods replaced while they run."""
import sys
import traceback


class Shape:
    def __init__(self, n):
        self.n = n
        self.items = []

    def flag(self):
        return self.n > 3

    def small(self) -> int:
        return self.n + 1

    def large(self) -> int:
        return (self.n + 1) * 10**15 * 10**9

    def middle(self) -> int:
        return (self.n + 1) << 50

    def real(self) -> float:
        return self.n / 2

    def nothing(self) -> None:
        self.items.append(self.n)

    def text(self) -> str:
        return "n" + str(self.n)

    def pair(self) -> tuple[int, float]:
        return (self.n, self.n / 4)

    def many(self) -> list[int]:
        return [self.n, self.n + 1]

    def maybe(self) -> int | None:
        return self.n if self.n % 2 == 0 else None

    def maybe_text(self) -> str | None:
        return "even" if self.n % 2 == 0 else None

    def me(self) -> "Shape":
        return self

    def takes(self, a: int, b: float = 1.5, c: str = "c") -> str:
        return f"{a + 0} {b} {c} {self.n}"

    def fails(self, at: int) -> int:
        if self.n == at:
            raise ValueError("at " + str(at))
        return self.n

    def down(self, k: int) -> int:
        return 0 if k == 0 else self.down(k - 1) + 1

    def counts(self, upto: int):
        for i in range(upto):
            yield i + self.n

    def append(self, x) -> int:
        self.items.append(x)
        return len(self.items)


class Other(Shape):
    def flag(self):
        return not super().flag()

    def small(self) -> int:
        return -self.n

    def __eq__(self, other):
        return isinstance(other, Other) and other.n == self.n

    def __hash__(self):
        return self.n


class Plain:
    def __init__(self, n):
        self.n = n

    def small(self) -> int:
        return self.n * 100

    def __ne__(self, other):
        return self.n == 1


def show(things):
    out = []
    for s in things:
        out.append((s.flag(), s.small(), s.large(), s.middle(), s.real(), s.nothing(), s.text(), s.pair(), s.many(), s.maybe(), s.maybe_text(), s.me() is s))
    return out


def arguments(things):
    out = []
    for s in things:
        out.append([s.takes(1), s.takes(2, 2.5), s.takes(3, 1.0), s.takes(4, 0.5, "d"), s.takes(5, c="k"), s.takes(b=2.0, a=6), s.takes(*[7, 7.5])])
    return out


def wrong(things):
    out = []
    for s in things:
        for bad in ("x", 1.5, None):
            try:
                out.append(s.takes(bad) if bad != 1.5 else s.fails(s.n))
            except (TypeError, ValueError) as e:
                out.append(type(e).__name__)
    return out


def equal(things, others):
    n = 0
    for a in things:
        for b in others:
            if a == b:
                n += 1
            if a != b:
                n += 100
            if a is b:
                n += 10000
            if a is not None and b != None:  # noqa: E711
                n += 1000000
    return n


def grow(things):
    total = 0
    for i in range(300):
        for t in things:
            r = t.append(i)
            if r is not None:
                total += r
    return total


def deep(s):
    try:
        return s.down(10**6)
    except RecursionError:
        return "RecursionError"


def tables(x):
    out = []
    for k in x:
        if isinstance(k, str):
            out.append(k.upper())
        elif k == 1 or k == 2.5:
            out.append(-k)
        else:
            out.append(k)
    return out


def replaced(things):
    out = []
    for turn in range(120):
        for s in things:
            out.append(s.small())
        if turn == 90:
            things[0].small = lambda: "own"
    return out[:3], out[60 * len(things):60 * len(things) + 3], out[-3:], len(out)


def main():
    things = [Shape(i) if i % 3 else Other(i) for i in range(8)]
    things.append(None)
    things.pop()
    for turn in range(3):
        for row in show(things):
            print(row)
    for turn in range(2):
        for row in arguments(things):
            print(row)
        print(wrong(things))
    plain = [Plain(i) for i in range(3)]
    print(equal(things + plain + [None, 1, "a"], things + plain + [None, True, 1.0, "a"]))
    print(grow([[], Shape(0), Other(1)]), deep(things[1]))
    print([sum(s.counts(4)) for s in things for _ in range(2)])
    print(tables([1, 2.5, "a", None, True, (1, 2), 3]))
    try:
        for s in things:
            s.fails(5)
    except ValueError as e:
        print(e, [f"{f.name} {f.lineno}" for f in traceback.extract_tb(e.__traceback__)])
    print(replaced(things))
    sys.stdout.flush()


main()
