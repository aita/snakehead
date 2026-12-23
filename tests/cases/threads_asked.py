"""One question a loop (SPEC.md 5.3 T7, Analysis.find_asks): a loop that shares nothing asks once, before
it, whether another thread reaches a list. The same loops over a list of the thread's own and over one
that another thread shortens and lengthens meanwhile: each read gives an element or an IndexError. Loops
that share the list on the way (a field's store, a call that stores, a closure's cell, a thread's
start) ask at each operation."""
import threading
from threading import Event, Thread


class Box:
    def __init__(self) -> None:
        self.xs: list[int] = []
        self.stop = False
        self.count = 0


class Cell:
    def __init__(self, v: int) -> None:
        self.v = v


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
    print(tolerant(shared, 60))
    SHARED.stop = True
    t.join()
    print(SHARED.count > 0, set(shared))
    print(total(shared) > 0, nested(CELLS))
    for _ in range(3):
        print(with_drain(0), with_drain(1), shares_by_start([7] * 1500), shares_by_closure([7] * 1500))


if __name__ == "__main__":
    main()
