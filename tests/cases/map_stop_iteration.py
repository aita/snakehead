# SPDX-License-Identifier: MIT
# A StopIteration that the function of a map() or a filter() raises ends the loop over it.
from collections.abc import Iterator


def f(x: int) -> int:
    if x == 2:
        raise StopIteration
    return x


def p(x: int) -> bool:
    if x == 2:
        raise StopIteration("p")
    return True


def source(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def nexts() -> None:
    k = filter(p, source(5))
    print(next(k), next(k))
    try:
        print(next(k))
    except StopIteration as e:
        print("StopIteration", e)
    m = map(lambda a, b: f(a + b), [0, 1, 2], [0, 0, 0])
    print(max(m), next(iter(map(f, map(f, [2, 3]))), "none"))


def inside(xs: list[int]) -> Iterator[int]:
    """The loop over the map ends, and the generator goes on: no RuntimeError."""
    for x in map(f, xs):
        yield x
    yield from filter(p, xs)
    yield f(2)


def main() -> None:
    nexts()
    g = inside([1, 2, 3])
    print(next(g), next(g))
    try:
        print(next(g))
    except RuntimeError as e:
        print("RuntimeError", e)
    xs = [0, 1, 2, 3]
    for how in range(9):
        try:
            if how == 0:
                for x in map(f, xs): print(x)
            elif how == 1: print(list(map(f, xs)))
            elif how == 2:
                for y in filter(p, xs): print(y)
            elif how == 3: print([a + 1 for a in map(f, xs)])
            elif how == 4:
                m = map(f, xs)
                print(next(m), next(m), next(m, -1))
            elif how == 5:
                for i, z in enumerate(map(f, xs)): print(i, z)
            elif how == 6:
                for u, w in zip(map(f, xs), xs): print(u, w)
            elif how == 7: print(sum(map(f, xs)))
            else: print(sorted(map(f, xs)), tuple(filter(p, xs)))
            print("after", how)
        except (StopIteration, RuntimeError) as e:
            print(how, type(e).__name__, e)


main()
