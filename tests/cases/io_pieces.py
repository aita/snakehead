"""What a text layer takes of its buffer where the buffer is small, reads of far more than a file has, and
readlines() up to its hint, as CPython's to the byte."""
import io
import os

os.makedirs("build", exist_ok=True)
PATH = "build/io_pieces.tmp"


def lines(size: int) -> None:
    """The lines before one that cannot be decoded, and where the error is in its piece."""
    n = 0
    try:
        with open(PATH, "r", size, "utf-8") as f:
            for _ in f:
                n += 1
    except UnicodeDecodeError as e:
        print(size, n, e)


def main() -> None:
    with open(PATH, "wb") as w:
        w.write(b"ok line\n" * 2900 + b"\xff bad\n" + b"ok line\n" * 900)
    for size in [2, 100, 4096, 8192, 12000, 16384, 131072]:
        lines(size)
    with open(PATH, "wb") as w:
        w.write(b"header\n" + b"ABCDEFGHIJKLMNOPQRSTUVWXYZ" * 1000)
    for size in [2, 16, 5000, 8192, 131072]:
        below = io.BufferedReader(io.FileIO(PATH), size)
        with io.TextIOWrapper(below, encoding="utf-8") as t:
            print(repr(t.readline()), below.tell(), below.read(5))
    for n in [300_000, 1 << 24, 1 << 28]:
        with open(PATH, "rb") as f:
            print(len(f.read(n)), len(f.read(n)), f.tell())
        with open(PATH, "rb") as f:
            print(f.read(3), len(f.read(n)))
        with io.FileIO(PATH) as raw:
            print(len(raw.read(n)))
        with open(PATH, "r+b") as g:
            print(len(g.read(n)), g.write(b"end"), g.tell())
    r, end = os.pipe()
    with open(end, "wb") as w:
        w.write(b"abc" * 1000)
    with open(r, "rb") as p:
        print(len(p.read(1 << 28)))
    with open(PATH, "wb") as w:
        w.write(b"ab\ncd\n\nefgh\nij")
    for hint in range(-1, 16):
        with open(PATH, "rb") as f:
            with open(PATH, encoding="utf-8") as t:
                print(hint, len(f.readlines(hint)), len(t.readlines(hint)), len(io.BytesIO(b"ab\ncd\n\nefgh\nij").readlines(hint)),
                      len(io.StringIO("ab\ncd\n\nefgh\nij").readlines(hint)))
    # a seek inside what a large read left ahead
    with open(PATH, "wb") as w:
        w.write(bytes([i for i in range(200)]) * 200)
    with io.BufferedRandom(io.FileIO(PATH, "r+b"), 64) as g:
        print(len(g.read(200)), g.seek(-3, 1), len(g.read1(50)), g.raw.tell())
        b = bytearray(100)
        print(g.readinto(b), g.seek(2, 1), len(g.read1(50)), g.raw.tell())
    # going back to the start of a text with a mark
    with open(PATH, "w+", encoding="utf-8-sig") as t:
        t.write("abc\n")
        t.seek(0)
        print(repr(t.read()))
        t.seek(0)
        t.write("x")
        t.seek(0)
        print(repr(t.read()))
        t.seek(0)
        at = t.tell()
        print(at, repr(t.read(2)), t.tell())
        t.seek(at)
        t.write("yz")
    with open(PATH, "rb") as f:
        print(f.read())
    with open(PATH, "a+", encoding="utf-8-sig") as t:
        t.write("more")
        t.seek(0)
        t.write("again")
    with open(PATH, "rb") as f:
        print(f.read())
    os.remove(PATH)


main()
