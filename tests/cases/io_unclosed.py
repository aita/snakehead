"""Files left open: written at the program's end, however they are held."""

import io
import os

os.makedirs("build", exist_ok=True)
path = "build/io_unclosed.tmp"
kept = open(path, "wb")


class Log:
    def __init__(self, path: str) -> None:
        self.file = open(path, "ab")

    def add(self, line: bytes) -> None:
        self.file.write(line)


def many(n: int) -> int:
    """More files than a process may have open, each dropped: closed as the program goes on."""
    total = 0
    for i in range(n):
        f = open(path, "rb")
        total += len(f.read(2))
    return total


def main() -> None:
    kept.write(b"kept\n")
    kept.flush()
    log = Log(path)
    log.add(b"log\n")
    log.file.flush()
    print(many(3000))
    with open(path, "rb") as f:
        print(f.read())
    log.add(b"at the end\n")
    try:
        open(path + ".none", "rb")
    except FileNotFoundError as e:
        print(e)
    raw = io.FileIO(path)
    fd = raw.fileno()
    raw.close()
    try:
        open(fd, "rb")
    except OSError as e:
        print(type(e).__name__)   # (its text on Windows is CPython's own: WinError 6)


main()
