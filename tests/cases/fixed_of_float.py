# SPDX-License-Identifier: MIT
"""A fixed-width conversion right around the int of a float: the low bits of the int math.floor(), ceil(), trunc(),
int() and round() give, however large, with no big int made, so that @noalloc code may do it."""
from __future__ import annotations

import math

from snakehead import i8, i16, i32, i64, noalloc, u8, u16, u32, u64


@noalloc
def cell(x: float, size: float) -> i32:
    return i32(math.floor(x / size))


@noalloc
def signed(x: float) -> tuple[i8, i16, i32, i64]:
    return (i8(math.floor(x)), i16(math.ceil(x)), i32(math.trunc(x)), i64(int(x)))


@noalloc
def unsigned(x: float) -> tuple[u8, u16, u32, u64]:
    return (u8(round(x)), u16(math.floor(x)), u32(math.ceil(x)), u64(math.trunc(x)))


@noalloc
def wide(x: float) -> tuple[i64, i64, i64, i64, i64]:
    return (i64(math.floor(x)), i64(math.ceil(x)), i64(math.trunc(x)), i64(round(x)), i64(int(x)))


def failing(x: float, how: int) -> str:
    try:
        if how == 0:
            return str(i32(math.floor(x)))
        if how == 1:
            return str(u64(math.ceil(x)))
        if how == 2:
            return str(i8(math.trunc(x)))
        if how == 3:
            return str(i64(round(x)))
        return str(u16(int(x)))
    except (ValueError, OverflowError) as e:
        return type(e).__name__ + ": " + str(e)


def values() -> list[float]:
    out = [0.0, -0.0, 0.5, 1.5, 2.5, -0.5, -1.5, -2.5, 0.49999999999999994, 127.5, 128.0, 255.5, 32767.5, 65535.9]
    for power in [31, 32, 52, 53, 62, 63, 64, 65, 100, 1000]:
        p = 2.0**power
        out += [p, math.nextafter(p, 0.0), math.nextafter(p, math.inf), p + 0.5, p * 1.5]
    out += [1e19, 1e300, 1.7976931348623157e308, 18446744073709549568.0 * 3.0]
    return out + [-x for x in out]



def main() -> None:
    print(cell(-1.0, 16.0), cell(33.0, 16.0), cell(1e30, 1.0))
    for x in values():
        print(x, signed(x), unsigned(x), wide(x))
    for how in range(5):
        print(failing(math.nan, how), "|", failing(math.inf, how), "|", failing(-math.inf, how), "|", failing(-3.5, how))


if __name__ == "__main__":
    main()
