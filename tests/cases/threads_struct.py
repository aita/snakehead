# SPDX-License-Identifier: MIT
# struct of a bytearray that other threads write, shrink and grow: each unpack_from() tests its
# bounds and reads of one moment of the buffer; it gives whole items or raises struct.error.
import struct
import threading

REC = struct.Struct("<4H")
ROUNDS = 3000


def reader(buf: bytearray, bad: list[int], lock: threading.Lock) -> None:
    for _ in range(ROUNDS):
        try:
            a, b, c, d = REC.unpack_from(buf, 56)
        except struct.error:
            continue
        if not (a == b == c == d == 0x0707):
            with lock:
                bad.append(a)


def resizer(buf: bytearray) -> None:
    for _ in range(ROUNDS):
        del buf[8:]
        buf.extend(b"\x07" * 56)


def main() -> None:
    buf = bytearray(b"\x07" * 64)
    bad: list[int] = []
    lock = threading.Lock()
    ts = [threading.Thread(target=reader, args=(buf, bad, lock)) for _ in range(3)]
    ts.append(threading.Thread(target=resizer, args=(buf,)))
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(buf), bad, REC.unpack_from(buf))


main()
