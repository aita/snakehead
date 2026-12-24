"""Reads, writes and seeks of one file in every order, with buffers of several sizes: each result, the
position, and what another file object finds on the disk after a flush, as CPython's."""
import io
import os
import random

os.makedirs("build", exist_ok=True)
PATH = "build/io_mixed.tmp"


def content() -> bytes:
    with open(PATH, "rb") as f:
        return f.read()


def start() -> None:
    with open(PATH, "wb") as f:
        f.write("".join(f"line {i} of the file\n" for i in range(12)).encode())


def mixed(mode: str, size: int, seed: int) -> None:
    rng = random.Random(seed)
    start()
    seen: list[str] = []
    with io.BufferedRandom(io.FileIO(PATH, mode), size) as f:
        for step in range(400):
            op = rng.randrange(15)
            n = rng.choice([0, 1, 2, 5, 7, 16, 17, 40, 100])
            try:
                if op == 0:
                    got = repr(f.read(n))
                elif op == 1:
                    got = repr(f.read1(n))
                elif op == 2:
                    got = repr(f.readline())
                elif op == 3:
                    got = repr(f.readline(n))
                elif op == 4:
                    got = repr(f.peek()[:1])
                elif op in (5, 6, 7):
                    got = str(f.write(bytes([65 + step % 26]) * n))
                elif op == 8:
                    got = str(f.seek(rng.randrange(0, 260)))
                elif op == 9:
                    got = str(f.seek(rng.randrange(-30, 30), 1))
                elif op == 10:
                    got = str(f.seek(-n, 2))
                elif op == 11:
                    f.flush()
                    got = repr(content())
                elif op == 12:
                    b = bytearray(n)
                    got = str(f.readinto(b)) + repr(b)
                elif op == 13:
                    got = str(f.truncate() if n == 7 else f.tell())
                else:
                    got = repr(f.read()) if n == 5 else f"{f.read(3)!r} {f.write(b'--')} {f.read(3)!r}"
            except OSError as e:
                got = f"{type(e).__name__} {e}"
            seen.append(f"{op}:{got}@{f.tell()}")
    text = "\n".join(seen)
    total = 0
    for c in text:
        total = (total * 31 + ord(c)) % 1_000_000_007
    print(mode, size, seed, total, len(content()), content()[:30])


def update() -> None:
    """Records changed in place, near each other and far."""
    with open(PATH, "wb") as f:
        f.write(bytes(300_000))
    with open(PATH, "r+b") as g:
        for i in range(0, 9000, 3):
            g.seek(i * 32)
            d = g.read(8)
            g.seek(-8, 1)
            g.write(bytes([b + i % 251 for b in d]))
        g.seek(0)
        print(sum(list(g.read())), g.tell())
        g.seek(150_000)
        g.write(b"x" * 140_000)   # more than the buffer
        print(g.tell(), g.read(3), g.tell())
    print(sum(list(content())))


def text() -> None:
    start()
    with open(PATH, "r+", encoding="utf-8") as f:
        print(f.readline(), f.tell())
        at = f.tell()
        f.seek(at)
        f.write("LINE")
        f.seek(0)
        print(f.read(40))
        f.seek(0, 2)
        f.write("the end\n")
        f.seek(at)
        print(f.readlines()[-1])


def reader(size: int, seed: int) -> None:
    rng = random.Random(seed)
    start()
    with io.BufferedReader(io.FileIO(PATH), size) as f:
        for _ in range(200):
            op = rng.randrange(8)
            n = rng.choice([0, 1, 5, 16, 33, 90])
            if op == 0:
                print(f.read(n), end=" ")
            elif op == 1:
                print(f.readline(n), end=" ")
            elif op == 2:
                print(f.seek(rng.randrange(0, 260)), end=" ")
            elif op == 3:
                b = bytearray(n)
                print(f.readinto(b), b, end=" ")
            elif op == 4:
                print(f.seek(-n, 2), end=" ")
            elif op == 5 and f.tell() >= n:
                print(f.seek(-n, 1), end=" ")
            elif op == 6:
                found = f.read1(n)   # (how much is there is the system's to say)
                print(len(found) <= n, f.seek(-len(found), 1), end=" ")
            else:
                print(f.tell(), end=" ")
        print()


def large() -> None:
    with open(PATH, "wb") as w:
        w.write(bytes([i % 253 for i in range(500_000)]))
    with open(PATH, "rb") as f:
        b = bytearray(200_000)
        print(f.read(10), f.readinto(b), b[:3], b[-3:], f.tell())
        print(f.readinto(b), b[-3:], f.tell(), f.readinto(b), b[99_980:99_992], f.readinto(b), f.tell())
        f.seek(100)
        print(len(f.read(300_000)), f.read(2), len(f.read(300_000)), f.tell())
        f.seek(-131_072, 2)
        print(f.readinto(b), f.read(1), f.readinto(bytearray()))
    with io.FileIO(PATH) as raw:
        small = bytearray(20)
        print(raw.readinto(small), small, raw.tell())


def main() -> None:
    for mode in ["rb+", "ab+", "wb+"]:
        for size in [1, 7, 16, 64, 8192]:
            for seed in range(6):
                mixed(mode, size, seed)
    update()
    text()
    for size in [2, 16, 100, 8192]:
        reader(size, size)
    large()
    os.remove(PATH)


main()
