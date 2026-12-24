"""A module variable rebound between the test and the index, by each statement that binds a name
(docs/design/relations.md, section 3): every index here keeps its check but the last function's."""

from collections.abc import Generator, Iterator

N = 0
M = 0


def pairs() -> Iterator[int]:
    yield 1
    yield 9


def answer() -> Generator[int, int, int]:
    got = yield 1
    return got


class Nine:
    def __enter__(self) -> int:
        return 9

    def __exit__(self, kind: object, value: object, trace: object) -> None:
        pass


def by_assign() -> None:
    global N
    N = 9


def by_aug() -> None:
    global N
    N += 9


def by_unpack() -> None:
    global N, M
    N, M = 9, 8


def by_range() -> None:
    global N
    for N in range(10):
        pass


def by_list() -> None:
    global N
    for N in [1, 9]:
        pass


def by_iterator() -> None:
    global N
    for N in pairs():
        pass


def by_with() -> None:
    global N
    with Nine() as N:
        pass


def by_yield() -> Generator[int, int, None]:
    global N
    N = yield 0


def by_yield_from() -> Generator[int, int, None]:
    global N
    N = yield from answer()


def assigned(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_assign()
        return xs[N]
    return -1


def augmented(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_aug()
        return xs[N]
    return -1


def unpacked(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_unpack()
        return xs[N]
    return -1


def ranged(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_range()
        return xs[N]
    return -1


def listed(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_list()
        return xs[N]
    return -1


def iterated(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_iterator()
        return xs[N]
    return -1


def entered(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        by_with()
        return xs[N]
    return -1


def sent(xs: list[int]) -> int:
    g = by_yield()
    next(g)
    if 0 <= N < len(xs):
        try:
            g.send(9)
        except StopIteration:
            pass
        return xs[N]
    return -1


def delegated(xs: list[int]) -> int:
    g = by_yield_from()
    next(g)
    if 0 <= N < len(xs):
        try:
            g.send(9)
        except StopIteration:
            pass
        return xs[N]
    return -1


def untouched(xs: list[int]) -> int:
    if 0 <= N < len(xs):
        list(pairs())
        return xs[N]  # nothing between rebinds it
    return -1


def reset() -> None:
    global N
    N = 0


def main() -> None:
    xs = [1, 2, 3]
    for f in [assigned, augmented, unpacked, ranged, listed, iterated, entered, sent, delegated]:
        reset()
        try:
            print(f(xs))
        except IndexError:
            print("IndexError")
    reset()
    print(untouched(xs))


if __name__ == "__main__":
    main()
