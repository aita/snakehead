# Every way to write a local, with a collection right after it, for values that nothing but the local
# holds: under --stress each collection also compares the local with its slot of the shadow stack.
import gc
from collections.abc import Iterator
from dataclasses import dataclass


class Box:
    def __init__(self, v: str) -> None:
        self.v = v

    def __enter__(self) -> str:
        return self.v + "in"

    def __exit__(self, a: object, b: object, c: object) -> None:
        gc.collect()


@dataclass
class Point:
    x: str
    y: int


def s(n: int) -> str:
    gc.collect()
    return "s" + str(n)


def b(n: int) -> int:
    gc.collect()
    return 2**70 + n


def two(n: int) -> tuple[str, int]:
    return s(n), b(n)


def bound(n: int) -> str:
    x, y = s(1), b(1)
    p, q = two(2)
    for i in range(n):
        x += s(i)
        y += b(i)
        x, p = p, x
        y, q = q * b(i), y - b(i)
        p, q = two(i)
        (x, y), p = two(i), x + p
        y //= 3
        x = x + s(i) if i % 2 else p
        gc.collect()
    return x[:20] + str(y) + p[:20] + str(q)


def one_of(n: int) -> str:
    u, v = 2**70, 2**71
    w, z = "", b(0)
    for i in range(n):
        u = u * 3 + b(i)
        v = v - u
        gc.collect()
        u //= 2
        gc.collect()
        w += s(i)
        w += "t"
        z = -z
        gc.collect()
        u, v = v, u
        gc.collect()
    return str(u) + str(v) + w + str(z)


def walrus(n: int) -> str:
    c, d = s(0), b(0)
    r = ""
    while (c := s(n)) and (d := d * b(n)) and n > 0:
        r += c + str((d := d - b(1)) % 1000)
        n -= 1
        gc.collect()
    if (e := b(n)) > 3 and s(1) != "":
        gc.collect()
        r += str(e)
    return r + c + str(d % 1000)


def targets(n: int) -> str:
    f, g = s(0), b(0)
    r = ""
    for f, g in [two(i) for i in range(n)]:
        gc.collect()
        r += f + str(g)
    for g in [b(i) for i in range(n)]:
        gc.collect()
        r += str(g)
    for i, f in enumerate([s(i) for i in range(n)]):
        gc.collect()
        r += f + str(i)
    for k, (f, g) in {s(i): two(i) for i in range(n)}.items():
        gc.collect()
        r += k + f + str(g)
    for f, g in gen(n):
        gc.collect()
        r += f + str(g)
    return r


def gen(n: int) -> Iterator[tuple[str, int]]:
    h, j = s(5), b(5)
    for i in range(n):
        h, j = h + s(i), j * b(i)
        gc.collect()
        yield h, j


def withs(n: int) -> str:
    k, m = s(0), b(0)
    with Box(s(n)) as k:
        gc.collect()
        m = m * b(1)
        gc.collect()
    with Box(k) as l, Box(k + l) as k:
        gc.collect()
    return k + l + str(m)


def excepts(n: int) -> str:
    o, t = s(0), b(0)
    try:
        t = t * b(n)
        if n > 0:
            raise ValueError(s(n))
    except ValueError as e:
        gc.collect()
        o, t = str(e) + s(1), t + b(1)
        gc.collect()
    else:
        t = -t
    finally:
        t = t - b(2)
        gc.collect()
    return o + str(t)


def matches(v: Point | str | tuple[str, int]) -> str:
    a, c = s(0), b(0)
    match v:
        case Point(a, c):
            gc.collect()
            c = c * b(1)
            gc.collect()
        case (a, c):
            gc.collect()
            a += s(1)
        case str() as a:
            gc.collect()
    gc.collect()
    return a + str(c)


def cells(n: int) -> str:
    a, c = s(0), b(0)

    def change(i: int) -> None:
        nonlocal a, c
        a, c = a + s(i), c * b(i)
        gc.collect()

    for i in range(n):
        change(i)
        gc.collect()
        c = c // b(i)
        a = a[1:] + s(i)
        gc.collect()
    return a + str(c)


def optional(n: int) -> str:
    a: int | None = None
    c: str | int = s(0)
    for i in range(n):
        a = b(i) if i % 2 else None
        gc.collect()
        c = b(i) if i % 2 else s(i)
        gc.collect()
        a = b(i) if a is None else a * b(i)
        c = s(i) if isinstance(c, int) else b(i)
        gc.collect()
    return str(a) + str(c)


def main() -> None:
    print(bound(5))
    print(one_of(6))
    print(walrus(3))
    print(targets(3))
    print(withs(1))
    print(excepts(0), excepts(1))
    print(matches(Point(s(1), b(1))), matches(s(2)), matches(two(3)))
    print(cells(4))
    print(optional(5))


if __name__ == "__main__":
    main()
