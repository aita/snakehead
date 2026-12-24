"""Threads that share one file object: each piece of a file they read goes to one of them, a record one of
them writes is not mixed with another's, and one that waits for a pipe holds up no other file. (Lines:
tests/expect/threads/files_lines.py, as CPython's readline() may cut one, or give it twice.)"""

import io
import os
import tempfile
import threading

ROOT = tempfile.mkdtemp()
PATH = os.path.join(ROOT, "shared.bin")
LINES = 6000

with open(PATH, "wb") as w:
    for i in range(LINES):
        w.write(f"{i} {'x' * (i % 70)}\n".encode())


class Pieces(threading.Thread):
    def __init__(self, file: io.BufferedReader) -> None:
        super().__init__()
        self.file = file
        self.pieces: list[bytes] = []

    def run(self) -> None:
        while piece := self.file.read(10):
            self.pieces.append(piece)


class Appends(threading.Thread):
    """Writes into a file that is read and written."""

    def __init__(self, file: io.BufferedRandom, who: int) -> None:
        super().__init__()
        self.file = file
        self.who = who

    def run(self) -> None:
        for _ in range(1000):
            self.file.write(bytes([self.who]) * 9)


class Waits(threading.Thread):
    def __init__(self, fd: int) -> None:
        super().__init__()
        self.file = open(fd, "rb")
        self.lines = 0

    def run(self) -> None:
        for line in self.file:
            self.lines += len(line)


def main() -> None:
    with open(PATH, "rb") as whole:
        data = whole.read()
    with open(PATH, "rb") as f:
        some = [Pieces(f) for _ in range(3)]
        for p in some:
            p.start()
        for p in some:
            p.join()
        pieces: list[bytes] = []
        for p in some:
            pieces.extend(p.pieces)
        print(len(pieces), sorted(b.decode() for b in pieces) == sorted(data[i : i + 10].decode() for i in range(0, len(data), 10)))

    with open(PATH, "w+b") as g:
        writers = [Appends(g, who) for who in range(1, 4)]
        for a in writers:
            a.start()
        for a in writers:
            a.join()
        g.seek(0)
        records = [g.read(9) for _ in range(3000)]
        print(g.read(), [records.count(bytes([who]) * 9) for who in range(1, 4)])

    # a thread waits for a pipe, another file goes on meanwhile
    out, into = os.pipe()
    first = Waits(out)
    first.start()
    with open(PATH, "rb") as f:
        print(len(f.read()))
    with open(into, "wb") as end:
        for i in range(300):
            end.write(f"{i % 10}\n".encode())
            if i % 50 == 0:
                end.flush()
    first.join()
    first.file.close()
    print(first.lines)
    os.remove(PATH)
    os.rmdir(ROOT)


main()
