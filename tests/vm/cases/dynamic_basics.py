# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code (docs/design/microcontroller.md, 9.8): unannotated names are Any, used without
# narrowing; each operation is checked when it runs, with CPython's results and errors.


class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def norm2(self):
        return self.x * self.x + self.y * self.y

    def moved(self, dx, dy):
        return Point(self.x + dx, self.y + dy)

    def __str__(self):
        return f"Point({self.x}, {self.y})"


def describe(v):
    if isinstance(v, int):
        return "int " + str(v)
    if isinstance(v, str):
        return "str " + v
    return "other " + repr(v)


def total(xs):
    s = 0
    for x in xs:
        s = s + x
    return s


def safe_div(a, b):
    try:
        return a / b
    except ZeroDivisionError as e:
        return "error: " + str(e)


def main():
    a = 7
    b = 2
    print(a + b, a - b, a * b, a / b, a // b, a % b, a ** b, -a, a << b, a & 3)
    f = 1.5
    print(a + f, f * 2, f > a, a == 7.0)
    s = "ab"
    print(s + "cd", s * 3, len(s), s[1], "a" in s, s.upper())
    xs = [1, 2, 3]
    xs.append(4)
    print(xs, len(xs), xs[0] + xs[-1], total(xs), 3 in xs)
    ys = xs + [5]
    print(ys, ys.pop(), ys)
    d = {"k": 1}
    d["j"] = "two"
    print(d["k"], d["j"], len(d), "k" in d, d.get("z"))
    p = Point(3, 4)
    print(p.norm2(), p.x, str(p))
    q = p.moved(1, 1)
    print(q, q.norm2())
    q.x = 10
    print(q)
    print(describe(5), describe("x"), describe(2.5))
    print(safe_div(1, 2), safe_div(1, 0))
    v = None
    print(v is None, v == None, not v)
    words = "the quick brown fox".split()
    out = []
    for w in words:
        out.append(w.upper())
    print(out, " ".join(out))
    try:
        print(a + "a")
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(p.missing)
    except AttributeError as e:
        print("AttributeError:", e)
    try:
        print(xs[10])
    except IndexError as e:
        print("IndexError:", e)
    n = 0
    while n < 3:
        n = n + 1
    print(n, f"{n:03d}", f"{f!r}", f"{s:>5}")
    if xs:
        print("truthy list")
    k = int("42") + int(2.9)
    print(k, float("1.5"), abs(-3), bool(0))
    for i in [-(2**50), -(2**62) - 1, 2**62 + 1, -5, 0]:   # past 48 bits, and each side of a float
        print(i < -0.5, i > -0.5, i == float(i), 0.5 < i, i <= float("nan"), -4611686018427387904.0 > i)


if __name__ == "__main__":
    main()
