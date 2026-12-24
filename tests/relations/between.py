"""A list in a field, with something between the test and the index (docs/design/relations.md, section 3, "What
may run between"): the index loses its check only where nothing there can change the field or a length."""

from collections.abc import Callable, Generator


class Shelf:
    def __init__(self, items: list[int]) -> None:
        self.items = items
        self.reads = 0

    def count(self) -> None:
        self.reads += 1

    def drop(self) -> None:
        self.items.pop()

    def swap(self) -> None:
        self.items = []


def harmless_call(s: Shelf, i: int) -> int:
    if 0 <= i < len(s.items):
        s.count()  # changes another field
        return s.items[i]  # proven
    return -1


def shrinking_call(s: Shelf, i: int) -> int:
    if 0 <= i < len(s.items):
        s.drop()
        return s.items[i] if i < len(s.items) else -2  # proven by the second test alone
    return -1


def shrinking_call_unguarded(s: Shelf, i: int) -> int:
    if 0 <= i < len(s.items) - 1:
        s.drop()
        return s.items[i]  # kept
    return -1


def replacing_call(s: Shelf, i: int) -> int:
    if 0 <= i < len(s.items):
        s.swap()
        s.items.extend([0] * 8)
        return s.items[i]  # kept: another list
    return -1


def function_value(s: Shelf, i: int, f: Callable[[], None]) -> int:
    if 0 <= i < len(s.items):
        f()
        return s.items[i]  # kept
    return -1


def alias(s: Shelf, other: list[int], i: int) -> int:
    if 0 <= i < len(s.items):
        other.append(1)  # may be the same list: longer, not shorter
        a = s.items[i]  # proven
        other.pop()
        other.pop()
        return a + s.items[i]  # kept
    return -1


def across_yield(s: Shelf, i: int) -> Generator[int, None, None]:
    if 0 <= i < len(s.items):
        yield s.items[i]  # proven
        yield s.items[i]  # kept: who resumes it may have changed the list


def own_across_yield(n: int) -> Generator[int, None, None]:
    mine = [1, 2, 3]
    for i in range(3):
        yield mine[i] + n  # proven: nothing else has the list


async def wait() -> None:
    pass


async def across_await(s: Shelf, i: int) -> int:
    if 0 <= i < len(s.items):
        await wait()
        return s.items[i]  # kept
    return -1


def safe_points(s: Shelf) -> int:
    t = 0
    for k in range(3):  # each pass is a safe point: no code of the program runs there
        for i in range(len(s.items)):
            t += s.items[i] * k  # proven
    return t


def met(xs: list[int], c: bool) -> int:
    n = 0
    if c:
        n = len(xs)
    if n > 0:
        return xs[n - 1]  # proven of what n is on either side
    return -1


def main() -> None:
    s = Shelf([1, 2, 3, 4, 5, 6, 7, 8])
    print(harmless_call(s, 2), shrinking_call(s, 2), shrinking_call_unguarded(s, 2), function_value(s, 1, s.count))
    print(alias(s, [1, 2], 1), list(across_yield(s, 1)), list(own_across_yield(1)), safe_points(s))
    if len(s.items) > 100:  # (never: a coroutine is mentioned to be compiled, and only a host runs one)
        waiting = [across_await(s, 1)]
        print(len(waiting))
    print(met(s.items, True), met(s.items, False), replacing_call(s, 1))


if __name__ == "__main__":
    main()
