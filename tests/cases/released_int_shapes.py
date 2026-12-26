# Two locals that one statement makes (a, b = 1, 1) and later ones assign, with a collection between: big
# ints given back at once, in loops, a generator, a handler, comparisons and a str that grows.
import gc
from collections.abc import Callable, Generator


def f(a: int) -> int:
    gc.collect()
    return a + 1


def boom(a: int) -> int:
    gc.collect()
    if a:
        raise ValueError("x")
    return a


def fs(a: str) -> str:
    gc.collect()
    return a + "1"


def anyf(a: int) -> int | str | None:
    gc.collect()
    return a if a % 2 == 0 else None


def gen(a: int) -> Generator[int, int, None]:
    q = a * a * (yield 1) * (yield 2)
    yield q
    b = a * a * a
    b = b * f(a) + 1
    yield b


def cmp(a: int) -> bool:
    return (a * a * f(a)) * f(a) > f(a) and a * a * f(a) != f(a)


def excl(a: int, n: int) -> int:
    v = a * a
    for i in range(n):
        if v > f(i):
            v = v * 3
        if v == anyf(i):
            v = v + 1
        if (v + 1) * f(i) == anyf(i):
            v = v + 1
        v += f(i)
    return v


def handler(a: int) -> int:
    try:
        return a * a * f(a) // boom(0)
    except ZeroDivisionError:
        return f(a) * a * a * f(a)


def mixed(a: int) -> int:
    return (a * a * f(a) > 3) + f(a) + (a * a * f(a) & 0xFFFF) + f(a)


def low(a: int) -> int:
    return -(a * a * f(a)) * f(a) * f(a)


def fl(a: int) -> float:
    return (a * a * f(a)) / f(a)


def loop(a: int) -> int:
    n = 0
    v = a * a
    while v * f(n) > f(n):
        v = v // 7
        n += 1
        w = v * 2
        v = w
        f(n)
    return n


def grow(n: int) -> str:
    s = ""
    for i in range(n):
        s += "abc"
        if s + fs("x") == fs(s):
            s += "d"
        if s.find(fs("c")) > 3 or fs("abc") in s:
            s += str(f(i))
    return s


def pairs(a: int) -> list[int]:
    return [x * a * f(x) * f(x) for x in range(3)]


def lam(a: int) -> int:
    g: Callable[[int], int] = lambda x: x * a * f(x) * f(a)
    return g(a) + a * f(a) * f(a)


def par(n: int) -> int:
    a, b = 1, 1
    for i in range(n):
        a, b = b * f(1), a * f(1) + b * f(2)
    return a


def pair(n: int) -> int:
    a, b = 1, 1
    for _ in range(n):
        a, b = b * f(1), a * f(1) + b * f(2)
    return a


def alone(n: int) -> int:
    a, b = 2**70, 2**71
    for i in range(n):
        a = a * 3 + b
        b = b * f(i) + a
        a //= 7
        b -= a
        f(i)
    return a + b


def halves(n: int) -> int:
    a, b = 2**90, 2**91
    q, r = 0, 0
    for i in range(1, n):
        q, r = divmod(a * b, i * 2**40)
        a = q // f(i) + r
        f(i)
    return a + b + q + r


def raised(n: int) -> int:
    a, b = 2**90, 2**91
    for i in range(n):
        try:
            a = a // (i % 3) + f(i)
        except ZeroDivisionError:
            b += a * f(i)
        f(i)
    return a + b


def main() -> None:
    a = 2**70
    g = gen(a)
    print(next(g), g.send(a), g.send(a + 1), next(g))
    print(cmp(a), excl(a, 9), handler(a), mixed(a), low(a), fl(a), loop(a), len(grow(200)), pairs(a), lam(a), par(200))
    print(pair(200), alone(60), halves(30), raised(30))


if __name__ == "__main__":
    main()
