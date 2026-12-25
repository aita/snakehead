# SPDX-License-Identifier: MIT
"""Writes cases.txt, CPython's results for compiler/ocaml/src/syntax/bigint.ml's test.

Run from this directory with CPython 3 (python3 gen_cases.py). Each line is an operation, its
operands and CPython's result, in decimal; the test reads the file and checks every line. The
operands are fixed values at the limb and machine boundaries and values drawn from a seeded
generator, so the file is the same at every run.
"""

import random

OPS2 = ["add", "sub", "mul", "fdiv", "fmod", "and", "or", "xor", "cmp"]
OPS1 = ["neg", "not", "hex", "oct", "bin", "bit_length", "float", "int64", "wrapped"]


def boundaries():
    out = [0, 1, 2, 3, 7, 10, 999999999, 1000000000]
    for k in (29, 30, 31, 32, 53, 54, 59, 60, 61, 62, 63, 64, 89, 90, 91, 120, 127, 128, 255, 256):
        out += [2**k - 1, 2**k, 2**k + 1]
    out += [2**1024 - 2**970, 2**1024 - 2**970 - 1, 2**1024, 2**53 + 1, 2**54 + 3, 10**30, 10**38]
    out += [(2**30 - 1) * sum(2 ** (30 * i) for i in range(k)) for k in (2, 3, 5)]   # every limb full
    return out + [-x for x in out if x]


def drawn(rng, n):
    out = []
    for _ in range(n):
        size = rng.choice([8, 31, 62, 63, 64, 65, 100, 128, 129, 200, 300])
        x = rng.getrandbits(rng.randint(1, size))
        out.append(-x if rng.random() < 0.5 else x)
    return out


def main():
    rng = random.Random(20261217)
    bounds = boundaries()
    lines = []
    pairs = [(rng.choice(bounds), rng.choice(bounds)) for _ in range(400)]
    values = drawn(rng, 300)
    pairs += [(rng.choice(values), rng.choice(values)) for _ in range(400)]
    pairs += [(rng.choice(values), rng.choice(bounds)) for _ in range(200)]
    for a, b in pairs:
        for op in OPS2:
            if op in ("fdiv", "fmod") and b == 0:
                continue
            r = {
                "add": lambda: a + b, "sub": lambda: a - b, "mul": lambda: a * b,
                "fdiv": lambda: a // b, "fmod": lambda: a % b,
                "and": lambda: a & b, "or": lambda: a | b, "xor": lambda: a ^ b,
                "cmp": lambda: (a > b) - (a < b),
            }[op]()
            lines.append(f"{op} {a} {b} {r}")
    for a in bounds + values:
        for op in OPS1:
            if op == "neg":
                r = str(-a)
            elif op == "not":
                r = str(~a)
            elif op in ("hex", "oct", "bin"):
                r = {"hex": hex, "oct": oct, "bin": bin}[op](a)
            elif op == "bit_length":
                r = str(a.bit_length())
            elif op == "float":
                try:
                    r = repr(float(a))
                except OverflowError:
                    r = "inf" if a > 0 else "-inf"
            elif op == "int64":
                r = str(a) if -(2**63) <= a < 2**63 else "none"
            else:
                r = str(((a + 2**63) % 2**64) - 2**63)
            lines.append(f"{op} {a} {r}")
        for k in (0, 1, 29, 30, 31, 63, 64, 65, 100):
            lines.append(f"shl {a} {k} {a << k}")
            lines.append(f"shr {a} {k} {a >> k}")
    for a in [0, 1, -1, 2, -2, 3, -3, 10, 2**30 - 1, 2**31, -(2**61), 12345678901234567] + values[:40]:
        for e in (0, 1, 2, 3, 7, 10, 31):
            lines.append(f"pow {a} {e} {a ** e}")
    with open("cases.txt", "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


main()
