"""next() of a generator expression: the loops end at the first element."""

from dataclasses import dataclass


@dataclass
class K:
    name: str
    n: int


def seen(n: int) -> int:
    print("seen", n)
    return n


def find(ks: list[K], name: str) -> K | None:
    return next((k for k in ks if k.name == name), None)


def first_over(xs: list[int], n: int) -> int:
    return next(x for x in xs if seen(x) > n)


def pair(xs: list[list[int]], n: int) -> tuple[int, int] | None:
    return next(((i, x) for i, ys in enumerate(xs) for x in ys if seen(x) == n), None)


total = 0


def bump(x: int) -> bool:
    global total
    total += x
    return False


def main() -> None:
    n = 0

    def inc(x: int) -> bool:
        nonlocal n
        n += x
        return False

    ns = [1, 2]
    print(
        next((x for x in ns if bump(x)), total),
        next((x for x in ns if inc(x)), n),
        total,
        n,
    )
    ks = [K("a", 1), K("b", 2), K("b", 3)]
    print(find(ks, "b"), find(ks, "z"))
    print(first_over([1, 5, 7, 9], 4))
    print(pair([[1, 2], [3, 4], [5]], 3), pair([[1], []], 9))
    default = -1
    print(next((k.n for k in ks if k.n > 5), default), next((k.n for k in ks), 0) + 1)
    print(
        next((k.name for k in ks if k.n == 3), "none"),
        next((k.n for k in ks if k.n == 9), None),
    )
    try:
        print(first_over([1, 2], 4))
    except StopIteration:
        print("StopIteration")
    print([next(x for x in xs) for xs in [[1], [2, 3]]])


if __name__ == "__main__":
    main()
