# SPDX-License-Identifier: MIT
# next(it, default) evaluates the default before it asks the iterator; max() and min() of nothing.
from collections.abc import Iterator

LOG: list[str] = []


def gen(n: int) -> Iterator[int]:
    for i in range(n):
        LOG.append(f"y{i}")
        yield i


def d(n: int) -> int:
    LOG.append(f"d{n}")
    return n


def bad() -> int:
    LOG.append("bad")
    raise ValueError("bad")


def mx(xs: list[int], fs: list[float], ss: list[str]) -> None:
    for k in range(8):
        try:
            if k == 0: print(max(xs))
            elif k == 1: print(min(xs))
            elif k == 2: print(max(fs), min(fs))
            elif k == 3: print(min(ss))
            elif k == 4: print(max(xs, key=lambda x: -x))
            elif k == 5: print(max([x for x in xs if x > 100]))
            elif k == 6: print(max(xs, default=7))
            else: print(max(max(xs) for _ in range(1)))
        except (ValueError, IndexError) as e:
            print(k, type(e).__name__, e)


def main() -> None:
    g = gen(1)
    print(next(g, d(3)), next(g, d(4)), LOG)
    LOG.clear()
    try:
        print(next(gen(1), bad()))
    except ValueError as e:
        print(e, LOG)
    LOG.clear()
    it = iter([1, 2])
    print(next(it, d(5)), next(it, d(6)), next(it, d(7)), LOG)
    LOG.clear()
    m = map(d, [1])
    print(next(m, d(8)), next(m, d(9)), LOG)
    mx([], [], [])
    mx([1, 2], [1.5], ["a"])


main()
