# SPDX-License-Identifier: MIT
# int.from_bytes(): both orders, signed, any size, of bytes, bytearray and ints, and CPython's errors.
from typing import Literal


def told(b: bytes, note: str) -> bytes:
    print(note, end=" ")
    return b


def order(name: Literal["little", "big"], note: str) -> Literal["little", "big"]:
    print(note, end=" ")
    return name


def main() -> None:
    for b in [b"", b"\x00", b"\x7f", b"\x80", b"\xff\xfe", bytes(range(1, 9)), b"\xff" * 8, b"\x80" + b"\x00" * 7, bytes(range(200, 220))]:
        print(
            int.from_bytes(b),
            int.from_bytes(b, "little"),
            int.from_bytes(b, "big", signed=True),
            int.from_bytes(b, byteorder="little", signed=True),
        )
    print(int.from_bytes(bytearray(b"\x01\x02"), "big"), int.from_bytes([1, 2, 3], "little"), int.from_bytes((4, 5), "big"))
    print(int.from_bytes(byteorder=order("little", "order"), bytes=told(b"\x01\x00", "bytes")))
    for n in [0, 1, -1, 127, -128, 2**63, -(2**63), 2**200 + 7, -(2**200)]:
        print(int.from_bytes(n.to_bytes(26, "big", signed=True), "big", signed=True) == n)
    try:
        print(int.from_bytes([1, 256], "big"))
    except ValueError as e:
        print(e)
    header = b"\x00\x00\x01\x02rest"
    size = int.from_bytes(header[:4], "big")
    print(size, size + 1, list(range(size))[-1])


main()
