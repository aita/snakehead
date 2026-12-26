# Fields that only count: constants stored, += and -= of small ones. They are machine integers with a test at each step
# (Semantic.Field_ranges.counters); one with another store beside is an int of any size.
from __future__ import annotations

from collections.abc import Callable


class Tally:
    start = 5

    def __init__(self) -> None:
        self.up = 0
        self.down = 0
        self.both = -1
        self.high = 2**48 - 1
        self.low = -(2**48) + 1
        self.past = 2**62          # (too near the end: an int)
        self.edge = 2**62 - 1      # (and this)
        self.longest = 0
        self.longer = 0
        self.shifted = 1
        self.given = 0
        self.summed = 0
        self.fixed = 2**62 - 1

    def step(self) -> None:
        self.up += 1
        self.down -= 1
        self.both += 3
        self.both -= 5
        self.high += 256
        self.low -= 256
        self.past += 1
        self.edge += 1
        self.longest += 256
        self.longest += -256
        self.longest -= -256
        self.longer += 257
        self.shifted <<= 1
        self.given += 1
        self.summed = self.summed + 1

    def reset(self) -> None:
        self.up = 0
        self.both = 2**40


class More(Tally):
    def __init__(self) -> None:
        super().__init__()
        self.up += 2
        self.own = -(2**40)

    def step(self) -> None:
        super().step()
        self.own += 0
        self.own -= 0
        self.up += 1 + 1


def show(t: Tally) -> None:
    print(t.up, t.down, t.both, t.high, t.low, t.past, t.edge, t.longest, t.longer, t.shifted, t.given, t.summed, t.fixed)


def uses(t: Tally) -> None:
    """What is read of a counter, where the result leaves 62 or 64 bits too."""
    print(t.up + 2**62, t.down - 2**62, t.high * t.high, t.high * 2**20, -t.low, abs(t.low), t.low**2)
    print(t.down // 7, t.down % 7, divmod(t.low, 1000), t.up << 62, t.low >> 3, t.high & 255, ~t.down, t.up ^ -1)
    print(t.up < 2**70, t.down > -(2**70), t.high == 2**48 - 1, t.up == 1.0, t.high / 3, float(t.low))
    print(min(t.up, t.down), max(t.high, 2**63), sum([t.up, t.down]), f"{t.high:,} {t.low:x}", str(t.down), hash(t.low), bool(t.up))
    d = {t.up: "up", t.high: "high"}
    d[t.up] += "!"
    print(d, [t.up, t.high], (t.low, t.up), "abc"[t.up % 3], [0] * (t.up % 5), "ab" * (t.up % 3))
    n = t.high
    n *= 2**30
    print(n, n - t.high, isinstance(t.up, int))


def give(t: Tally, n: int) -> None:
    t.given = n


class Node:
    made = 0

    def __init__(self, left: Node | None) -> None:
        self.left = left
        self.visits = 0


def visit(n: Node | None) -> int:
    seen = 0
    while n is not None:
        n.visits += 1
        seen += n.visits
        n = n.left
    return seen


def main() -> None:
    t = Tally()
    m = More()
    for _ in range(100):
        t.step()
        m.step()
    show(t)
    show(m)
    print(m.own)
    uses(t)
    uses(m)
    give(t, 2**80)
    t.step()
    t.reset()
    show(t)
    count: Callable[[], int] = lambda: t.up + t.down
    t.up += 1
    print(count())
    tail = Node(None)
    top = Node(Node(tail))
    print(visit(top), visit(top), visit(tail), top.visits, tail.visits)


main()
