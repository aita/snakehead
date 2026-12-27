# A for loop that is left early closes the generator only where it was made for the loop: one that something else holds goes on, as in CPython.
from collections.abc import Callable, Iterator


class K:
    def __init__(self) -> None:
        self.kept: Iterator[int] | None = None

    def walk(self) -> Iterator[int]:
        for x in [7, 8, 9, 10]:
            yield x

    def keeper(self) -> Iterator[int]:
        g = self.walk()
        self.kept = g
        return g


def rest(k: K) -> list[int]:
    return [] if k.kept is None else list(k.kept)


def by_break() -> list[int]:
    k = K()
    for x in k.keeper():
        if x == 8:
            break
    return rest(k)


def leave(k: K) -> int:
    for x in k.keeper():
        if x == 8:
            return x
    return 0


def by_return() -> list[int]:
    k = K()
    leave(k)
    return rest(k)


def by_exception() -> list[int]:
    k = K()
    try:
        for x in k.keeper():
            if x == 8:
                raise ValueError("x")
    except ValueError:
        pass
    return rest(k)


def bad(x: int) -> int:
    if x == 8:
        raise ValueError("x")
    return x


def by_comprehension() -> list[int]:
    k = K()
    try:
        print([bad(x) for x in k.keeper()])
    except ValueError:
        pass
    return rest(k)


def by_any() -> list[int]:
    k = K()
    print(any(x == 8 for x in k.keeper()))
    return rest(k)


def by_all() -> list[int]:
    k = K()
    print(all(x != 8 for x in k.keeper()))
    return rest(k)


def by_next() -> list[int]:
    k = K()
    print(next(k.keeper()))
    return rest(k)


def by_next_genexp() -> list[int]:
    k = K()
    print(next(x for x in k.keeper() if x == 8))
    return rest(k)


def by_map() -> list[int]:
    k = K()
    for x in map(str, k.keeper()):
        if x == "8":
            break
    return rest(k)


def by_zip() -> list[int]:
    k = K()
    for x, y in zip(k.keeper(), [1, 2]):
        pass
    return rest(k)


def by_enumerate() -> list[int]:
    k = K()
    for i, x in enumerate(k.keeper()):
        if i == 1:
            break
    return rest(k)


def through(k: K) -> Iterator[int]:
    for x in k.keeper():
        yield x


def by_generator() -> list[int]:
    k = K()
    for x in through(k):
        if x == 8:
            break
    return rest(k)


def called(f: Callable[[], Iterator[int]]) -> None:
    for x in f():
        if x == 8:
            break


def by_callable() -> list[int]:
    k = K()
    called(k.keeper)
    return rest(k)


def by_unpack() -> list[int]:
    k = K()
    try:
        a, b = k.keeper()
    except ValueError:
        pass
    return rest(k)


def delegate(k: K) -> Iterator[int]:
    yield from k.keeper()


def by_yield_from() -> list[int]:
    k = K()
    for x in delegate(k):
        if x == 8:
            break
    return rest(k)


for name, f in [("break", by_break), ("return", by_return), ("exception", by_exception), ("comprehension", by_comprehension), ("any", by_any),
                ("all", by_all), ("next", by_next), ("next genexp", by_next_genexp), ("map", by_map), ("zip", by_zip), ("enumerate", by_enumerate),
                ("generator", by_generator), ("callable", by_callable), ("unpack", by_unpack), ("yield from", by_yield_from)]:
    print(name, f())
