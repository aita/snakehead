"""A generator's loop over a shared list or dict, whose elements another thread replaces all the time: the
element the loop's test read is kept until the body has it. And a comparison that gives the list
it walks to another thread."""

from collections.abc import Iterator
from threading import Event, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.twice = 2 * v


class Box:
    def __init__(self) -> None:
        self.xs: list[Node] = [Node(i) for i in range(20)]
        self.d: dict[int, Node] = {i: Node(i) for i in range(20)}
        self.made = 0


BOX = Box()
DONE = Event()
ROUNDS = 40


def of_list(b: Box) -> Iterator[Node]:
    for n in b.xs:
        b.made = len([n.v, 1])
        yield n


def of_values(b: Box) -> Iterator[Node]:
    for n in b.d.values():
        b.made = len([n.v, 1])
        yield n


def of_items(b: Box) -> Iterator[Node]:
    for k, n in b.d.items():
        b.made = len([k, 1])
        yield n


def replace() -> None:
    k = 0
    while not DONE.is_set():
        k += 1
        BOX.xs[k % 20] = Node(k)
        BOX.d[k % 20] = Node(k)


def walk(bad: list[str]) -> None:
    for _ in range(ROUNDS):
        for n in of_list(BOX):
            if n.twice != 2 * n.v:
                bad.append("list")
        for n in of_values(BOX):
            if n.twice != 2 * n.v:
                bad.append("values")
        for n in of_items(BOX):
            if n.twice != 2 * n.v:
                bad.append("items")


class Held:
    def __init__(self) -> None:
        self.keys: list[Key] = []


HELD = Held()
GIVEN = Event()
OVER = Event()


class Key:
    def __init__(self, n: int, own: list[Key]) -> None:
        self.n = n
        self.own = own

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Key):
            return False
        if self.n == 5 or other.n == 5:
            HELD.keys = self.own
            GIVEN.set()
        return self.n == other.n


def shorten() -> None:
    while not OVER.is_set():
        if GIVEN.is_set():
            xs = HELD.keys
            for i in range(len(xs) // 2):
                xs[i] = Key(1000 + i, xs)
                xs.append(Key(2000 + i, xs))
                xs.pop()


def compare() -> int:
    found = 0
    t = Thread(target=shorten)
    t.start()
    for _ in range(ROUNDS):
        xs: list[Key] = []
        for i in range(200):
            xs.append(Key(i, xs))
        wanted = Key(199, xs)
        if wanted in xs:
            found += 1
        found += xs.count(Key(198, xs))
        if xs.index(Key(197, xs)) == 197:
            found += 1
    OVER.set()
    t.join()
    return found


def main() -> None:
    bad: list[str] = []
    t = Thread(target=replace)
    t.start()
    walk(bad)
    DONE.set()
    t.join()
    print(len(bad), bad[:3])
    print(compare() == 3 * ROUNDS)


if __name__ == "__main__":
    main()
