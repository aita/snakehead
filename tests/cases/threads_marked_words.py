# SPDX-License-Identifier: MIT
"""Threads that move references from one shared object to another while the shared heap is marked, which takes no lock of an object whose
references are a word each (docs/design/threads-gc.md section 20): nothing that is still to be had is freed. Beside them a class with a
field of two words, which keeps its lock."""
import threading


class Leaf:
    def __init__(self, n: int) -> None:
        self.n = n
        self.text = f"leaf {n}"
        self.big = n + 2**80


class Slot:
    """Its references: an object or None, another slot, a str, an int that may be an object, a list."""

    def __init__(self, n: int) -> None:
        self.leaf: Leaf | None = Leaf(n)
        self.next: Slot | None = None
        self.text = f"slot {n}"
        self.big = n + 2**70
        self.many: list[Leaf] = [Leaf(n)]


class Mixed:
    def __init__(self, n: int) -> None:
        self.either: int | str = n
        self.leaf = Leaf(n)


class World:
    def __init__(self) -> None:
        self.slots = [Slot(i) for i in range(64)]
        self.mixed = [Mixed(i) for i in range(16)]


WORLD = World()
WRONG: list[str] = []


def check(leaf: Leaf | None) -> None:
    if leaf is None:
        return
    if leaf.text != f"leaf {leaf.n}" or leaf.big != leaf.n + 2**80:
        WRONG.append("a leaf")


def move(w: World, me: int, rounds: int) -> None:
    held: Leaf | None = None
    garbage: list[Leaf] = []
    for r in range(rounds):
        a = w.slots[(r * 7 + me * 13) % 64]
        b = w.slots[(r * 11 + me * 5) % 64]
        # out of one object, through a local alone, and into another
        held, a.leaf = a.leaf, held
        check(held)
        b.leaf, held = held, b.leaf
        check(held)
        after = a.next
        a.next = b if r % 3 else None
        if after is not None and not after.text.startswith("slot"):
            WRONG.append("a slot")
        a.text = f"slot {r}"
        a.big = r + 2**70 if r % 2 else r
        big = b.big
        fine = 0 <= big < 4000 or 2**70 <= big < 2**70 + 4000
        if not fine or not b.text.startswith("slot "):
            WRONG.append("a slot's own")
        a.many = [Leaf(r), b.many[0]] if len(b.many) < 40 else [Leaf(r)]
        check(a.many[-1])
        m = w.mixed[r % 16]
        m.either = f"text {r}" if r % 2 else r + 2**65
        m.leaf = Leaf(r)
        seen = m.either
        if isinstance(seen, str) and not seen.startswith("text "):
            WRONG.append("a str of either")
        garbage.append(Leaf(r))
        if len(garbage) > 50:
            garbage.clear()


threads = [threading.Thread(target=move, args=(WORLD, me, 4000)) for me in range(4)]
for t in threads:
    t.start()
for t in threads:
    t.join()
for slot in WORLD.slots:
    check(slot.leaf)
    for leaf in slot.many:
        check(leaf)
print(WRONG[:3], len(WORLD.slots))
