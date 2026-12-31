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
    held: dict[int, Leaf] = {}
    for r in range(rounds):
        # taken out of one, and put back sixteen rounds later
        slot = slots[r % 32]
        taken = slot.leaf
        slot.leaf = None
        if taken is not None:
            held[r % 32] = taken
        back = (r + 16) % 32
        if back in held:
            leaf = held.pop(back)
            check(leaf)
            slots[back].leaf = leaf
    for i in held:
        slots[i].leaf = held[i]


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
