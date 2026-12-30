# SPDX-License-Identifier: MIT
# Words read from and written to bytes whose values fit in 32 bits: for every size of int (bytes_words.py has the rest).
import struct


def read(data: bytes, i: int) -> None:
    try:
        print(i, struct.unpack_from("<H", data, i)[0], struct.unpack_from(">h", data, i)[0], struct.unpack_from("<bB", data, i))
        print(i, struct.unpack_from("<i", data, i)[0], struct.unpack_from(">i", data, i)[0], struct.unpack_from("<I", data, i)[0])
    except struct.error as e:
        print(i, e)
    print(i, int.from_bytes(data[i : i + 2], "little"), int.from_bytes(data[i : i + 2], "big", signed=True),
          int.from_bytes(data[i : i + 3], "big"), int.from_bytes(data[i : i + 4], "little", signed=True))


def write(out: bytearray, i: int, v: int) -> None:
    try:
        struct.pack_into("<i", out, i, v)
        struct.pack_into(">Hh", out, i, v, v)
    except struct.error as e:
        print(i, v, e)
    print(out.hex())


def total(data: bytes) -> int:
    n = 0
    for i in range(0, len(data) - 3, 4):
        n ^= struct.unpack_from("<i", data, i)[0]
        n ^= int.from_bytes(data[i : i + 4], "little", signed=True)
        n = (n >> 1) ^ struct.unpack_from("<H", data, i)[0]
    return n


def main() -> None:
    data = bytes(i * 29 % 128 for i in range(24))
    for i in [0, 1, 19, 20, 21, 22, 23, 24, 25, -1, -2, -4, -24, -25, 2**31 - 5, -(2**31)]:
        read(data, i)
    for i in [0, 5, 8, 9, 12, -4, -12, -13]:
        for v in [0, 1, -1, 32767, 32768, 65536, 2**31 - 1, -(2**31)]:
            write(bytearray(b"\xee" * 12), i, v)
    print(total(data), total(b""), total(data[:7]))


main()
