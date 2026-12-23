# SPDX-License-Identifier: MIT
"""Assignment expressions: each operand has the value it has when CPython evaluates it, whatever a
later one binds (the name a local, a module variable, a closure's cell, a generator's local)."""

from collections.abc import Callable, Iterator

gx: int = 1


def g(a: int, r: int, q: int) -> str:
    return f"{a} {r} {q}"


def local() -> None:
    x = 1
    print(x + (x := 2) + x)
    x = 1
    x += (x := 5)
    print(x)
    x = 1
    print([x, (x := 2), x])
    print((x := 2) * 10 + (x := 3))
    xs = [0, 0, 0]
    i = 0
    xs[i] = (i := 2)
    print(xs, i)
    i = 0
    xs[i] += (i := 2)
    print(xs, i)
    x = 1
    print(g(x, r=(x := 2), q=x))
    x = 1
    print(g(q=x, r=(x := 2), a=x))
    x = 1
    print(x, (x := 7), x, f"{x}{(x := 9)}{x}")
    x = 1
    print(x < (x := 5) < x + 1, x)
    d = {x: (x := 6), x + 1: (x := 8)}
    print(d, x)
    print((x, (x := 1), x), x)
    x = 3
    print((x + 1) * (x := 2), -x + (x := 10))
    xs2 = [1, 2, 3]
    print(xs2[x - 9] + (x := 0) + xs2[x])
    s = "a"
    s += (s := "b")
    print(s + (s := s + "c") + s)
    s = s + "d" + (s := "e")
    s += "f"
    print(s)


def global_() -> None:
    global gx
    gx = 1
    print(gx + (gx := 2) + gx)
    gx = 1
    gx += (gx := 5)
    print(gx)
    print([gx, (gx := 2), gx])
    print((gx := 2) * 10 + (gx := 3))
    print(g(gx, r=(gx := 2), q=gx))
    print(gx, (gx := 7), gx, f"{gx}{(gx := 9)}{gx}")


def cell() -> None:
    x = 1

    def inner() -> int:
        nonlocal x
        print(x + (x := 2) + x)
        x += (x := 5)
        print([x, (x := 2), x])
        return (x := 2) * 10 + (x := 3)

    print(inner(), x)
    x = 1
    print(x + (x := 2) + x)
    x += (x := 5)
    print([x, (x := 2), x])
    print((x := 2) * 10 + (x := 3))
    print(g(x, r=(x := 2), q=x), inner())


def gen(n: int) -> Iterator[int]:
    x = 1
    yield x + (x := 2) + x
    x += (x := 5)
    yield x
    for v in [x, (x := 2), x]:
        yield v
    yield (x := 2) * 10 + (x := 3)
    while (x := x + 1) < n:
        yield x


def main() -> None:
    local()
    global_()
    cell()
    print(list(gen(8)))
    f: Callable[[int], int] = lambda a: (b := a + 1) * b
    print(f(3))


if __name__ == "__main__":
    main()
