"""Classes whose objects another thread comes to, each by its own way, and some that none comes to (Thread_types).

A class wrongly taken for one of the second kind ends the program when an object of it is shared."""

from collections.abc import Callable
from dataclasses import dataclass
from threading import Lock, Thread


class Own:
    """No thread but the one that makes it has one."""

    def __init__(self, x: float, n: int) -> None:
        self.x = x
        self.y = 0.0
        self.n = n
        self.name = "own"
        self.next: Own | None = None


class OwnBelow(Own):
    def __init__(self, x: float, n: int, more: list[int]) -> None:
        super().__init__(x, n)
        self.more = more


@dataclass
class OwnData:
    a: int
    b: str


class Given:
    def __init__(self, n: int) -> None:
        self.n = n


class InField:
    def __init__(self, n: int) -> None:
        self.n = n


class Holds:
    def __init__(self, n: int) -> None:
        self.field = InField(n)


class InGlobal:
    def __init__(self, n: int) -> None:
        self.n = n


class Base:
    def __init__(self) -> None:
        self.b = 1


class Below(Base):
    """Given as a Base."""

    def __init__(self, n: int) -> None:
        super().__init__()
        self.inner = InBelow(n)


class InBelow:
    def __init__(self, n: int) -> None:
        self.n = n


class Captured:
    def __init__(self, n: int) -> None:
        self.n = n


class Bound:
    def __init__(self, n: int) -> None:
        self.n = n

    def go(self) -> None:
        with lock:
            self.n += 1


class InBox:
    def __init__(self, n: int) -> None:
        self.n = n


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item


class CapturedLater:
    """In a function value that an object given to a thread keeps."""

    def __init__(self, n: int) -> None:
        self.n = n


class Later:
    def __init__(self) -> None:
        self.then: Callable[[], int] | None = None


class MadeThere:
    """Made by a thread, and left in a list that the main thread reads."""

    def __init__(self, n: int) -> None:
        self.n = n


class RunsArgument:
    def __init__(self, n: int) -> None:
        self.n = n


class Runs(Thread):
    def __init__(self, arg: RunsArgument) -> None:
        super().__init__()
        self.arg = arg

    def run(self) -> None:
        with lock:
            self.arg.n += 1


lock = Lock()
table: dict[str, list[InGlobal]] = {}
made: list[MadeThere] = []


def own_work(n: int) -> int:
    first = OwnBelow(1.0, 2**62 + n, [n])
    last: Own = first
    for i in range(50):
        new: Own = Own(i * 0.5, i)
        if i % 2 == 1:
            new = OwnBelow(i * 0.5, i, [i])
        last.next = new
        last = new
        last.y += last.x
        last.name = f"own{i}"
        last.n += 2**61
        last.n -= 2**61
    total = 0
    at: Own | None = first
    while at is not None:
        total += at.n + int(at.x + at.y) + len(at.name)
        at = at.next
    data = OwnData(n, "b")
    data.a += 1
    return total + data.a + (1 if data == OwnData(n + 1, "b") else 0)


def work(
    g: Given, h: Holds, b: Base, box: Box[InBox], later: Later, out: list[int]
) -> None:
    total = own_work(3)
    with lock:
        g.n += 1
        h.field.n += 1
        table["a"][0].n += 1
        if isinstance(b, Below):
            b.inner.n += 1
        box.item.n += 1
        then = later.then
        if then is not None:
            total += then()
        made.append(MadeThere(g.n))
        out.append(total)


def main() -> None:
    table["a"] = [InGlobal(0)]
    g = Given(0)
    h = Holds(0)
    b_made = Below(0)
    b: Base = b_made
    box = Box(InBox(0))
    later = Later()
    held = CapturedLater(5)
    later.then = lambda: held.n
    c = Captured(0)
    bound = Bound(0)
    arg = RunsArgument(0)
    out: list[int] = []

    def with_captured() -> None:
        with lock:
            c.n += 1

    threads: list[Thread] = [Thread(target=with_captured) for _ in range(2)]
    threads += [Thread(target=bound.go) for _ in range(2)]
    for _ in range(2):
        threads.append(Runs(arg))
    threads += [Thread(target=work, args=(g, h, b, box, later, out)) for _ in range(3)]
    for t in threads:
        t.start()
    mine = own_work(3)
    for t in threads:
        t.join()
    print(
        g.n, h.field.n, table["a"][0].n, b_made.inner.n, box.item.n, c.n, bound.n, arg.n
    )
    print(sorted(m.n for m in made), out == [mine + 5] * 3)


main()
