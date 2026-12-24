"""Which stores of a loop may share a list, by the types alone (Analysis.carries). A loop that stores an
item asks of its list of items once, as no list is reached from an item. Loops that store what may hold the
list (an object of a class below the field's, one whose base holds it, one that holds it deeper) ask
at each operation, and another thread takes the elements out meanwhile."""

from threading import Thread
from time import sleep


class Item:
    def __init__(self, n: int) -> None:
        self.n = n


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n


class Bag(Shape):
    """A Shape that holds a list: a field of type Shape may refer to one."""

    def __init__(self, items: list[Item]) -> None:
        super().__init__(0)
        self.items = items


class SmallBag(Bag):
    """It holds the list in its base's field."""

    def __init__(self, items: list[Item]) -> None:
        super().__init__(items)
        self.small = True


class Link:
    """A chain, whose class refers to itself."""

    def __init__(self, bag: SmallBag | None, below: "Link | None") -> None:
        self.bag = bag
        self.below = below


class World:
    def __init__(self) -> None:
        self.last = Item(0)
        self.shape = Shape(0)
        self.small: SmallBag | None = None
        self.link = Link(None, None)
        self.pairs: list[tuple[int, Link]] = []
        self.any: object = None
        self.ready = 0  # the turn whose list is shared: a plain store, as a call would make the loop ask


WORLD = World()


def picks(items: list[Item]) -> int:
    """Stores items: the list is asked of once."""
    t = 0
    for i in range(len(items)):
        WORLD.last = items[i]
        t += WORLD.last.n
    for item in items:
        WORLD.last = item
        t += len(items)
    return t


def by_subclass(items: list[Item], bag: Bag, turn: int) -> int:
    good = 0
    for i in range(len(items)):
        if i == 0:
            WORLD.shape = bag
            WORLD.ready = turn
        try:
            good += 1 if items[i].n >= 0 else 0
        except IndexError:
            good += 1
    return good


def by_base(items: list[Item], bag: SmallBag, turn: int) -> int:
    good = 0
    for i in range(len(items)):
        if i == 0:
            WORLD.small = bag
            WORLD.ready = turn
        try:
            good += 1 if items[i].n >= 0 else 0
        except IndexError:
            good += 1
    return good


def deeper(items: list[Item], link: Link, turn: int) -> int:
    good = 0
    for i in range(len(items)):
        if i == 0:
            WORLD.pairs.append((1, link))
            WORLD.ready = turn
        try:
            good += 1 if items[i].n >= 0 else 0
        except IndexError:
            good += 1
    return good


def by_object(items: list[Item], bag: Bag, turn: int) -> int:
    good = 0
    for i in range(len(items)):
        if i == 0:
            WORLD.any = bag
            WORLD.ready = turn
        try:
            good += 1 if items[i].n >= 0 else 0
        except IndexError:
            good += 1
    return good


def grid(rows: list[list[Item]]) -> int:
    """An inner loop's list is assigned in the outer one: the inner one asks."""
    t = 0
    for y in range(len(rows)):
        row = rows[y]
        for x in range(len(row)):
            WORLD.last = row[x]
            t += WORLD.last.n * y
    return t


def found(which: int) -> list[Item]:
    if which == 0:
        shape = WORLD.shape
        return shape.items if isinstance(shape, Bag) else []
    if which == 1:
        small = WORLD.small
        return small.items if small is not None else []
    if which == 2:
        below = WORLD.pairs[-1][1].below
        bag = below.bag if below is not None else None
        return bag.items if bag is not None else []
    held = WORLD.any
    return held.items if isinstance(held, Bag) else []


def drain(which: int, turn: int) -> None:
    while WORLD.ready != turn:
        sleep(0)
    items = found(which)
    while len(items) > 0:
        items.pop()


def main() -> None:
    items = [Item(i) for i in range(50)]
    print(picks(items), grid([items, items, []]))
    for round_ in range(3):
        for which in range(4):
            turn = round_ * 4 + which + 1
            t = Thread(target=drain, args=(which, turn))
            t.start()
            own = [Item(i) for i in range(2000)]
            bag = SmallBag(own)
            if which == 0:
                good = by_subclass(own, bag, turn)
            elif which == 1:
                good = by_base(own, bag, turn)
            elif which == 2:
                good = deeper(own, Link(None, Link(bag, None)), turn)
            else:
                good = by_object(own, bag, turn)
            t.join()
            print(round_, which, good, len(own))


main()
