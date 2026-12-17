# SPDX-License-Identifier: MIT
"""Writes int_big_cases.txt, CPython's results for tests/runtime/int_big.cpp (snakehead::bigint).

Run from this directory with CPython 3 (python3 int_big_cases.py). Each line is an operation,
its operands and CPython's result, separated by spaces: an int in hex (`-0x1f`: no limit on
its size, where decimal text has one), a float as repr() writes it, a str() result as it is,
or `!Class:message` where CPython raises. ZeroDivisionError's text is CPython
3.14's ("division by zero" for //, % and divmod alike), whichever CPython writes the file.
The operands are fixed values at the boundaries (the small word's 2**62, the 30-bit digit,
64 bits, the float's range) and values drawn from a seeded generator, so the file is the same
at every run.
"""

import math
import random


def boundaries():
    out = [0, 1, 2, 3, 7, 10, 999999999, 10**9]
    for k in (29, 30, 31, 52, 53, 54, 59, 60, 61, 62, 63, 64, 65, 89, 90, 91, 127, 128, 200):
        out += [2**k - 1, 2**k, 2**k + 1]
    out += [2**1024 - 2**970, 2**1024 - 2**970 - 1, 2**1024, 2**53 + 1, 2**54 + 3, 10**30, 10**38]
    out += [(2**30 - 1) * sum(2 ** (30 * i) for i in range(k)) for k in (2, 3, 5)]
    return out + [-x for x in out if x]


def drawn(rng, n):
    out = []
    for _ in range(n):
        size = rng.choice([8, 31, 62, 63, 64, 65, 100, 128, 129, 200, 300, 700])
        x = rng.getrandbits(rng.randint(1, size))
        out.append(-x if rng.random() < 0.5 else x)
    return out


def err(e):
    name = type(e).__name__
    text = str(e)
    if name == "ZeroDivisionError":
        text = "division by zero"
    return f"!{name}:{text}"


def run(f):
    try:
        r = f()
    except (ValueError, OverflowError, ZeroDivisionError, IndexError) as e:
        return err(e)
    if isinstance(r, float):
        return repr(r)
    return r


def main():
    rng = random.Random(20261217)
    bounds = boundaries()
    values = drawn(rng, 250)
    floats = [0.0, -0.0, 0.5, -0.5, 1.0, 1.5, -1.5, 2.0**62, -(2.0**62), 2.0**63, 2.0**64, 1e300, -1e300,
              2.0**1023, 4503599627370495.5, 9007199254740993.0, float("inf"), float("-inf"), float("nan"),
              1e-300, 123456789012345678901234567890.0]
    floats += [math.ldexp(rng.uniform(-1, 1), rng.randint(0, 1023)) for _ in range(150)]
    lines = []

    def add(*parts):
        lines.append(" ".join(p if isinstance(p, str) else hex(p) for p in parts))

    pairs = [(rng.choice(bounds), rng.choice(bounds)) for _ in range(400)]
    pairs += [(rng.choice(values), rng.choice(values)) for _ in range(300)]
    pairs += [(rng.choice(values), rng.choice(bounds)) for _ in range(200)]
    pairs += [(a, b) for a in (2**62, -(2**62), 2**62 - 1, -(2**62) - 1) for b in (0, 1, -1, 2, -2, True, False)]
    for a, b in pairs:
        a, b = int(a), int(b)
        add("add", a, b, a + b)
        add("sub", a, b, a - b)
        add("mul", a, b, a * b)
        add("fdiv", a, b, run(lambda: a // b))
        add("fmod", a, b, run(lambda: a % b))
        add("and", a, b, a & b)
        add("or", a, b, a | b)
        add("xor", a, b, a ^ b)
        add("cmp", a, b, (a > b) - (a < b))
        add("tdiv", a, b, run(lambda: a / b))
    for a in [10**4299, -(10**4299), 10**4300 - 1, -(10**4300) + 1, 10**4300, -(10**4300), 2**14300]:
        add("str", a, run(lambda: str(a)))
    for a in bounds + values:
        add("neg", a, -a)
        add("abs", a, abs(a))
        add("invert", a, ~a)
        add("hash", a, hash(a))
        add("bitlen", a, a.bit_length())
        add("float", a, run(lambda: float(a)))
        add("str", a, run(lambda: str(a)))
        add("hex", a, hex(a))
        add("oct", a, oct(a))
        add("bin", a, bin(a))
        add("i64", a, a if -(2**63) <= a < 2**63 else "none")
        add("u64", a, a if 0 <= a < 2**64 else "none")
        add("low64", a, a % 2**64)
        add("index", a, a if -(2**63) <= a < 2**63 else "!IndexError:cannot fit 'int' into an index-sized integer")
        if a not in bounds and a not in values[:100]:
            continue
        for k in (0, 1, 30, 31, 62, 63, 64, 100, -1, 2**70):
            add("shl", a, k, run(lambda: a << k) if k != 2**70 or a == 0 else "!OverflowError:too many digits in integer")
            add("shr", a, k, run(lambda: a >> k))
        for x in (floats[:21] if a in bounds else []) + rng.sample(floats, 4):
            r = 2 if math.isnan(x) else (a > x) - (a < x)
            add("cmpf", a, repr(x), r)
    for x in floats:
        add("fromf", repr(x), run(lambda: int(x)))
    for a in [0, 1, -1, 2, -2, 3, -3, 10, 2**30 - 1, 2**31, -(2**61), 2**62, 12345678901234567] + values[:30]:
        for e in (0, 1, 2, 3, 7, 10, 31, 64):
            if abs(a).bit_length() * e < 20000:
                add("pow", a, e, a**e)
        for m in (0, 1, -1, 7, -7, 2**61 - 1, 2**64 + 13, -(10**30 + 57), 2**200 + 1):
            for e in (0, 1, 5, 2**70 + 3, -1, -5):
                add("powm", a, e, m, run(lambda: pow(a, e, m)))
    for a in (0, 1, -1):
        add("pow", a, 2**70 + 1, a ** (2**70 + 1))
    for base in (2, 8, 10, 16, 36, 3, 7):
        for x in values[:20] + [0, 1, 2**64, 10**4299, 10**4300]:
            digits = "0123456789abcdefghijklmnopqrstuvwxyz"
            n, s = abs(x), ""
            while n:
                n, r = divmod(n, base)
                s = digits[r] + s
            s = s or "0"
            if len(s) > 10000:
                continue
            sign = "-" if x < 0 else "+"
            add("fromstr", base, sign + s, run(lambda: int(("-" if x < 0 else "") + s, base)))
    with open("int_big_cases.txt", "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


main()
