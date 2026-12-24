# SPDX-License-Identifier: MIT
"""Random arithmetic on ints of any size (tests/model_test.py): every operator, the conversions,
pow() with a modulus and the shifts, with values near the limits of the words the runtime uses."""

import math

from rng import Rng, steps

EDGES: list[int] = [0, 1, 2, 3, 7, 10, 15, 2**15, 2**30, 2**31, 2**32, 2**45, 2**53, 2**60, 2**61, 2**61 - 1, 2**62, 2**63, 2**64, 2**90, 2**120,
                    2**126, 2**127, 2**128, 2**300, 2**1000, 10**9, 10**18, 10**19, 10**100]


def number(r: Rng) -> int:
    k = r.below(10)
    if k < 4:
        n = EDGES[r.below(len(EDGES))] + r.between(-3, 3)
    elif k < 6:
        n = r.between(0, 20)
    elif k == 6:
        n = 0
        for _ in range(r.between(1, 9)):
            n = n << 32 | r.word()
    elif k == 7:   # long runs of ones and zeros
        n = 0
        for _ in range(r.between(1, 6)):
            size = r.between(1, 70)
            n = (n << size) | ((1 << size) - 1 if r.chance(50) else 0)
    elif k == 8:
        n = 1
        for _ in range(r.between(1, 40)):
            n = n * r.between(2, 2**31)
    else:
        n = r.word() >> r.below(32)
    return -n if r.chance(40) else n


def show(n: int) -> str:
    s = str(n)
    return s if len(s) < 200 else s[:60] + "..." + str(len(s)) + "..." + s[-60:] + " " + str(n % 1000000007)


def step(r: Rng, regs: list[int]) -> str:
    i = r.below(4)
    a = regs[i]
    b = regs[r.below(4)] if r.chance(60) else number(r)
    if a.bit_length() > 6000:
        regs[i] = number(r)
        return "new " + show(regs[i])
    op = r.below(44)
    if op < 4:
        a += b
    elif op < 8:
        a -= b
    elif op < 12:
        a *= b
    elif op < 15:
        a //= b
    elif op < 18:
        a %= b
    elif op == 18:
        a &= b
    elif op == 19:
        a |= b
    elif op == 20:
        a ^= b
    elif op == 21:
        a = ~a
    elif op == 22:
        a = -a
    elif op == 23:
        a = abs(a)
    elif op == 24:
        a <<= r.between(-1, 200)
    elif op == 25:
        a >>= r.between(-1, 200)
    elif op == 26:
        e = r.between(0, 9)
        a = a**e
    elif op == 27:
        q, m = divmod(a, b)
        assert q * b + m == a
        return f"divmod {show(q)} {show(m)}"
    elif op == 28:
        c = number(r)
        e = abs(number(r)) % 2**70 if r.chance(90) else -r.between(1, 9)
        return f"pow {show(a)} {show(e)} {show(c)} = {show(pow(a, e, c))}"
    elif op == 29:
        return f"compare {a < b} {a <= b} {a == b} {a != b} {a > b} {a >= b}"
    elif op == 30:
        return f"truediv {a / b!r}"
    elif op == 31:
        return f"float {float(a)!r} {a < float(b)} {a == float(b)} {a >= float(b)}"
    elif op == 32:
        return f"hash {hash(a)} {hash(b)} {bool(a)}"
    elif op == 33:
        return f"text {show(int(str(a)) - a)} {a:,} {a:_x} {a:#o} {a:b}"[:900]
    elif op == 34:
        base = r.between(2, 36)
        digits = "0123456789abcdefghijklmnopqrstuvwxyz"[:base]
        n = abs(a)
        out: list[str] = []
        while n > 0 and len(out) < 300:
            n, m = divmod(n, base)
            out.append(digits[m])
        s = "".join(out)[::-1]
        return f"base {base} {show(int(s, base))}"
    elif op == 35:
        w = r.between(0, 90)
        return f"format {a:{w}} {a:<{w}}| {a:^{w}}| {a:+0{w},} {a:e} {a:.3f}"[:900]
    elif op == 36:
        a = abs(a)
        root = math.isqrt(a)
        assert root * root <= a < (root + 1) * (root + 1)
        return f"isqrt {show(root)}"
    elif op == 37:
        return f"gcd {show(math.gcd(a, b))} {show(math.lcm(a, b))}"
    elif op == 38:
        return f"bits {a.bit_length()} {a & 0xFFFFFFFF} {a >> 3 & 7} {(a << 13) & 0xFFFFFFFFFFFFFFFF}"
    elif op == 39:
        k = r.between(-30, 3)
        return f"round {k} {show(round(a, k))}"
    elif op == 40:
        return f"small {(a & 0xFFFF) * (b & 0xFFFF)} {(a % 1000) - (b % 1000)} {min(a, b) == a} {max(a, b) == b}"
    elif op == 41:
        f = a / 7
        return f"back {show(int(f))} {show(round(f))} {show(math.floor(f))} {show(math.ceil(f))} {show(math.trunc(f))}"
    elif op == 42:
        xs = [a, b, -a, a + 1, b - 1]
        return f"list {show(sum(xs))} {[show(x) for x in sorted(xs)]} {xs.index(b)} {b in xs} {len(set(xs))}"
    else:
        a = number(r)
    regs[i] = a
    return f"{op} {show(a)}"


def main() -> None:
    seed, order = steps()
    regs = [1, -7, 2**62, 2**100]
    for n in order:
        r = Rng(seed, n)
        try:
            line = step(r, regs)
        except (ValueError, OverflowError, ZeroDivisionError) as e:
            line = f"{type(e).__name__}: {e}"
        print(n, line)


main()
