"""What the VM did otherwise than CPython, found by tests/fuzz: each a small function."""

from collections.abc import Iterator

LOG: list[int] = []


def tr[T](n: int, x: T) -> T:
    LOG.append(n)
    return x


def empty() -> list[int]:
    return []


def extreme_of_none() -> None:
    # max() and min() with a key read the first element of an empty list (a crash)
    try:
        print(max(empty(), key=lambda q: -q))
    except ValueError as e:
        print(e)
    try:
        print(min(empty(), key=lambda q: str(q)))
    except ValueError as e:
        print(e)
    try:
        print(min(empty(), key=lambda q: (q, 1)))
    except ValueError as e:
        print(e)
    print(max(empty(), key=lambda q: -q, default=7))


def comprehension_order() -> None:
    # a dict comprehension evaluated each value before its key
    d = {tr(1, i): tr(2, i) for i in range(2)}
    e = {tr(3, 6): tr(4, 5)}
    e[tr(5, 7)] = tr(6, 8)
    print(d, e, LOG)


def big_elements() -> None:
    # set() and frozenset() of a list read an int past 64 bits as a machine integer
    xs = [10**30, 2**63, 10**30, -(2**70)]
    print(sorted(set(xs)), len(frozenset(xs)), 2**63 in set(xs))


def counted(n: int) -> Iterator[int]:
    LOG.append(100)
    for i in range(n):
        yield i


def next_default() -> None:
    # next(g, d) evaluated d after the generator, and only when it had ended
    LOG.clear()
    print(next(counted(1), tr(1, 5)), next(counted(0), tr(2, 6)), LOG)


extreme_of_none()
big_elements()
comprehension_order()
next_default()
