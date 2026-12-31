# SPDX-License-Identifier: MIT
"""What a loop notes of a shared list (docs/design/threads-gc.md section 15) holds no more once the list changes: by a call in the loop,
through another name, by another thread, with one thread left and with several, and across safe points that collect."""
import threading


class Cell:
    def __init__(self, n: int) -> None:
        self.n = n


class Data:
    def __init__(self) -> None:
        self.xs: list[int] = list(range(20))
        self.names: list[str] = [str(i) for i in range(20)]
        self.cells: list[Cell] = [Cell(i) for i in range(20)]
        self.flags: list[bool] = [i % 3 == 0 for i in range(20)]
        self.turn: list[int] = list(range(64))


DATA = Data()
WRONG: list[str] = []


def grow(xs: list[int], by: int) -> None:
    for i in range(by):
        xs.append(1000 + i)


def shrink(xs: list[int], to: int) -> None:
    while len(xs) > to:
        xs.pop()


def walk_and_change(d: Data) -> list[int]:
    """The list changed by this thread under the loop that reads it by index."""
    xs = d.xs
    seen: list[int] = []
    for r in range(300):
        if r % 50 == 10:
            grow(xs, 100)         # another block
        if r % 50 == 30:
            shrink(xs, 20)
        if r % 50 == 40:
            xs[3] = r             # an element alone
        if r % 50 == 45:
            xs.insert(0, xs.pop())
        n = len(xs)
        seen.append(xs[n - 1] + xs[3] + n)
        if xs[-1] != xs[n - 1]:
            WRONG.append("the last element")
    return seen


def end_of_list(d: Data) -> str:
    """An index that a change left outside."""
    xs = d.xs
    met = ""
    for r in range(3):
        try:
            for i in range(30):
                if i == 15:
                    shrink(xs, 10)
                met = str(i)
                xs[i] += 0
        except IndexError as e:
            met += str(e)
        grow(xs, 10)
    return met


def steps(d: Data) -> int:
    """`for x in xs` where the body changes xs, and strings and objects made anew under it."""
    total = 0
    for x in d.xs:
        total += x
        if len(d.xs) < 200:
            d.xs.append(x + 1)
    for i, name in enumerate(d.names):
        total += len(name)
        if len(d.names) < 400:
            d.names.append(name + str(i))
        elif i % 3 == 0:
            d.names.pop()
    flags = d.flags
    for i in range(40):
        if flags[i]:
            total += 1
        flags.append(flags[len(flags) - 1] != flags[i])
    for f in flags:
        total += 2 if f else 0
    for c in d.cells:
        total += c.n
        if len(d.cells) < 3000:
            d.cells.append(Cell(c.n + 1))
            d.cells[len(d.cells) // 2] = Cell(c.n)
    return total


def other(d: Data, stop: threading.Event) -> None:
    """Turns the list round, makes it longer and shorter: it always holds 0 to 63 in some turn, and maybe -1 after them."""
    k = 0
    while not stop.is_set():
        k += 1
        if k % 3 == 0:
            d.turn.append(-1)
            for _ in range(200):
                d.turn.append(-1)
            del d.turn[64:]
        elif k % 3 == 1:
            d.turn.reverse()
        else:
            d.turn[:] = [(x + 1) % 64 for x in range(64)]


def beside(d: Data) -> None:
    turn = d.turn
    for _ in range(4000):
        for i in range(64):
            x = turn[i]
            if x < 0 or x > 63:
                WRONG.append("an element that was never there")
        for x in turn:
            if x < -1 or x > 63:
                WRONG.append("a step on what was never there")
        text = str(len(turn)) + "x"   # (something to collect)
        if text == "0x" and WRONG:
            break


def nothing() -> None:
    pass


def all_of_it(d: Data) -> None:
    print(sum(walk_and_change(d)), len(d.xs), end_of_list(d), steps(d), len(d.names), len(d.cells))


# one thread left, over shared lists
t = threading.Thread(target=all_of_it, args=(DATA,))
t.start()
t.join()
DATA = Data()
t = threading.Thread(target=nothing)
t.start()
t.join()
all_of_it(DATA)
# a second thread there, which changes another list meanwhile; and one that both are at
STOP = threading.Event()
t = threading.Thread(target=other, args=(DATA, STOP))
t.start()
all_of_it(DATA)
all_of_it(DATA)
beside(DATA)
STOP.set()
t.join()
all_of_it(DATA)
print(sorted(DATA.turn)[:3], WRONG)
