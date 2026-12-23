# SPDX-License-Identifier: MIT
"""The arithmetic of bits.py against CPython's own integers and `struct`, on edge and random values."""

from __future__ import annotations

import math
import random
import struct

import harness
from snkbe import bits


def unsigned(a: int, n: int) -> int:
    return a % (1 << n)


def main() -> None:
    rng = random.Random(1)
    count = 0
    for n in [8, 16, 32, 64]:
        half = 1 << (n - 1)
        edges = [0, 1, 2, 3, -1, -2, half - 1, half - 2, -half, -half + 1, half // 2]
        values = edges + [rng.randint(-half, half - 1) for _ in range(60)]
        for a in values:
            assert bits.wrap(a + 5 * (1 << n), n) == a
            assert bits.unsigned_text(a, n) == str(unsigned(a, n))
            assert bits.clz(a, n) == n - unsigned(a, n).bit_length()
            assert bits.popcnt(a, n) == unsigned(a, n).bit_count()
            for b in values:
                ua, ub = unsigned(a, n), unsigned(b, n)
                assert bits.ult(a, b, n) == (ua < ub)
                k = ub % n
                assert bits.lshr(a, k, n) == bits.wrap(ua >> k, n)
                r = bits.wrap(a * b, n)
                assert bits.mul_overflows(a, b, r, n) == (r != a * b)
                assert bits.umul_overflows(a, b, r, n) == (unsigned(r, n) != ua * ub)
                assert bits.add_overflows(a, b, bits.wrap(a + b, n)) == (not -half <= a + b < half)
                assert bits.sub_overflows(a, b, bits.wrap(a - b, n)) == (not -half <= a - b < half)
                if b != 0:
                    assert bits.udiv(a, b, n) == bits.wrap(ua // ub, n)
                    if not (a == -half and b == -1):
                        exact = abs(a) // abs(b)
                        assert bits.sdiv(a, b) == (exact if (a < 0) == (b < 0) else -exact)
                count += 1
    for n, code, whole in [(32, "<f", "<i"), (64, "<d", "<q")]:
        half = 1 << (n - 1)
        fraction = 23 if n == 32 else 52
        patterns = [0, 1, -half, -half + 1, half - 1, (1 << fraction) - 1, 1 << fraction]
        patterns += [rng.randint(-half, half - 1) for _ in range(20000)]
        patterns += [rng.randint(0, 1 << (fraction + 1)) for _ in range(2000)]  # subnormals
        for p in patterns:
            x = struct.unpack(code, struct.pack(whole, p))[0]
            y = bits.bits_float(p, n)
            assert (x != x and y != y) or struct.pack("<d", x) == struct.pack("<d", y), hex(p)
            assert x != x or bits.float_bits(x, n) == p, hex(p)
            count += 1
    for _ in range(30000):
        x = struct.unpack("<d", rng.randbytes(8))[0]
        if rng.random() < 0.8:  # near f32's range, and halfway between two f32s
            x = math.ldexp(rng.randint(1 << 24, 1 << 25) + rng.choice([0, 0.5, 0.25]), rng.randint(-176, 104))
        try:
            want = struct.unpack("<f", struct.pack("<f", x))[0]
        except OverflowError:
            want = math.copysign(math.inf, x)
        got = bits.f32_round(x)
        assert (x != x and got != got) or harness.show(want) == harness.show(got), x
        count += 1
    for i in range(20000):
        u = rng.randint(0, (1 << 64) - 1) >> rng.randint(0, 40)
        s = bits.wrap(u, 64)
        for n in [32, 64]:
            # the nearest float of n bits, by exact arithmetic
            for whole_value, got in [(s, bits.int_to_float(s, n)), (u, bits.uint_to_float(s, 64, n))]:
                keep = 24 if n == 32 else 53
                drop = max(abs(whole_value).bit_length() - keep, 0)
                q, rest = abs(whole_value) >> drop, abs(whole_value) & ((1 << drop) - 1)
                middle = (1 << drop) >> 1
                q += 1 if drop and (rest > middle or (rest == middle and q & 1)) else 0
                assert got == math.copysign(float(q << drop), whole_value or 1), whole_value
                count += 1
    print(f"bits: {count} checks")


if __name__ == "__main__":
    main()
