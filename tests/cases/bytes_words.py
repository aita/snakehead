# SPDX-License-Identifier: MIT
# Words read from and written to bytes: struct with a constant format and int.from_bytes() of a slice, in loops
# whose places are proven, at places that are not there, and at the ends of each width.
import struct


def total(data: bytes) -> tuple[int, int, int]:
    a = b = c = 0
    for i in range(0, len(data) - 3, 4):
        a = (a + struct.unpack_from("<I", data, i)[0]) & 0xFFFFFFFF
        b = (b + int.from_bytes(data[i : i + 4], "little")) & 0xFFFFFFFF
        c = (c + int.from_bytes(data[i : i + 4], "big", signed=True)) & 0xFFFFFFFF
    return a, b, c


def past_the_end(data: bytes) -> int:
    # (the last places are not there)
    n = 0
    for i in range(0, len(data) + 2):
        try:
            n += struct.unpack_from("<H", data, i)[0]
        except struct.error as e:
            print(i, e)
    return n


def at(data: bytes, i: int) -> None:
    out = [int.from_bytes(data[i : i + 4], "little"), int.from_bytes(data[i : i + 8], "big", signed=True),
           int.from_bytes(data[i : i + 1], "big"), int.from_bytes(data[i + 2 : i + 5], "little")]
    try:
        out.append(struct.unpack_from("<iH", data, i)[1])
        out.append(struct.unpack_from("<iH", data, i)[-2])
        out.append(struct.unpack_from(">Q", data, i)[0])
        print(struct.unpack_from("2s?d", data, i)[0], end=" ")
    except struct.error as e:
        print(e, end=" ")
    print(i, out)


def add(out: bytearray, n: int) -> None:
    for i in range(0, len(out) - 3, 4):
        struct.pack_into("<I", out, i, (struct.unpack_from("<I", out, i)[0] + n) & 0xFFFFFFFF)


def put(out: bytearray, i: int, v: int) -> None:
    # a value or a place that does not fit: the bytes are cleared before the first value that raises, as CPython does
    for write in range(6):
        try:
            if write == 0:
                struct.pack_into("<I", out, i, v)
            elif write == 1:
                struct.pack_into(">h", out, i, v)
            elif write == 2:
                struct.pack_into("<Hq", out, i, 7, v)
            elif write == 3:
                struct.pack_into("<bQ", out, i, -1, v)
            elif write == 4:
                struct.pack_into("<HxB", out, i, 513, v)
            else:
                struct.pack_into("<3sdf", out, i, b"abcd", 0.5, v)
        except (struct.error, OverflowError) as e:
            print(write, e)
        print(write, out.hex())


class Order:
    def __init__(self) -> None:
        self.data = bytes(range(16))
        self.n = 0

    def step(self) -> int:
        self.n += 1
        self.data = bytes(range(16, 32))
        return self.n


def rebound() -> None:
    o = Order()
    # the buffer is read before the offset is computed
    print(struct.unpack_from("<H", o.data, o.step())[0], struct.unpack_from("<H", o.data, o.step())[0])
    data = b"\x01\x02\x03\x04"
    print(struct.unpack_from("<H", data, (data := b"\x09\x08\x07\x06\x05").index(8))[0], len(data))


def by_steps(stop: int) -> list[int]:
    return [i for i in range(stop - 9, stop, 4)]


def main() -> None:
    data = bytes(i * 37 % 256 for i in range(64))
    print(total(data), total(b""), total(data[:7]))
    print(past_the_end(data[:6]))
    for i in [0, 1, 50, 56, 60, 61, 63, 64, 65, -1, -4, -8, -9, -64, -65, 2**62, -(2**62)]:
        at(data, i)
    at(b"\xff" * 16, 0)
    buffer = bytearray(data)
    add(buffer, 1)
    add(buffer, 0xFFFFFFFF)
    print(buffer == data)
    for i in [0, 3, 8, 30, 40, -15, -40, -41, 2**62]:
        for v in [0, 1, -1, 32767, 32768, 2**32 - 1, 2**32, 2**63, 2**64 - 1, 2**64]:
            put(bytearray(b"\xee" * 40), i, v)
    rebound()
    print(by_steps(2**62), by_steps(2**63 - 1), by_steps(-(2**63) + 9), by_steps(len(data) - 3))


main()
