"""Lists that a host's frames and a worker thread use one element at a time, which are opened, as the host said that it keeps to its entries
(enters = true in [host]; enters_run.cpp; run.py under CPython), and which the worker closes: between two frames, in one, and while
the host collects."""

from threading import Event, Thread


class Cell:
    def __init__(self, n: int) -> None:
        self.n = n


class World:
    def __init__(self) -> None:
        self.rising: list[int] = [0] * 64
        self.own: list[int] = [0] * 64
        self.rows: list[list[int]] = [[r] * 64 for r in range(8)]
        self.cells: list[Cell] = [Cell(i) for i in range(200)]
        self.wrong: list[str] = []
        self.rounds = 0
        self.stop = Event()


def work(w: World) -> None:
    k = 0
    while not w.stop.is_set():
        k += 1
        now = w.rising.copy()
        if now[0] - now[63] > 1 or any(now[i] < now[i + 1] for i in range(63)):
            w.wrong.append("elements of two moments")
        for i in range(1, 64, 2):
            w.own[i] = k
        for i in range(1, 64, 2):
            if w.own[i] != k:
                w.wrong.append("a store of the worker's is gone")
        if k % 4 == 0:
            for i in range(100):
                w.own.append(i)
            del w.own[64:]
        if k % 8 == 0:
            w.rows.append(w.rows.pop(0))
        for i in range(200):
            w.cells[i] = Cell(w.cells[i].n)
        w.rounds = k


THREADS: list[Thread] = []


def setup() -> World:
    w = World()
    t = Thread(target=work, args=(w,))
    THREADS.append(t)
    t.start()
    return w


def frame(w: World, k: int) -> None:
    for i in range(64):
        w.rising[i] = k
    for i in range(0, 64, 2):
        w.own[i] = k
    total = 0
    for i in range(200):
        total += w.cells[i].n
    if total != 19900:
        w.wrong.append("the cells")
    for i in range(0, 64, 2):
        if w.own[i] != k:
            w.wrong.append("a store of the frame's is gone")


def begun(w: World) -> bool:
    return w.rounds > 0


def finish(w: World) -> str:
    w.stop.set()
    THREADS.pop().join()
    return f"{sorted(set(w.wrong))} {len(w.own)} {w.rounds > 0} {sorted(r[5] for r in w.rows)}"
