# SPDX-License-Identifier: MIT
"""One thread left, several, and one again: what the runtime leaves out for a thread that is alone (an object's lock,
the atomic operations on the collector's bits) is there whenever a second one runs."""
import threading


class Note:
    def __init__(self, n: int, before: "Note | None") -> None:
        self.n = n
        self.before = before


class Board:
    def __init__(self) -> None:
        self.items: list[int] = []
        self.seen: dict[int, int] = {}
        self.names: set[int] = set()
        self.last: Note | None = None
        self.notes: list[Note] = []


BOARD = Board()


def change(b: Board, start: int, count: int) -> None:
    for i in range(start, start + count):
        b.items.append(i)
        b.seen[i % 97] = i
        b.names.add(i)
        note = Note(i, Note(-i, None))
        b.last = note
        b.notes.append(note)


def nested(b: Board, start: int, count: int) -> None:
    inner = threading.Thread(target=change, args=(b, start, count))
    inner.start()
    change(b, start + count, count)
    # (either of the two may end first: the main thread joins the inner one after this one)
    KEPT.append(inner)


KEPT: list[threading.Thread] = []


def main() -> None:
    b = BOARD
    at = 0
    for _ in range(30):
        # alone
        change(b, at, 40)
        at += 40
        # two at the same lists
        t = threading.Thread(target=change, args=(b, at, 200))
        t.start()
        change(b, at + 200, 200)
        t.join()
        at += 400
        # alone again, at what the other left
        change(b, at, 40)
        at += 40
        # three, of which the last to end was started by another
        u = threading.Thread(target=nested, args=(b, at, 100))
        u.start()
        change(b, at + 200, 100)
        u.join()
        for k in KEPT:
            k.join()
        KEPT.clear()
        at += 300
    print(at, len(b.items), len(b.names), len(b.notes), len(b.seen))
    print(sum(b.items) == at * (at - 1) // 2, sum(n.n for n in b.notes) == sum(b.items))
    print(all(n.before is not None and n.before.n == -n.n for n in b.notes))
    b.items.sort()
    print(b.items == list(range(at)))


main()
