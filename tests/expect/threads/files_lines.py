# expect: every line whole
# SPDX-License-Identifier: MIT
"""Threads that read one file object by turns: each line goes to one of them, whole, by a for loop or by
readline(), of a binary or a text file. CPython's may cut a line where the buffer ends."""
import io
import os
import sys
import tempfile
import threading

LINES = 6000


class Binary(threading.Thread):
    def __init__(self, file: io.BufferedIOBase, loop: bool) -> None:
        super().__init__()
        self.file = file
        self.loop = loop
        self.lines: list[str] = []

    def run(self) -> None:
        if self.loop:
            for line in self.file:
                self.lines.append(line.decode())
        else:
            while found := self.file.readline():
                self.lines.append(found.decode())


class Text(threading.Thread):
    def __init__(self, file: io.TextIOWrapper, loop: bool) -> None:
        super().__init__()
        self.file = file
        self.loop = loop
        self.lines: list[str] = []

    def run(self) -> None:
        if self.loop:
            for line in self.file:
                self.lines.append(line)
        else:
            while found := self.file.readline():
                self.lines.append(found)


def check(what: str, given: list[list[str]]) -> None:
    lines = sorted(line for part in given for line in part)
    if lines != sorted(f"{i} {'é' * (i % 70)}\n" for i in range(LINES)):
        print(what, "has cut lines:", len(lines))
        sys.exit(1)


def binary(file: io.BufferedIOBase) -> list[list[str]]:
    threads = [Binary(file, k % 2 == 0) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return [t.lines for t in threads]


def text(file: io.TextIOWrapper) -> list[list[str]]:
    threads = [Text(file, k % 2 == 0) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return [t.lines for t in threads]


def main() -> None:
    fd, path = tempfile.mkstemp()
    with open(fd, "w", encoding="utf-8", newline="\n") as w:
        for i in range(LINES):
            w.write(f"{i} {'é' * (i % 70)}\n")
    for size in [50, 8192]:
        with io.BufferedReader(io.FileIO(path), size) as f:
            check("BufferedReader", binary(f))
        with io.BufferedRandom(io.FileIO(path, "r+b"), size) as g:
            check("BufferedRandom", binary(g))
        with open(path, encoding="utf-8", buffering=size) as t:
            check("TextIOWrapper", text(t))
    os.remove(path)
    sys.exit("every line whole")


main()
