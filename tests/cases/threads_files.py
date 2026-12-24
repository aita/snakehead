"""Files in a program with threads: one that several write, a wait for a pipe that holds up no collection, and
each thread's own."""

import os
import tempfile
import threading

ROOT = tempfile.mkdtemp()
SHARED = open(os.path.join(ROOT, "shared.txt"), "w", encoding="utf-8")
RAW = open(os.path.join(ROOT, "raw.bin"), "wb")


def writes(who: int) -> None:
    for i in range(500):
        SHARED.write(f"{who} {i} {'x' * (i % 90)}\n")
        RAW.write(bytes([who]) * 7)
        if i % 100 == 0:
            SHARED.flush()


class Reader(threading.Thread):
    def __init__(self, fd: int) -> None:
        super().__init__()
        self.fd = fd
        self.lines: list[str] = []
        self.whole = b""

    def run(self) -> None:
        first = os.read(self.fd, 5)
        with open(self.fd, encoding="utf-8") as f:
            for line in f:
                self.lines.append(line.rstrip("\n"))
        self.whole = first


class Own(threading.Thread):
    def __init__(self, who: int) -> None:
        super().__init__()
        self.who = who
        self.total = 0

    def run(self) -> None:
        for turn in range(20):
            name = os.path.join(ROOT, f"own{self.who}-{turn}")
            with open(name, "w", encoding="utf-8") as f:
                for i in range(50):
                    f.write(f"{i}\n")
            with open(name, encoding="utf-8") as f:
                self.total += sum(int(line) for line in f)
            self.total += len(open(name, "rb").read())
            os.remove(name)


def garbage(turns: int) -> int:
    kept: list[list[int]] = []
    n = 0
    for i in range(turns):
        kept.append([i, i + 1])
        if len(kept) > 100:
            n += len(kept)
            kept = []
    return n


def main() -> None:
    writers = [threading.Thread(target=writes, args=(w,)) for w in range(4)]
    for t in writers:
        t.start()
    for t in writers:
        t.join()
    SHARED.close()
    RAW.close()
    with open(os.path.join(ROOT, "shared.txt"), encoding="utf-8") as f:
        lines = f.read().splitlines()
    print(len(lines), sorted(lines) == sorted(f"{w} {i} {'x' * (i % 90)}" for w in range(4) for i in range(500)))
    with open(os.path.join(ROOT, "raw.bin"), "rb") as b:
        data = b.read()
    print(len(data), [data.count(bytes([w])) for w in range(4)])

    # the reader waits while this thread makes garbage
    r, w = os.pipe()
    reader = Reader(r)
    reader.start()
    print(garbage(30000))
    os.write(w, b"first")
    print(garbage(30000))
    with open(w, "w", encoding="utf-8") as out:
        for i in range(300):
            out.write(f"line {i}\n")
            if i % 50 == 0:
                out.flush()
                garbage(1000)
    reader.join()
    print(reader.whole, len(reader.lines), reader.lines[0], reader.lines[-1])

    own = [Own(i) for i in range(4)]
    for o in own:
        o.start()
    for o in own:
        o.join()
    print([o.total for o in own], sorted(os.listdir(ROOT)))
    for name in ["shared.txt", "raw.bin"]:
        os.remove(os.path.join(ROOT, name))
    os.rmdir(ROOT)


main()
