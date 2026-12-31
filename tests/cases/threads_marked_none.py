# SPDX-License-Identifier: MIT
"""Threads that take objects out of shared ones and leave None there while the shared heap is marked (docs/design/threads-gc.md section
20): what None is stored over is held by a thread alone from then on, and is not freed. A long list keeps the marking busy meanwhile."""
import threading


class Leaf:
    def __init__(self, n: int) -> None:
        self.n = n
        self.text = f"leaf {n}"


class Slot:
    def __init__(self, n: int) -> None:
        self.leaf: Leaf | None = Leaf(n)


MANY = [Slot(i) for i in range(600)]
SLOTS = [[Slot(i) for i in range(32)] for _ in range(3)]
WRONG: list[str] = []


def check(leaf: Leaf) -> None:
    if leaf.text != f"leaf {leaf.n}":
        WRONG.append("a leaf")


def move(shared: list[Slot], rounds: int) -> None:
    slots = [slot for slot in shared]
    held: list[Leaf | None] = [None for _ in range(32)]
    for r in range(rounds):
        # taken out of one, and put back sixteen rounds later
        slot = slots[r % 32]
        held[r % 32] = slot.leaf
        slot.leaf = None
        back = (r + 16) % 32
        leaf = held[back]
        if leaf is not None:
            check(leaf)
            slots[back].leaf = leaf
            held[back] = None
    for i, leaf in enumerate(held):
        if leaf is not None:
            slots[i].leaf = leaf


threads = [threading.Thread(target=move, args=(slots, 1500)) for slots in SLOTS]
for t in threads:
    t.start()
for t in threads:
    t.join()
left = 0
for slots in SLOTS:
    for slot in slots:
        if slot.leaf is not None:
            check(slot.leaf)
            left += 1
print(WRONG[:3], left, len(MANY))
