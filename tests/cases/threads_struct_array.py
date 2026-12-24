# SPDX-License-Identifier: MIT
# Threads that pack into and unpack from one array: each item is written whole
import struct
import threading
from array import array

SHARED = array("I", [0] * 8)
BAD: list[int] = []


def work(k: int) -> None:
    word = 0x01010101 * k
    for _ in range(3000):
        struct.pack_into("<II", SHARED, 8, word, word)
        a, b = struct.unpack_from("<II", SHARED, 8)
        for x in (a, b):
            if x % 0x01010101 != 0:
                BAD.append(x)
        struct.pack_into("<I", SHARED, 4 * k, k)


def main() -> None:
    ts = [threading.Thread(target=work, args=(k,)) for k in range(4, 8)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(BAD, SHARED[4:], len(SHARED))


main()
