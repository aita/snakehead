# A dict that changes inside a loop over it because the runtime runs code of the program there: a generator resumed, a method of
# an object's, a function given: nothing after the loop runs.
from collections.abc import Callable, Generator


def grow(d: dict[int, str]) -> None:
    d[len(d) + 1000] = "new"


def grower(d: dict[int, str]) -> Generator[int, None, None]:
    grow(d)
    yield 1
    yield 2


class Writer:
    def __init__(self, d: dict[int, str]) -> None:
        self.d = d

    def __repr__(self) -> str:
        grow(self.d)
        return "Writer"

    def __eq__(self, o: object) -> bool:
        grow(self.d)
        return self is o

    def __hash__(self) -> int:
        grow(self.d)
        return 1

    def __len__(self) -> int:
        grow(self.d)
        return 1


def by_next(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += next(g, 0)
    print("after next", t)


def by_send(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += g.send(None)
    print("after send", t)


def by_sum(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += sum(g)
    print("after sum", t)


def by_list(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += len(list(g))
    print("after list", t)


def by_any(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += any(i > 5 for i in g)
    print("after any", t)


def by_in(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += 7 in set(g)
    print("after in_", t)


def by_join(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += len(",".join(str(i) for i in g))
    print("after join", t)


def by_extend(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    xs: list[int] = []
    for k in d:
        xs.extend(list(g))
    print("after extend", t)


def by_max(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += max(g)
    print("after max_", t)


def by_unpack(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        a, b = g
        t += a + b
    print("after unpack", t)


def by_sorted(d: dict[int, str], g: Generator[int, None, None]) -> None:
    t = 0
    for k in d:
        t += len(sorted(g))
    print("after sorted_", t)


def by_text(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        t += len(str(w))
    print("after text", t)


def by_shown(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        t += len(f"{w}")
    print("after shown", t)


def by_shown_list(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        t += len(repr([w]))
    print("after shown_list", t)


def by_equal(d: dict[int, str], w: Writer, other: Writer) -> None:
    t = 0
    for k in d:
        t += w == other
    print("after equal", t)


def by_listed(d: dict[int, str], w: Writer, other: Writer) -> None:
    t = 0
    for k in d:
        t += other in [w]
    print("after listed", t)


def by_keyed(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        t += len({w: 1})
    print("after keyed", t)


def by_length(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        t += len(w)
    print("after length", t)


def by_truth(d: dict[int, str], w: Writer) -> None:
    t = 0
    for k in d:
        if w:
            t += 1
    print("after truth", t)


def by_called(d: dict[int, str], f: Callable[[int], int]) -> None:
    t = 0
    for k in d:
        t += min([2, 1], key=f)
    print("after called", t)


def by_mapped(d: dict[int, str], f: Callable[[int], int]) -> None:
    t = 0
    for k in d:
        t += len(list(map(f, [1])))
    print("after mapped", t)


def main() -> None:
    d = {1: "a", 2: "b"}

    def f(i: int) -> int:
        grow(d)
        return i

    w = Writer(d)
    other = Writer({})
    for i in range(21):
        try:
            if i == 0:
                by_next(d, grower(d))
            elif i == 1:
                by_send(d, grower(d))
            elif i == 2:
                by_sum(d, grower(d))
            elif i == 3:
                by_list(d, grower(d))
            elif i == 4:
                by_any(d, grower(d))
            elif i == 5:
                by_in(d, grower(d))
            elif i == 6:
                by_join(d, grower(d))
            elif i == 7:
                by_extend(d, grower(d))
            elif i == 8:
                by_max(d, grower(d))
            elif i == 9:
                by_unpack(d, grower(d))
            elif i == 10:
                by_sorted(d, grower(d))
            elif i == 11:
                by_text(d, w)
            elif i == 12:
                by_shown(d, w)
            elif i == 13:
                by_shown_list(d, w)
            elif i == 14:
                by_equal(d, w, other)
            elif i == 15:
                by_listed(d, w, other)
            elif i == 16:
                by_keyed(d, w)
            elif i == 17:
                by_length(d, w)
            elif i == 18:
                by_truth(d, w)
            elif i == 19:
                by_called(d, f)
            elif i == 20:
                by_mapped(d, f)
        except RuntimeError as e:
            print(i, e)


main()
