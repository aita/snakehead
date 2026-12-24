from collections.abc import Callable


def a(d: list[list[int]]) -> int:
    f: Callable[[], int] = lambda: sum(v for e in d for v in e)
    t = 0
    for v in [1, 2]:
        t += v
    return f() + t


def b(d: list[list[int]]) -> int:
    def g() -> int:
        return sum(v for e in d for v in e)

    for v in [1, 2]:
        print(v)
    return g()


def c(d: list[list[int]]) -> list[int]:
    f: Callable[[], list[int]] = lambda: [v for e in d for v in e]
    for v in [1, 2]:
        print(v)
    return f()


def h(d: list[list[int]]) -> int:
    for v in [1, 2]:
        print(v)
    f: Callable[[], int] = lambda: sum(v for e in d for v in e)
    return f()


def k(d: list[list[int]]) -> int:
    def g() -> list[int]:
        return [v + e for e in range(2) for v in d[e]]

    x = sum(v for e in d for v in e)
    for v, e in [(1, 2)]:
        print(v, e)
    return x + len(g()) + max([v for v in [4, 5]])


def one(d: list[int]) -> int:
    f: Callable[[], int] = lambda: sum(v for v in d)
    for v in [1, 2]:
        print(v)
    return f()


def st(d: list[list[int]]) -> int:
    f: Callable[[], dict[int, int]] = lambda: {v: e for e in range(2) for v in d[e]}
    g: Callable[[], set[int]] = lambda: {v for e in d for v in e}
    for v in [1, 2]:
        print(v)
    return len(f()) + len(g())


def after(d: list[list[int]]) -> int:
    for v in [1, 2]:
        print(v)

    def g() -> int:
        t = sum(v for e in d for v in e)
        t += len([v for e in d for v in e]) + len({v for e in d for v in e}) + len({v: e for e in range(2) for v in d[e]})
        for v in d[0]:
            t += v
        return t

    f: Callable[[], list[int]] = lambda: [v for e in d for w in e for v in [w, w]]
    return g() + len(f())


def still(d: list[list[int]]) -> int:
    v = 10
    f: Callable[[], int] = lambda: sum(x + v for e in d for x in e)
    v = 20
    return f() + sum(v for e in d for v in e) + v


m = [[1, 2], [3]]
print(a(m), b(m), c(m), h(m), k(m), one([1, 2]), st(m), after(m), still(m))
