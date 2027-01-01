# snakehead: mode=python
# SPDX-License-Identifier: MIT
# int-size: 64
"""struct's formats of 8 bytes and random's seeds, whose limits are no ints of 64 bits."""
import random
import struct

SMALLEST = -9223372036854775807 - 1


def packed(form: str, value: int) -> None:
    try:
        print(form, struct.pack(form, value).hex())
    except struct.error as e:
        print(form, e)


def main() -> None:
    for form in ("<Q", ">Q", "<q", "Q", "N", "P", "<L", "<l", "<H", "<h", "<B", "<b"):
        for value in (0, 5, -1, 127, 255, 256, -129, 2**31, 2**32, -(2**31) - 1, 2**63 - 1, SMALLEST):
            packed(form, value)
    print(struct.unpack("<QqQ", struct.pack("<QqQ", 5, SMALLEST, 2**63 - 1)))
    for seed in (SMALLEST, SMALLEST + 1, -1, 0, 1, 2**32, 2**63 - 1):
        random.seed(seed)
        print(random.random(), random.randrange(1000))


main()
