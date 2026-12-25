"""Objects that a host lets threads of its own use (own_threads_run.cpp; run.py under CPython): each of them runs script code that makes
objects, keeps some where all threads find them and drops the rest, beside the first thread, whose host collects."""

from threading import Lock


class Note:
    def __init__(self, who: int, n: int) -> None:
        self.text = f"{who}:{n}"
        self.parts = [who, n]


class Board:
    def __init__(self) -> None:
        self.lock = Lock()
        self.notes: dict[int, list[Note]] = {}
        self.count = 0


def setup() -> Board:
    return Board()


def work(b: Board, who: int, frame: int) -> None:
    mine: list[Note] = []
    for n in range(200):
        mine.append(Note(who, frame * 200 + n))
    keep = [x for x in mine if x.parts[1] % 100 == 0]
    with b.lock:
        b.notes.setdefault(who, []).extend(keep)
        b.count += len(mine)


def report(b: Board) -> str:
    right = all(x.text == f"{who}:{x.parts[1]}" and x.parts[0] == who for who, xs in b.notes.items() for x in xs)
    return f"{b.count} made, {[(who, len(b.notes[who])) for who in sorted(b.notes)]} kept, {right}"
