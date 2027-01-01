# SPDX-License-Identifier: MIT
# snakehead: mode=python
from enum import IntEnum, Enum
import math, json
class K(IntEnum):
    A = 1
    B = 2
    C = 5
k = K.A
def f(n: int) -> int: return n + 1
def fl(n: float) -> float: return n + 0.5
def g(n):
    if isinstance(n, int): return n + 1
    return "no"
def h(n):
    match n:
        case 1: return "one"
        case K.B: return "b"
        case int(): return "int"
        case _: return "?"
def sl():
    a = [0] * 3
    a[k] = 9
    del a[K.B]
    return a
def aug():
    x = 5
    x += k
    y = K.A
    y += 1
    return x, y
def loop():
    s = 0
    for i in range(K.C): s += i
    return s
tests = [
    lambda: (str(k), repr(k), f"{k:03d}", f"{k}", "%d %s" % (k, k)),
    lambda: (k == 1, 1 == k, k != 1, k < 2, 2 > k, k == K.A, k is K.A, K(2) is K.B),
    lambda: (k + 1, 1 + k, k * 3, 3 - k, -k, ~k, abs(k), k | 4, 4 | k, 7 // K.B, 2 ** K.B, k / K.B, divmod(7, K.B)),
    lambda: k + K.B,
    lambda: isinstance(k, int),
    lambda: (isinstance(k, K), isinstance(k, Enum), isinstance(k, str), type(k)),
    lambda: [10, 20, 30][k],
    lambda: "abc"[k],
    lambda: [1, 2, 3][K.A:],
    lambda: (1, 2)[k],
    lambda: {1: "one"}[k],
    lambda: {K.A: "x"}[1],
    lambda: (1 in {K.A}, K.A in [1], K.A in {1: 0}, {K.A, 1}),
    lambda: sum([K.A, K.B]),
    lambda: (max([K.A, K.B]), sorted([K.C, K.A, 3]), min(K)),
    lambda: list(range(K.C)),
    lambda: "ab" * K.B,
    lambda: K.B * "ab",
    lambda: [0] * K.B,
    lambda: (int(k), float(k), bool(k), str(k), hash(k) == hash(1)),
    lambda: round(K.C),
    lambda: (hex(K.C), bin(K.C)),
    lambda: chr(K.C + 60),
    lambda: chr(K.C),
    lambda: pow(2, K.B),
    lambda: f(k),
    lambda: fl(k),
    lambda: (g(k), g("a"), g(3)),
    lambda: (h(k), h(K.B), h(K.C), h("x")),
    lambda: math.sqrt(K.C),
    lambda: math.gcd(K.C, 10),
    lambda: json.dumps([K.A, {"a": K.B}]),
    lambda: json.dumps({K.A: 1}),
    lambda: (k.bit_length(), k.name, k.value, len(K), [m for m in K], K["B"]),
    lambda: k == 1.0,
    lambda: (k == "a", k != None),
    lambda: k + "a",
    lambda: k < "a",
    lambda: sl(),
    lambda: aug(),
    lambda: loop(),
    lambda: (any([K.A]), all([K.A])),
    lambda: bytes([K.A]),
    lambda: "{:>4}".format(k),
    lambda: isinstance(K.B, (str, int)),
    lambda: "abc".find("c", K.A),
    lambda: "x,y,z".split(",", K.A),
    lambda: [K.A] == [1],
    lambda: (K.A, 2) == (1, 2),
    lambda: (K.A, 2) < (1, 3),
    lambda: K(3),
    lambda: "abc"[K.A:K.B],
    lambda: str(K.B).zfill(3),
    lambda: "a".ljust(K.C, "-"),
    lambda: list(enumerate("ab", K.B)),
    lambda: [3, 1, 2].index(K.A),
    lambda: isinstance(True, K),
    lambda: "%05d|%x|%s|%r" % (K.C, K.C, K.C, K.C),
    lambda: K.A if K.A else 0,
    lambda: not K.A,
    lambda: (k.numerator, k.real),
    lambda: k.to_bytes(2, "big"),
]
for i, t in enumerate(tests):
    try: print(i, t())
    except Exception as e: print(i, type(e).__name__, e)
