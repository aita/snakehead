# SPDX-License-Identifier: MIT
"""s[i], for c in s, slices and len() of ASCII and other strs, ns per operation (bench/str_list/README.md)."""
from __future__ import annotations

from time import perf_counter

ASCII = "abcdefg hijklmnopqrstuvwxyz0123456789"
JA = "吾輩は猫である。名前はまだ無い😀🎉abc"


def make(unit: str, n: int) -> str:
    return (unit * (n // len(unit) + 1))[:n]


def picks(n: int, count: int) -> list[int]:
    x = 12345
    out: list[int] = []
    for _ in range(count):
        x = (x * 1103515245 + 12345) % 2147483648
        out.append((x >> 8) % n)
    return out


def seq(s: str, rounds: int) -> int:
    t = 0
    n = len(s)
    for _ in range(rounds):
        for i in range(n):
            t += ord(s[i])
    return t


def seq_str(s: str, rounds: int) -> int:
    t = 0
    n = len(s)
    keep = ""
    for _ in range(rounds):
        for i in range(n):
            keep = s[i]
            t += len(keep)
    return t


def cmp(s: str, rounds: int) -> int:
    t = 0
    n = len(s)
    for _ in range(rounds):
        for i in range(n):
            if s[i] == "a":
                t += 1
    return t


def rand(s: str, at: list[int], rounds: int) -> int:
    t = 0
    for _ in range(rounds):
        for i in at:
            t += ord(s[i])
    return t


def rev(s: str, rounds: int) -> int:
    t = 0
    n = len(s)
    for _ in range(rounds):
        for i in range(n - 1, -1, -1):
            t += ord(s[i])
    return t


def each(s: str, rounds: int) -> int:
    t = 0
    for _ in range(rounds):
        for c in s:
            t += ord(c)
    return t


def slices(s: str, at: list[int], rounds: int) -> int:
    t = 0
    for _ in range(rounds):
        for i in at:
            t += len(s[i:i + 8])
    return t


def lens(both: list[str], rounds: int) -> int:
    t = 0
    for i in range(rounds):
        t += len(both[i & 1])
    return t


def report(name: str, kind: str, n: int, ops: int, seconds: float, check: int) -> None:
    print(f"{name} {kind} {n} {seconds * 1e9 / ops:.2f} {check}")


def main() -> None:
    total = 400000
    for n in [16, 64, 120, 136, 1000, 10000, 100000]:
        for kind, unit in [("ascii", ASCII), ("ja", JA)]:
            s = make(unit, n)
            at = picks(n, 1000)
            rounds = max(1, total // n)
            r2 = total // 1000
            for name in ["seq", "seq_str", "cmp", "rand", "rev", "each", "slice", "len"]:
                best = 1e9
                check = 0
                ops = rounds * n
                for _ in range(5):
                    start = perf_counter()
                    if name == "seq":
                        check = seq(s, rounds)
                    elif name == "seq_str":
                        check = seq_str(s, rounds)
                    elif name == "cmp":
                        check = cmp(s, rounds)
                    elif name == "rand":
                        check = rand(s, at, r2)
                        ops = r2 * 1000
                    elif name == "rev":
                        check = rev(s, rounds)
                    elif name == "each":
                        check = each(s, rounds)
                    elif name == "slice":
                        check = slices(s, at, r2)
                        ops = r2 * 1000
                    else:
                        check = lens([s, s + "x"], total)
                        ops = total
                    best = min(best, perf_counter() - start)
                report(name, kind, n, ops, best, check)


main()
