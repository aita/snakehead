"""Loops that unpack tuples of many items, with calls that may collect in their bodies."""
from typing import Iterator, NamedTuple


class Row(NamedTuple):
    a: str
    b: str
    c: str
    d: str
    e: str
    f: str


T10 = tuple[str, str, str, str, str, int, int, int, int, int]


def t(i: int) -> T10:
    return (str(i), "b" * i, "c", "d", "e", i, i + 1, i + 2, i + 3, i + 4)


def s(x: int) -> str:
    return "<" + str(x) + ">"


def gen(xs: list[T10]) -> Iterator[str]:
    for a, b, c, d, e, f, g, h, i, j in xs:
        yield a + b + s(f + j)


def with_ctx(d: dict[str, T10]) -> list[str]:
    out: list[str] = []
    for k, v in d.items():
        out.append(k + v[1] + s(v[9]))
    for k, (a, b, c, dd, e, f, g, h, i, j) in d.items():
        out.append(k + a + s(j))
    return out


xs = [t(i) for i in range(4)]
for a, b, c, d, e, f, g, h, i, j in xs:
    print(a, b, c, d, e, s(f), g, h, i, j)
print([a + s(j) + b for a, b, c, d, e, f, g, h, i, j in xs])
print({a: s(j) + b for a, b, c, d, e, f, g, h, i, j in xs})
for n, (a, b, c, d, e, f, g, h, i, j) in enumerate(xs):
    print(n, a, s(j))
for (a, b, c, d, e, f, g, h, i, j), y in zip(xs, "wxyz"):
    print(a, s(j), y)
print(list(gen(xs)), with_ctx({str(i): t(i) for i in range(3)}))
rows = [Row("a", "b", "c", "d", "e", "f"), Row("1", "2", "3", "4", "5", "6")]
for p, q, r, u, v, w in rows:
    print(p + s(1), w)
for m, row in enumerate(rows):
    print(m, row, s(2))
for x1, x2, x3, x4, x5 in zip("ab", "cd", "ef", "gh", "ij"):
    print(x1 + x5, s(3))
a, b, c, d, e, f, g, h, i, j = t(7)
print(a, b, s(j))
z = t(3)
a, b, c, d, e, f, g, h, i, j = z
print(a, b, s(j), max(xs)[0], sorted(xs, key=lambda q: -q[5])[0])
