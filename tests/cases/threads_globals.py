"""Module variables assigned by unpacking, by loops and by `with`, read by other threads (T7)."""
from collections.abc import Iterator
from contextlib import contextmanager
from threading import Event, Thread


class Box:
    def __init__(self, n: int) -> None:
        self.n = n
        self.twice = [n, n]


a = Box(1)
b = Box(2)
u = ["one"]
w = ["two"]
pair = (Box(3), "three")
cur = Box(4)
held = Box(5)
count = 0
bad: list[str] = []


def swap() -> None:
    global a, b, u, w
    for i in range(20000):
        a, b = b, Box(i)
        u, w = w, [f"n{i}"]


def loops() -> None:
    global pair, cur, count
    for _ in range(40):
        items = [(Box(i), f"t{i}") for i in range(200)]
        for pair in items:
            pass
        mine = [Box(i) for i in range(200)]
        for cur in mine:
            pass
        for count in range(300):
            pass


@contextmanager
def box(n: int) -> Iterator[Box]:
    yield Box(n)


def withs() -> None:
    global held
    for i in range(3000):
        with box(i) as held:
            pass


def read(stop: Event) -> None:
    while not stop.is_set():
        for x in (a, b, cur, held, pair[0]):
            if x.twice != [x.n, x.n]:
                bad.append(f"{x.n}")
        if len(u) != 1 or len(w) != 1 or not pair[1].startswith("t"):
            bad.append("u")


def main() -> None:
    stop = Event()
    readers = [Thread(target=read, args=(stop,)) for _ in range(2)]
    writers = [Thread(target=swap), Thread(target=loops), Thread(target=withs)]
    for t in readers + writers:
        t.start()
    for t in writers:
        t.join()
    stop.set()
    for t in readers:
        t.join()
    print(bad, a.n, b.n, u, w, pair[1], cur.n, held.n, count)


if __name__ == "__main__":
    main()
