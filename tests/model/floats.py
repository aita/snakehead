# SPDX-License-Identifier: MIT
"""Random floats (tests/model_test.py): written and read, formatted, rounded, compared and
computed with, from random bits, short decimals, halves and values near the limits."""

import math

from rng import Rng, steps

SPECIAL: list[float] = [0.0, -0.0, 1.0, -1.0, 0.5, 1.5, 2.5, 0.1, 1e16, 1e17, 123456789012345680.0, 1e22, 1e23, 9007199254740992.0, 9007199254740993.0,
                        5e-324, 2.2250738585072014e-308, 1.7976931348623157e308, float("inf"), float("-inf"), float("nan"), 1e-4, 1e-5, 0.0001234,
                        99999.5, 999999.5, 0.99999999, 4611686018427387904.0, 9223372036854775807.0, -9223372036854775808.0, 1e100, 3.0]


def number(r: Rng) -> float:
    k = r.below(8)
    if k == 0:
        return SPECIAL[r.below(len(SPECIAL))]
    if k == 1:
        m = (r.word() << 21 | r.below(2**21)) + 2**52
        return math.ldexp(float(m), r.between(-1126, 971)) * (1.0 if r.chance(50) else -1.0)
    if k == 2:
        return r.between(-100000, 100000) / 10 ** r.between(0, 8)
    if k == 3:
        return r.between(-4000, 4000) / 2 ** r.between(0, 9)
    if k == 4:
        return float(r.between(0, 2**32) * r.word())
    if k == 5:
        return math.nextafter(10.0 ** r.between(-20, 25), math.inf if r.chance(50) else 0.0)
    if k == 6:
        return 10.0 ** r.between(-300, 300) * r.between(1, 99)
    return float(r.between(-20, 20))


def text(r: Rng) -> str:
    """Text float() may or may not take."""
    out: list[str] = []
    for _ in range(r.between(1, 5)):
        out.append(["0", "00", "12", "9999999999", "123456789", ".", "e", "E-", "e+3", "_", "-", "+", " ", "inf", "nan", "5", "1", "\t", "x", "٣"][r.below(20)])
    return "".join(out)


def spec(r: Rng) -> str:
    s = ["", "", "<", ">", "^", "=", "*<", "é^", "0="][r.below(9)]
    s += ["", "", "+", "-", " "][r.below(5)]
    s += ["", "", "z"][r.below(3)]
    s += ["", "", "#"][r.below(3)]
    s += ["", "0", "", ""][r.below(4)]
    s += ["", str(r.below(40))][r.below(2)]
    s += ["", "", ",", "_"][r.below(4)]
    s += ["", "." + str(r.below(25)), "." + str(r.below(4)), "." + str(r.below(12)) + ",_"[r.below(2)]][r.below(4)]
    return s + ["", "e", "E", "f", "F", "g", "G", "%", "n"][r.below(9)]


def step(r: Rng, regs: list[float]) -> str:
    i = r.below(4)
    a = regs[i]
    b = regs[r.below(4)] if r.chance(40) else number(r)
    op = r.below(24)
    if op < 3:
        regs[i] = number(r)
        return f"new {regs[i]!r} {str(regs[i])}"
    if op == 3:
        regs[i] = a + b
    elif op == 4:
        regs[i] = a - b
    elif op == 5:
        regs[i] = a * b
    elif op == 6:
        regs[i] = a / b
    elif op == 7:
        regs[i] = a // b
    elif op == 8:
        regs[i] = a % b
    elif op == 9:
        q, m = divmod(a, b)
        return f"divmod {q!r} {m!r}"
    elif op == 10:
        regs[i] = abs(a) ** r.between(-5, 5)
    elif op < 14:
        s = spec(r)
        return f"format {s!r} {a:{s}}| {b:{s}}|"
    elif op == 14:
        s = text(r)
        return f"parse {ascii_text(s)} {float(s)!r}"
    elif op == 15:
        assert a != a or float(repr(a)) == a
        assert a != a or math.isinf(a) or float(f"{a:.17g}") == a
        return f"same {a!r} {b!r}"
    elif op == 16:
        k = r.between(-25, 25)
        return f"round {k} {round(a, k)!r} {round(b, 2)!r}"
    elif op == 17:
        return f"int {int(a)} {round(a)}"
    elif op == 18:
        return f"compare {a < b} {a <= b} {a == b} {a != b} {a > b} {a >= b} {bool(a)}"
    elif op == 19:
        n = r.between(-20, 20) * 2 ** r.below(70) + r.between(-1, 1)
        return f"with int {n} {n < a} {n == a} {n >= a} {n < b}"
    elif op == 20:
        return f"math {math.floor(a)} {math.ceil(a)} {math.trunc(a)} {math.fmod(a, b)!r}"
    elif op == 21:
        xs = [a, b, regs[0], regs[1], regs[2], regs[3], 1e16, 1.0, -1e16]
        return f"sum {sum(xs, 0.0)!r} {math.fsum(xs)!r}"
    elif op == 22:
        return f"sort {sorted([b, a, regs[0], 0.5, regs[1], -0.0, 0.0, regs[2]])} {min(a, b)!r} {max(a, b)!r}"
    else:
        x, e = math.frexp(a)
        # (the sign of a nan that arithmetic gives is the machine's choice)
        return f"parts {x!r} {e} {0.0 if math.isnan(a) else math.copysign(1.0, a)!r} {math.isnan(a)} {math.isfinite(a)} {math.ulp(a)!r}"
    return f"{op} {regs[i]!r}"


def ascii_text(s: str) -> str:
    return " ".join([str(ord(ch)) for ch in s])


def main() -> None:
    seed, order = steps()
    regs = [1.0, 0.1, -2.5, 1e16]
    for n in order:
        r = Rng(seed, n)
        try:
            line = step(r, regs)
        except (ValueError, OverflowError, ZeroDivisionError) as e:
            line = f"{type(e).__name__}: {ascii_text(str(e)) if str(e)[-1] == "'" else str(e)}"
        print(n, line)


main()
