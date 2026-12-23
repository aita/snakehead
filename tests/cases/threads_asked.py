"""One question a loop (SPEC.md 5.3 T7, Analysis.find_asks): a loop that shares nothing asks once, before
it, whether another thread reaches a list. The same loops over a list of the thread's own and over one
that another thread shortens and lengthens meanwhile: each read gives an element or an IndexError. Loops
that share the list on the way (a field's store, a call that stores, a closure's cell, a thread's
start) ask at each operation."""
import threading
from threading import Event, Thread


class Cell:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def __init__(self) -> None:
        self.xs: list[int] = []
        self.table: dict[int, int] = {}
        self.cells: dict[int, Cell] = {}
        self.stop = False
        self.count = 0
        self.began = Event()


SHARED = Box()
CELLS: list[Cell] = [Cell(0)]


def total(xs: list[int]) -> int:
    t = 0
    n = len(xs)
    for i in range(n):
        t += xs[i]
    for x in xs:
        t += x
    for i in range(len(xs)):
        xs[i] = xs[i] + 1
        xs[i] += 1
    k = 0
    while k < len(xs):
        t += xs[k] * xs[-1]
        k += 1
    return t


def nested(cells: list[Cell]) -> int:
    t = 0
    n = len(cells)
    for i in range(n):
        a = cells[i]
        for j in range(i + 1, n):
            b = cells[j]
            a.v += 1
            t += a.v * b.v % 7
    return t


def tolerant(xs: list[int], rounds: int) -> tuple[int, int]:
    """Reads under a bound that the other thread breaks: a value it put there, or IndexError."""
    good = 0
    bad = 0
    for _ in range(rounds):
        n = len(xs)
        try:
            for i in range(n):
                if xs[i] != 7:
                    bad += 1
                good += 1
        except IndexError:
            good += 1
        try:
            for i in range(n):
                xs[i] = 7
        except IndexError:
            good += 1
        for x in xs:
            if x != 7:
                bad += 1
    return (min(good, 1), bad)


def shorten(box: Box) -> None:
    xs = box.xs
    while not box.stop:
        while len(xs) > 3:
            xs.pop()
        for _ in range(60):
            xs.append(7)
        box.count += 1
        box.began.set()


def give(xs: list[int]) -> None:
    SHARED.xs = xs


def give_deeper(xs: list[int], really: bool) -> None:
    if really:
        give(xs)


def shares_by_field(own: list[int], go: Event) -> int:
    """The list is the thread's own as the loop starts, and shared by its first step."""
    good = 0
    for i in range(len(own)):
        if i == 0:
            SHARED.xs = own
            go.set()
        try:
            if own[i] == 7:
                good += 1
        except IndexError:
            good += 1
    return good


def shares_by_call(own: list[int], go: Event) -> int:
    good = 0
    for i in range(len(own)):
        give_deeper(own, i == 0)
        if i == 0:
            go.set()
        try:
            if own[i] == 7:
                good += 1
        except IndexError:
            good += 1
    return good


def shares_by_start(own: list[int]) -> int:
    good = 0
    done: list[Thread] = []
    for i in range(len(own)):
        if i == 0:
            t = Thread(target=clear_slowly, args=(own,))
            t.start()
            done.append(t)
        try:
            if own[i] == 7:
                good += 1
        except IndexError:
            good += 1
    for t in done:
        t.join()
    return good


def clear_slowly(xs: list[int]) -> None:
    while len(xs) > 0:
        xs.pop()


def shares_by_closure(own: list[int]) -> int:
    def drain() -> None:
        while len(own) > 0:
            own.pop()

    good = 0
    t = Thread(target=drain)
    for i in range(len(own)):
        if i == 0:
            t.start()
        try:
            if own[i] == 7:
                good += 1
        except IndexError:
            good += 1
    t.join()
    return good


def tables(d: dict[int, int], names: dict[str, int], cells: dict[int, Cell], out: list[int], n: int) -> int:
    """Each operation that takes the answer, on dicts of the thread's own or shared ones."""
    t = 0
    for i in range(n):
        d[i % 50] = d.get(i % 50, 0) + i
        d[i % 50] += 1
        names[str(i % 7)] = names.get(str(i % 7), 0) + 1
        if i % 60 in d:
            t += d[i % 60] % 5
        if i % 60 not in d:
            t += 1
        c = cells.get(i % 9)
        if c is not None:
            t += c.v
        out.append(i)
        out.append(d[i % 50] % 3)
        t += out.pop()
        if len(out) > 20:
            t += out.pop(0)
    return t


def fill(box: Box, n: int) -> None:
    for i in range(n):
        box.table[i % 50] = i


def shares_a_dict(own: dict[int, int], go: Event) -> int:
    """The dict is shared by the loop's first step, and another thread takes its keys out."""
    good = 0
    for i in range(1500):
        if i == 0:
            SHARED.table = own
            go.set()
        own[i] = 7
        if own.get(i, 7) == 7:
            good += 1
        if i in own or good > 0:
            good += 1
    return good


def take_out(go: Event) -> None:
    go.wait()
    d = SHARED.table
    for _ in range(3):
        for i in range(1500):
            d.pop(i, 0)


def shares_and_grows(own: list[int], go: Event) -> int:
    for i in range(1500):
        if i == 0:
            SHARED.xs = own
            go.set()
        own.append(7)
    return len(own)


def grow(go: Event) -> None:
    go.wait()
    xs = SHARED.xs
    for _ in range(1500):
        xs.append(7)


def drain_when(go: Event) -> None:
    go.wait()
    xs = SHARED.xs
    while len(xs) > 0:
        xs.pop()


def with_drain(which: int) -> int:
    go = Event()
    t = Thread(target=drain_when, args=(go,))
    t.start()
    own = [7] * 1500
    good = shares_by_field(own, go) if which == 0 else shares_by_call(own, go)
    t.join()
    return good


def main() -> None:
    print(total([1, 2, 3, 4]), total([]))
    print(nested([Cell(i) for i in range(20)]))
    SHARED.xs = [7] * 60
    shared = SHARED.xs
    t = Thread(target=shorten, args=(SHARED,))
    t.start()
    SHARED.began.wait()
    print(tolerant(shared, 60))
    SHARED.stop = True
    t.join()
    print(SHARED.count > 0, set(shared))
    print(total(shared) > 0, nested(CELLS))
    d: dict[int, int] = {}
    names: dict[str, int] = {}
    cells = {1: Cell(1), 4: Cell(4)}
    print(tables(d, names, cells, [], 700), len(d), names)
    SHARED.table = {}
    SHARED.cells = cells
    SHARED.xs = []
    t = Thread(target=fill, args=(SHARED, 3000))
    t.start()
    print(tables(SHARED.table, names, cells, SHARED.xs, 700) > 0)
    t.join()
    print(len(SHARED.table), len(SHARED.xs))
    for _ in range(3):
        go = Event()
        t = Thread(target=take_out, args=(go,))
        t.start()
        print(shares_a_dict({}, go))
        t.join()
        go = Event()
        t = Thread(target=grow, args=(go,))
        t.start()
        shares_and_grows([], go)
        t.join()
        print(len(SHARED.xs))
        print(with_drain(0), with_drain(1), shares_by_start([7] * 1500), shares_by_closure([7] * 1500))


if __name__ == "__main__":
    main()
