"""A call that may stop the thread keeps the caller's references in its frame, whatever it is a call of
(Effects.func_steps, meth_steps, virtual_steps): a function, a method, one through a base class, a
property, super(), __getitem__, __bool__, __contains__, a with statement, Thread.join(). None of these
allocates, so only the stop is why. Each round a list is held by such a call alone while another
thread allocates, so that the shared heap's collector runs; then others take its memory if it was let go."""

from threading import Event, Lock, RLock, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def __init__(self) -> None:
        self.held: list[Node] = []


GATE = Lock()
AGAIN = RLock()
ROUNDS = 12
BOX = Box()
EMPTY: list[Node] = []


def make(n: int, base: int) -> list[Node]:
    return [Node(base + i) for i in range(n)]


def total(xs: list[Node]) -> int:
    t = 0
    for x in xs:
        t += x.v
    return t


class Base:
    def wait(self) -> None:
        pass


class Waits(Base):
    def wait(self) -> None:
        GATE.acquire()
        GATE.release()


class Spins(Base):
    def __init__(self) -> None:
        self.sum = 0.0

    def wait(self) -> None:
        t = 0.0
        while GATE.locked():
            t += 0.5
        self.sum = t

    @property
    def done(self) -> bool:
        AGAIN.acquire()
        AGAIN.release()
        GATE.acquire()
        GATE.release()
        return True

    def __getitem__(self, i: int) -> int:
        GATE.acquire()
        GATE.release()
        return i

    def __bool__(self) -> bool:
        GATE.acquire()
        GATE.release()
        return True

    def __contains__(self, i: int) -> bool:
        GATE.acquire()
        GATE.release()
        return i > 0


class Above(Waits):
    def wait(self) -> None:
        super().wait()


def fill() -> None:
    BOX.held = make(200, 7)


def by_acquire() -> list[Node]:
    """(In each of these the list is in nothing but this function's local while the thread waits.)"""
    xs = BOX.held
    BOX.held = EMPTY
    GATE.acquire()
    GATE.release()
    return xs


def by_method(b: Base) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    b.wait()
    return xs


def by_property(s: Spins) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    return xs if s.done else EMPTY


def by_index(s: Spins) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    n = s[3]
    return xs if n == 3 else EMPTY


def by_truth(s: Spins) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    return xs if s else EMPTY


def by_contains(s: Spins) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    return xs if 5 in s else EMPTY


def by_join(t: Thread) -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    t.join()
    return xs


def by_with() -> list[Node]:
    xs = BOX.held
    BOX.held = EMPTY
    with GATE:
        pass
    with AGAIN:
        pass
    return xs


def churn(n: int) -> None:
    """Shared objects made and let go, so that cycles of the shared heap run."""
    b = Box()
    SHARED.append(b)
    for i in range(n):
        b.held = make(200, i)
    SHARED.clear()


SHARED: list[Box] = []


def held_up(started: Event, n: int) -> None:
    """Holds the gate while it allocates: whoever asks for it waits through some cycles."""
    with GATE:
        started.set()
        churn(n)


def main() -> None:
    want = total(make(200, 7))
    waits = Waits()
    spins = Spins()
    above = Above()
    bad: list[str] = []
    for r in range(2):
        for which in range(10):
            fill()
            started = Event()
            t = Thread(target=held_up, args=(started, ROUNDS))
            t.start()
            started.wait()
            if which == 0:
                xs = by_acquire()
            elif which == 1:
                xs = by_method(waits)
            elif which == 2:
                xs = by_method(spins)
            elif which == 3:
                xs = by_method(above)
            elif which == 4:
                xs = by_property(spins)
            elif which == 5:
                xs = by_index(spins)
            elif which == 6:
                xs = by_truth(spins)
            elif which == 7:
                xs = by_contains(spins)
            elif which == 8:
                xs = by_join(t)
            else:
                xs = by_with()
            ys = make(200, 1000)
            got = total(xs)
            if got != want or len(ys) != 200:
                bad.append(f"round {r}, {which}: {got} for {want}")
            t.join()
    print(bad)


if __name__ == "__main__":
    main()
