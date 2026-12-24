"""Reads, seeks and writes of one text file in every order, with buffers of several sizes, line ends and
encodings: each result and the position, as CPython's. (A write or a truncate() follows a seek.)"""
import binascii
import os
import random

os.makedirs("build", exist_ok=True)
PATH = "build/io_mixed_text.tmp"
TEXT = ["one line\n", "é and ü\r\n", "\n", "日本語の行\n", "ends\rhere\r", "\r\n", "x" * 90 + "\n", "🙂\n"]


def mixed(size: int, newline: str | None, encoding: str, seed: int) -> None:
    rng = random.Random(seed)
    with open(PATH, "w", encoding=encoding, newline="") as w:
        for _ in range(40):
            w.write(rng.choice(TEXT))
    seen: list[str] = []
    places = [0]
    with open(PATH, "r+", size, encoding=encoding, newline=newline) as f:
        for step in range(150):
            op = rng.randrange(10)
            n = rng.choice([0, 1, 2, 5, 17, 40, 200])
            if op <= 1:
                got = repr(f.readline())
            elif op == 2:
                got = repr(f.readline(max(n, 1)))
            elif op <= 4:
                got = repr(f.read(n))
            elif op == 5:
                places.append(f.tell())
                got = "a place"
            elif op <= 7:
                f.seek(rng.choice(places))
                got = "there"
            elif op == 8:
                got = f"{f.seek(0, 2)} {f.write(rng.choice(TEXT))}"
                if step % 3 == 0:
                    f.flush()
            else:
                got = repr(f.buffer.closed)
            seen.append(got)
        f.seek(0)
        seen.append(f.read())
    with open(PATH, "rb") as b:
        data = b.read()
    print(size, repr(newline), encoding, seed, binascii.crc32("\n".join(seen).encode()), len(data), binascii.crc32(data))


def main() -> None:
    for size in [2, 100, 8192]:
        for newline in [None, "", "\n", "\r\n", "\r"]:
            for encoding in ["utf-8", "utf-8-sig"]:
                for seed in range(3):
                    mixed(size, newline, encoding, seed)
    os.remove(PATH)


main()
