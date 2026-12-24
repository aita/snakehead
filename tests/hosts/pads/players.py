"""Host classes as containers (pads.hpp): len(), indexes as a list's, loops, `in`, truth.

Under tests/corpus_test.py --stress every safe point collects: what a loop holds (the container, an
item the host made for it) has to be in a root while the body allocates.
"""
from __future__ import annotations

from pads import Axes, NamedPads, Names, Odd, Pad, Pads, Plain, Seats, Slots

from snakehead.pragma import noalloc


def index(pads: Pads, i: int) -> str:
    try:
        return f"{i}: {pads[i].id}"
    except IndexError as e:
        return f"{i}: IndexError: {e}"


@noalloc
def sum_x(pads: Pads) -> float:
    total = 0.0
    for pad in pads:
        total += pad.x
    return total


def garbage(n: int) -> int:
    return len([str(i) for i in range(n)])


def ports(n: int) -> Pads:
    pads = Pads()
    for i in range(n):
        pads.plug(Pad(i + 1, i * 1.5))
    return pads


class Team(NamedPads):
    """A script class deriving from a host container, with no special methods of its own."""

    def __init__(self, name: str) -> None:
        super().__init__()
        self.name = name

    def ids(self) -> list[int]:
        return [p.id for p in self]


class Deck(Slots):
    """One that takes the host class's constructor over."""

    def last(self) -> int:
        return self[-1].id


class Squad(Pads):
    """Methods with the names of the host's C++ ones, and of an eq() it does not have, are its own."""

    def len(self) -> str:
        return "squad"

    def at(self, i: int) -> int:
        return -i

    def eq(self, other: Squad) -> bool:
        return True

    def hash(self) -> int:
        return 1


class Room:
    def __init__(self) -> None:
        self.pads = ports(3)

    def swap(self) -> int:
        """The container the loop walks is let go of in the body: the loop holds it."""
        total = 0
        for pad in self.pads:
            self.pads = Pads()
            total += garbage(20) + pad.id
        return total


def basics() -> None:
    pads = ports(3)
    print(len(pads), len(Pads()), bool(pads), bool(Pads()), "some" if pads else "none", not pads)
    print([index(pads, i) for i in (0, 2, 3, -1, -3, -4)])
    print(index(pads, 2**70), index(pads, -(2**70)))
    p2 = pads[1] if len(pads) > 1 else Pad()
    print(p2.id, p2.x, pads[1].id, pads[-2].id)
    pads[0].x = 10.0
    print(sum_x(pads))
    for pad in pads:
        if pad.id == 2:
            continue
        print(pad.id, pad.x)
        if pad.id == 3:
            break
    print(p2 in pads, Pad(2) in pads, p2 not in pads, p2 in Pads())


def changing() -> None:
    pads = ports(4)
    seen: list[int] = []
    for pad in pads:   # shorter as the loop goes: it ends early
        seen.append(pad.id)
        pads.unplug()
    print(seen, len(pads))
    for pad in pads:   # longer: it goes on
        if len(pads) < 6:
            pads.plug(Pad(pad.id * 10))
        seen.append(pad.id)
    print(seen)
    for a in pads:   # one loop in another over the same container
        for b in pads:
            if a.id > b.id > 1:
                print(a.id, b.id, end=" ")
    print()


def as_iterable() -> None:
    pads = ports(3)
    print([p.id * 2 for p in pads if p.id != 2], {p.id: p.x for p in pads})
    print([p.id for p in list(pads)], sum(p.id for p in pads), max(p.x for p in pads))
    print(any(p.id == 3 for p in pads), all(p.id < 3 for p in pads))
    for i, p in enumerate(pads):
        print(i, p.id, end=" ")
    for i, p in enumerate(pads, start=5):
        print(i, p.id, end=" ")
    print()
    print(sorted(Axes(), reverse=True), sum(Axes(), 0.0), min(Names()), ",".join(Names()))


def made_as_asked() -> None:
    """Items the host makes at each at(): each in a root while the body allocates."""
    slots = Slots(6)
    total = 0.0
    for s in slots:
        n = garbage(30)
        total += s.x * n
    print(total, slots[4].x, slots[-1].id, slots[0] in slots)
    print([garbage(s.id) + s.id for s in slots], [s.x for s in list(slots)])
    for s in slots:
        for t in Slots(s.id):
            total += garbage(3) + t.x + s.x
    print(total)


def others() -> None:
    names = Names()
    for name in names:
        print(name + "!", end=" ")
    print(names[0], names[-1], "right" in names, "up" in names)
    axes = Axes()
    print([a for a in axes], 0.5 in axes, 1 in axes)
    axes.break_at(2)
    got: list[float] = []
    try:
        for a in axes:
            got.append(a)
    except ValueError as e:
        print("ValueError:", e, got)
    try:
        print(axes[2])
    except ValueError as e:
        print("ValueError:", e)
    seats = Seats()
    seats.sit(Pad(9))
    print([s.id if s is not None else None for s in seats], None in seats)
    first = seats[0]
    if first is not None:
        print(first.id, first in seats)
    try:
        print(len(Odd()))
    except ValueError as e:
        print("ValueError:", e)
    plain = Plain()
    print(plain.len(), plain.at(3))


def claimed() -> None:
    """at() claimed @noraise: an index out of range is this program's error, which it may catch."""
    names, seats = Names(), Seats()
    for i in (2, 3, -4):
        try:
            print(names[i], end=" ")
            print(seats[i] is None)
        except IndexError as e:
            print("IndexError:", e)
    print([n for n in names], len(seats))


def squads() -> None:
    a, b = Squad(), Squad()
    a.plug(Pad(1))
    print(a.len(), a.at(3), a.eq(b), a.hash(), len(a), a[0].id, [p.id for p in a], len(b))
    print([a] == [b], [a] == [a], (a, 1) == (b, 1), b in [a], [b, a].index(a), [a, b].count(b))


def main() -> None:
    basics()
    changing()
    as_iterable()
    made_as_asked()
    others()
    team = Team("red")
    print(len(team), bool(team))
    team.plug(Pad(4))
    team.plug(Pad(5))
    print(team.name, len(team), team.ids(), team[-1].id, team.total(), sum_x(team))
    claimed()
    squads()
    print(Room().swap(), garbage(5))
    print([Deck(n).last() for n in range(1, 4)], len(Deck()))
    print(ports(2)[2].id)   # IndexError, uncaught


if __name__ == "__main__":
    main()
