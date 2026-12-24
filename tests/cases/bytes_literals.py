"""Bytes literals: one object each, in the program's data, that nothing changes, frees or moves."""

from concurrent.futures import InterpreterPoolExecutor
from dataclasses import dataclass

MAGIC = b"\x89PNG\r\n\x1a\n"
TABLE = {b"one": 1, b"\0": 0, b"": -1}


@dataclass
class Packet:
    head: bytes
    body: bytes = b"\xff\0\"?\\"


def pick(k: int) -> bytes:
    if k % 3 == 0:
        return b"zero"
    return b"" if k % 3 == 1 else b"\0\0two\0"


def joined(rounds: int) -> bytes:
    out = b""
    for k in range(rounds):
        out += pick(k) + b"|"
        piece = b"some bytes"
        if piece.startswith(b"some") and b"\0" not in piece:
            out += piece[k % 5 : 7]
    return out


def in_a_job(rounds: int) -> str:
    """The same literals, read by another heap's code."""
    return joined(rounds).hex()


def main() -> None:
    print(MAGIC, len(MAGIC), MAGIC[0], MAGIC[1:4])
    print(joined(9))
    kept = [pick(k) for k in range(6)]
    for _ in range(3):
        garbage = [b"x" * 1000 for _ in range(2000)]
        kept.append(garbage[-1][:2])
    print(kept, kept[0] == kept[3], pick(0) == b"zero")
    print(TABLE[b"on" + b"e"], TABLE[pick(1)], TABLE.get(b"none", 9), {pick(k): k for k in range(5)})
    p = Packet(b"h")
    print(p, p == Packet(b"h", b"\xff\0\"?\\"), hash(p.body) == hash(b"\xff\0\"?\\"))
    changed = bytearray(b"abc")
    changed += b"def"
    changed[0] = 0x5A
    print(changed, b"abc", b"trigraph??/", b"{}'%s'" b"\177\200")
    with InterpreterPoolExecutor(max_workers=2) as pool:
        jobs = [pool.submit(in_a_job, k) for k in range(4)]
        print([j.result() for j in jobs])


if __name__ == "__main__":
    main()
