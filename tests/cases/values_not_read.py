# SPDX-License-Identifier: MIT
# Expressions whose value is not read, as statements: no warning in the C++ (-Werror=unused-value)
class P:
    def __init__(self, v: int) -> None:
        self.v = v
        self.o: P | None = None


def g(n: int) -> int:
    return n


def f(a: int, b: int, t: tuple[int, str], p: P, xs: list[int], q: int | str, fl: float, d: dict[str, P], ys: list[tuple[int, P]]) -> None:
    a == b
    a + b
    -a
    not a
    a < b < 3
    p.v
    t[0]
    t
    [a, b]
    (a, b)
    {a: b}
    {a, b}
    "abc"
    5
    f"{a}"
    a and b
    a or g(b)
    a if b else g(3)
    b // a
    fl * 2.0
    fl / 2.0
    xs[0]
    xs[0:1]
    xs[0] + 1
    xs
    d["a"].v
    d["a"]
    ys[0][0]
    ys[0][1].v
    if p.o is not None:
        p.o.v
        p.o
    if isinstance(q, int):
        q
        q + 1
    a in xs
    None
    int("3")
    float(a)
    str(a)
    len(xs)
    abs(a)
    max(a, b)
    a**b
    a << b
    "x" * a
    "a" + "b"
    "abc"[a]
    "abc"[a] == "b"
    bool(a)
    round(fl)
    xs == [1]


# ... and those that raise do
def failing(k: int, z: int, s: str, xs: list[int], d: dict[str, int], ys: list[tuple[int, str]]) -> None:
    if k == 0:
        d["b"]
    elif k == 1:
        xs[7]
    elif k == 2:
        s[9]
    elif k == 3:
        1 // z
    elif k == 4:
        ys[4][1]
    elif k == 5:
        s[9] == "b"
    else:
        ys[0][0] % z


def main() -> None:
    for k in range(7):
        try:
            failing(k, 0, "abc", [1, 2], {"a": 1}, [(1, "a"), (2, "b")])
        except (KeyError, IndexError, ZeroDivisionError) as e:
            print(k, type(e).__name__, e)
    for v, w in [(300, 0), (300, 9), (3, 9), (300, -3), (65, -1)]:
        b = bytearray(b"ab")
        try:
            b[w] = v   # (the byte before the index)
            print(b)
        except (IndexError, ValueError) as e:
            print(type(e).__name__, e)
    p = P(3)
    p.o = p
    f(1, 2, (1, "a"), p, [1, 2], 3, 2.5, {"a": p}, [(1, p)])
    print("done")


main()
