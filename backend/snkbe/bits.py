# SPDX-License-Identifier: MIT
"""Integer and float arithmetic at a width: what MIR's pure instructions compute.

An integer of N bits is kept as its *signed* value, -2**(N-1) to 2**(N-1) - 1, whatever the
instruction that made it, so an i64 always fits a 64-bit int: the module runs the same where `int`
wraps modulo 2**64 (Snakehead today) and where it does not (CPython). Unsigned operations work
from the signed value. A float's bits are taken apart with `frexp` and put together with `ldexp`,
which are exact.
"""

from __future__ import annotations

import math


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


def is_signed(n: int, bits: int) -> bool:
    """Whether n is a signed value of this width."""
    return -1 <= n >> (bits - 1) <= 0


def fits(n: int, bits: int) -> bool:
    """Whether n is a signed or an unsigned one."""
    return -1 <= n >> (bits - 1) <= 1


def unsigned_text(n: int, bits: int) -> str:
    """The unsigned value of n, in decimal."""
    if n >= 0:
        return str(n)
    if bits < 64:
        return str(n + (1 << bits))
    tens = udiv(n, 10, 64)
    return f"{tens}{wrap(n - tens * 10, 64)}"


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


def log2(n: int) -> int:
    """Of a power of two."""
    return ctz(n, 64)


def popcnt(a: int, bits: int) -> int:
    n = 0
    for i in range(bits):
        n += (a >> i) & 1
    return n


# ---- floats: an f32 is kept as the float (a double) of the same value


def f32_round(x: float) -> float:
    """The f32 nearest x, ties to even; past the largest, an infinity."""
    if x == 0.0 or math.isinf(x) or math.isnan(x):
        return x
    exponent = max(math.frexp(x)[1] - 24, -149)  # of the f32's last bit
    r = math.ldexp(float(round(math.ldexp(x, -exponent))), exponent)
    if abs(r) >= 3.402823669209385e38:  # 2.0**128
        r = math.inf
    return math.copysign(r, x)


def round_to(x: float, bits: int) -> float:
    return f32_round(x) if bits == 32 else x


def float_bits(x: float, bits: int) -> int:
    """The bits, as a signed integer. A NaN has the one pattern here: MIR leaves it open."""
    fraction, bias = (23, 127) if bits == 32 else (52, 1023)
    top = 2 * bias + 1  # the exponent of the infinities and the NaNs
    if math.isnan(x):
        return (2 * top + 1) << (fraction - 1)
    size = abs(x)
    if math.isinf(x):
        n = top << fraction
    elif size == 0.0:
        n = 0
    else:
        exponent = math.frexp(size)[1] - 1 + bias
        if exponent < 1:  # subnormal: no leading one, the least exponent
            n = int(math.ldexp(size, bias - 1 + fraction))
        else:
            leading = int(math.ldexp(size, fraction + bias - exponent))
            n = leading + ((exponent - 1) << fraction)
    return n + least(bits) if math.copysign(1.0, x) < 0.0 else n


def bits_float(n: int, bits: int) -> float:
    fraction, bias = (23, 127) if bits == 32 else (52, 1023)
    top = 2 * bias + 1
    exponent = (n >> fraction) & top
    rest = n & ((1 << fraction) - 1)
    if exponent == top:
        size = math.nan if rest else math.inf
    elif exponent == 0:
        size = math.ldexp(float(rest), 1 - bias - fraction)
    else:
        size = math.ldexp(float(rest + (1 << fraction)), exponent - bias - fraction)
    return -size if n < 0 else size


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
