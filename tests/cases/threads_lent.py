# SPDX-License-Identifier: MIT
"""Containers that one thread keeps changing, whose lock it is lent (docs/design/threads-gc.md section 14), and that others
come to in between: no change is lost, no reader sees half of one, and a thread that waits is woken."""
import threading

ROUNDS = 6
CHANGES = 1500


class Table:
    def __init__(self) -> None:
        self.items: list[int] = [0] * 64
        self.log: list[int] = []
        self.pairs: list[tuple[int, int]] = [(0, 0)] * 16
        self.counts: dict[int, int] = {k: 0 for k in range(32)}
        self.names: dict[str, int] = {str(k): 0 for k in range(16)}
        self.seen: set[int] = set()
        self.raw = bytearray(64)


TABLE = Table()
WRONG: list[str] = []
GO = threading.Barrier(4)


def change(t: Table, me: int, rounds: int) -> None:
    """Long runs of changes of places that are this thread's alone in containers that all use."""
    for r in range(rounds):
        for i in range(CHANGES):
            at = me + 4 * (i % 16)
            t.items[at] = t.items[at] + 1
            t.counts[me + 4 * (i % 8)] += 1
            t.pairs[me * 4 + i % 4] = (i, -i)
            t.raw[at] = i % 256
            if i % 16 == 0:
                t.log.append(me)
                t.seen.add(me * 100000 + r * CHANGES + i)
                t.names[str(me * 4 + i % 4)] = r
        if t.items[me] == 0:
            WRONG.append("a change of its own is gone")


def look(t: Table, rounds: int) -> None:
    """Few looks at what the others were lent."""
    for r in range(rounds * 40):
        a, b = t.pairs[r % 16]
        if a != -b:
            WRONG.append("half of a pair")
        before = len(t.log)   # (it only grows)
        if len(t.log) < before or len(t.items) != 64 or len(t.counts) != 32:
            WRONG.append("a length")
        copy = t.log.copy()
        if any(x < 0 or x > 3 for x in copy):
            WRONG.append("an element")
        if sum(t.counts.values()) < 0 or 99999 in t.seen:
            WRONG.append("a count")


def alone(me: int, rounds: int) -> None:
    """Each thread changes for long what it alone was lent, then what the next one was: one owner after another."""
    lists = LISTS
    for r in range(rounds):
        for who in range(3):
            GO.wait()
            xs = lists[(me + who) % 3]
            for i in range(CHANGES):
                xs.append(i)
                if i % 3 != 0:
                    xs.pop()
            if xs[-1] != CHANGES - 1 - (CHANGES - 1) % 3:
                WRONG.append("the last element")


LISTS: list[list[int]] = [[], [], []]


def work(me: int) -> None:
    GO.wait()
    change(TABLE, me, ROUNDS)
    look(TABLE, 1)
    alone(me, ROUNDS)


def main() -> None:
    threads = [threading.Thread(target=work, args=(k,)) for k in range(3)]
    for t in threads:
        t.start()
    GO.wait()
    look(TABLE, ROUNDS)
    for _ in range(ROUNDS * 3):
        GO.wait()
    for t in threads:
        t.join()
    print(sum(TABLE.items), 3 * ROUNDS * CHANGES)
    print(sum(TABLE.counts.values()), len(TABLE.log), len(TABLE.seen), sorted(TABLE.names.values()))
    print([len(xs) for xs in LISTS], [sum(xs) for xs in LISTS])
    print(WRONG)
    # one thread again, over what ended threads were lent
    TABLE.items[0] = 7
    TABLE.log.clear()
    TABLE.log.append(1)
    print(TABLE.items[0], TABLE.log, len(TABLE.seen))


main()
