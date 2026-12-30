# SPDX-License-Identifier: MIT
"""Shared lists that threads read and store one element at a time for long, which are opened (docs/design/threads-gc.md section 17), and
what closes them: another length, an operation on all elements, an int that is an object. No store is lost, an operation on the
whole list is of one moment, and nobody waits for ever."""
import threading
from typing import Final

SIZE: Final = 48
ROUNDS: Final = 60


class Data:
    def __init__(self) -> None:
        self.rising: list[int] = [0] * SIZE
        self.own: list[int] = [0] * SIZE
        self.reals: list[float] = [0.0] * SIZE
        self.rows: list[list[int]] = [[r] * SIZE for r in range(8)]
        self.names: list[str] = ["a"] * SIZE
        self.left: list[int] = list(range(SIZE))
        self.right: list[int] = list(range(SIZE))
        self.done = 0


DATA = Data()
WRONG: list[str] = []
STOP = threading.Event()
GO = threading.Barrier(5)


def wrong(what: str) -> None:
    if len(WRONG) < 5:
        WRONG.append(what)


def raise_all(d: Data) -> None:
    """One element after another is one more: at each moment those before some place are one more than the rest."""
    GO.wait()
    k = 0
    while not STOP.is_set():
        k += 1
        for i in range(SIZE):
            d.rising[i] = k


def whole(d: Data) -> None:
    """All of the list at once, seldom enough for it to be opened in between."""
    GO.wait()
    for r in range(ROUNDS):
        now = d.rising.copy() if r % 3 == 0 else d.rising[0:SIZE] if r % 3 == 1 else d.rising + []
        if any(now[i] < now[i + 1] for i in range(SIZE - 1)) or now[0] - now[-1] > 1:
            wrong("elements of two moments")
        seen = 0
        for _ in range(20):
            for i in range(SIZE):
                x = d.rising[i]
                if x < seen - 1:
                    wrong("an element that went back")
                seen = max(seen, x)
        if r % 10 == 9 and sorted(now) != now[::-1]:
            wrong("a sort")


def own_places(d: Data, me: int) -> None:
    """Stores to its own places, each read back, while another thread changes the length and the block."""
    GO.wait()
    for r in range(ROUNDS * 6):
        for i in range(me, SIZE, 2):
            d.own[i] = r * 100 + i
            d.reals[i] = r + 0.5
        big = 2**70 + r
        d.own[me] = big
        if d.own[me] != big:
            wrong("a big int")
        d.own[me] = r * 100 + me
        for i in range(me, SIZE, 2):
            if d.own[i] != r * 100 + i or d.reals[i] != r + 0.5:
                wrong("a store that is gone")
        a = d.left if me == 0 else d.right
        b = d.right if me == 0 else d.left
        if r % 40 == 0:
            # each closes what the other may be about to close
            a.extend(b)
            del a[SIZE:]
        s = 0
        for i in range(SIZE):
            s += a[i] + b[i]
        if s != SIZE * (SIZE - 1):
            wrong("the two lists")


def lengths(d: Data) -> None:
    """Longer and shorter behind the places that are used; rows taken out and put back; strings, which are stored under the lock."""
    GO.wait()
    for r in range(ROUNDS * 2):
        if r % 8 == 0:
            for k in range(200):
                d.own.append(-k)
                d.reals.append(-1.0)
            del d.own[SIZE:]
            while len(d.reals) > SIZE:
                d.reals.pop()
        total = 0
        for _ in range(10):
            for y in range(8):
                for x in range(SIZE):
                    total += d.rows[y][x]
        if total != 10 * SIZE * 28:
            wrong("the rows")
        if r % 16 == 5:
            row = d.rows.pop()
            d.rows.append([7] * SIZE)
            if row[0] != 7:
                wrong("a row")
        for i in range(SIZE):
            d.names[i] = d.names[(i + 1) % SIZE] if r % 2 else str(r)
        text = ""
        for i in range(SIZE):
            text = d.names[i]
        if not text:
            wrong("a name")


threads = [threading.Thread(target=raise_all, args=(DATA,)), threading.Thread(target=whole, args=(DATA,)),
           threading.Thread(target=own_places, args=(DATA, 0)), threading.Thread(target=own_places, args=(DATA, 1)),
           threading.Thread(target=lengths, args=(DATA,))]
for t in threads:
    t.start()
for t in threads[1:]:
    t.join()
STOP.set()
threads[0].join()
print(WRONG, len(DATA.own), len(DATA.reals), sorted(DATA.left) == list(range(SIZE)), DATA.own[:4])


# one thread left: an open list is changed with nobody to wait for, and by a loop that reads it
def alone(d: Data) -> int:
    xs = d.left
    total = 0
    for r in range(400):
        for i in range(len(xs)):
            total += xs[i]
        if r % 50 == 0:
            xs.append(r)
        if r % 50 == 25:
            xs.pop()
        if r % 100 == 99:
            xs.reverse()
    for x in xs:
        total += x
        if len(xs) < 300:
            xs.append(x)
    return total + len(xs)


print(alone(DATA))

# the same with other threads after it: closed while one was left, by what changes no length, it is not open to them
for i in range(SIZE):
    DATA.rising[i] = 0
if DATA.rising.count(0) != SIZE:
    wrong("a count")
STOP.clear()
GO = threading.Barrier(2)
threads = [threading.Thread(target=raise_all, args=(DATA,)), threading.Thread(target=whole, args=(DATA,))]
for t in threads:
    t.start()
threads[1].join()
STOP.set()
threads[0].join()
print(WRONG)
