# snakehead: mode=python
# Counters (field_counters.py) as code that knows no types meets them: read by name, copied, compared, stored in containers of
# Any; and those that it stores into, which are ints of any size.
import copy
from dataclasses import dataclass


class Hits:
    def __init__(self):
        self.seen: int = 0
        self.left: int = 2**47
        self.poked: int = 0
        self.named: int = 0

    def hit(self):
        self.seen += 1
        self.left -= 256
        self.poked += 1
        self.named += 1


@dataclass
class Row:
    count: int = 0

    def add(self):
        self.count += 1


def read(o):
    print(o.seen, o.left, o.seen + 2**63, o.left * o.left, type(o.seen).__name__, getattr(o, "seen"), hasattr(o, "seen"))
    print({o.seen: "k"}, [o.left], o.seen == 3, o.seen in (3, 4), f"{o.left:>20}")


def poke(o):
    o.poked = 2**70
    o.named = -(2**65)


def main():
    h = Hits()
    for _ in range(3):
        h.hit()
    read(h)
    poke(h)
    h.hit()
    print(h.seen, h.poked, h.named)
    a: Hits = copy.copy(h)
    b: Hits = copy.deepcopy(h)
    a.hit()
    b.seen = 2**40
    b.hit()
    print(h.seen, a.seen, b.seen, a.left, b.left, a.poked, b.named)
    r = Row(2**62 - 1)
    r.add()
    r.add()
    print(r, Row() == r)
    boxes = [h.seen, h.left, h]
    boxes[0] += 1
    boxes[2].hit()
    print(boxes[:2], h.seen)


main()
