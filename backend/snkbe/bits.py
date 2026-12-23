# SPDX-License-Identifier: MIT
"""Integer and float arithmetic at a width: what MIR's pure instructions compute.

An integer of N bits is kept as its *signed* value, -2**(N-1) to 2**(N-1) - 1, whatever the
instruction that made it, so an i64 always fits a 64-bit int: the module runs the same where `int`
wraps modulo 2**64 (Snakehead today) and where it does not (CPython). Unsigned operations work
from the signed value.

`struct` (the bits of a float) is the one import here that Snakehead's subset lacks today.
"""

from __future__ import annotations

import math
import struct


def wrap(x: int, bits: int) -> int:
    """x modulo 2**bits, as the signed value."""
    half = 1 << (bits - 1)
    if -half <= x < half:
        return x
    low = x & (half - 1)
    return low - half if x & half else low


def low_mask(bits: int) -> int:
    """The bits below the sign bit, all set."""
    return (1 << (bits - 1)) - 1


def least(bits: int) -> int:
    """The least signed value."""
    return -low_mask(bits) - 1


def ult(a: int, b: int, bits: int) -> bool:
    """a < b, both read as unsigned: flipping the sign bits turns it into a signed comparison."""
    flip = least(bits)
    return (a ^ flip) < (b ^ flip)


def lshr(a: int, n: int, bits: int) -> int:
    if n == 0:
        return a
    return (a >> n) & (low_mask(bits) >> (n - 1))


def sdiv(a: int, b: int) -> int:
    """Truncating, as every CPU's; b is not 0 and the result fits."""
    q = a // b
    return q + 1 if q * b != a and (a < 0) != (b < 0) else q


def udiv(a: int, b: int, bits: int) -> int:
    if b < 0:  # the divisor is 2**(bits-1) or more
        return 0 if ult(a, b, bits) else 1
    if a >= 0:
        return a // b
    q = (lshr(a, 1, bits) // b) << 1
    rest = wrap(a - q * b, bits)
    return wrap(q if ult(rest, b, bits) else q + 1, bits)


def add_overflows(a: int, b: int, r: int) -> bool:
    return ((a ^ r) & (b ^ r)) < 0


def sub_overflows(a: int, b: int, r: int) -> bool:
    return ((a ^ b) & (a ^ r)) < 0


def mul_overflows(a: int, b: int, r: int, bits: int) -> bool:
    """Whether r, a * b wrapped, is not the product."""
    if a == 0:
        return False
    if a == -1:
        return b == least(bits)
    return sdiv(r, a) != b


def umul_overflows(a: int, b: int, r: int, bits: int) -> bool:
    return a != 0 and udiv(r, a, bits) != b


def clz(a: int, bits: int) -> int:
    n = 0
    while n < bits and not (a >> (bits - 1 - n)) & 1:
        n += 1
    return n


def ctz(a: int, bits: int) -> int:
    n = 0
    while n < bits and not (a >> n) & 1:
        n += 1
    return n


def popcnt(a: int, bits: int) -> int:
    n = 0
    for i in range(bits):
        n += (a >> i) & 1
    return n


# ---- floats: an f32 is kept as the float (a double) of the same value


def f32_round(x: float) -> float:
    """The f32 nearest x; past the largest, an infinity."""
    if math.isinf(x) or math.isnan(x):
        return x
    try:
        value: float = struct.unpack("<f", struct.pack("<f", x))[0]
    except OverflowError:
        return math.copysign(math.inf, x)
    return value


def round_to(x: float, bits: int) -> float:
    return f32_round(x) if bits == 32 else x


def float_bits(x: float, bits: int) -> int:
    """The bits, as a signed integer. A NaN has the one pattern here: see MIR.md, "Floats"."""
    if math.isnan(x):
        return 0x7FC00000 if bits == 32 else 0x7FF8000000000000
    if bits == 32:
        low: int = struct.unpack("<i", struct.pack("<f", x))[0]
        return low
    full: int = struct.unpack("<q", struct.pack("<d", x))[0]
    return full


def bits_float(n: int, bits: int) -> float:
    if bits == 32:
        single: float = struct.unpack("<f", struct.pack("<i", n))[0]
        return single
    double: float = struct.unpack("<d", struct.pack("<q", n))[0]
    return double


def fdiv(a: float, b: float) -> float:
    if b != 0.0:
        return a / b
    if a == 0.0 or math.isnan(a):
        return math.nan
    return math.inf if math.copysign(1.0, a) == math.copysign(1.0, b) else -math.inf


def fsqrt(a: float) -> float:
    return math.nan if a < 0.0 else math.sqrt(a)


def whole(x: float) -> bool:
    """Whether x has no fraction to round away (or is an infinity or a NaN)."""
    return math.isnan(x) or abs(x) >= 4503599627370496.0


def ffloor(x: float) -> float:
    return x if whole(x) else math.copysign(float(math.floor(x)), x)


def fceil(x: float) -> float:
    return x if whole(x) else math.copysign(float(math.ceil(x)), x)


def ftrunc(x: float) -> float:
    return x if whole(x) else math.copysign(float(math.trunc(x)), x)


def fnearest(x: float) -> float:
    return x if whole(x) else math.copysign(float(round(x)), x)


def int_to_float(n: int, bits: int) -> float:
    """A signed integer, rounded once."""
    if bits == 32 and abs(n) >= 1 << 53:
        # below what an f32 keeps, only whether anything was there matters
        n = ((n >> 11) | (1 if n & 0x7FF else 0)) << 11
    return round_to(float(n), bits)


def uint_to_float(n: int, from_bits: int, bits: int) -> float:
    if n >= 0:
        return int_to_float(n, bits)
    if from_bits < 64:
        return int_to_float(n + (1 << from_bits), bits)
    return 2.0 * int_to_float(lshr(n, 1, 64) | (n & 1), bits)


def float_to_int(x: float, bits: int) -> int:
    """Saturating; a NaN gives 0."""
    if math.isnan(x):
        return 0
    limit = math.ldexp(1.0, bits - 1)
    if x >= limit:
        return low_mask(bits)
    if x <= -limit:
        return least(bits)
    return int(x)


def float_to_uint(x: float, bits: int) -> int:
    if math.isnan(x) or x <= 0.0:
        return 0
    limit = math.ldexp(1.0, bits - 1)
    if x >= 2.0 * limit:
        return -1
    if x >= limit:
        return int(x - limit) + least(bits)
    return int(x)
