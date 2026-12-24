# SPDX-License-Identifier: MIT
"""Random values of several types in containers (tests/model_test.py): lists of floats (nans
included), of strs and of tuples, dicts keyed by floats, tuples, bools and unions, format specs
of ints, fixed-width integers, and the iterators over them while they change."""

import heapq
import itertools
from bisect import bisect_left, bisect_right, insort
from collections.abc import Iterator

from snakehead.types import i8, i32, i64, u8, u32, u64

from rng import Rng, ascii_of, steps

FLOATS: list[float] = [0.0, -0.0, 1.0, 1.5, -2.5, 1e300, -1e-300, float("inf"), float("-inf"), 2.0**53, 2.0**63, 0.1, 3.0]
WORDS: list[str] = ["", "a", "b", "ab", "é", "éa", "漢", "😀", "\uffff", "zz", "Z", "_", "10", "9", "a\x00", "a"]


def real(r: Rng) -> float:
    return FLOATS[r.below(len(FLOATS))] if r.chance(60) else r.between(-9, 9) / 4


def word(r: Rng) -> str:
    return WORDS[r.below(len(WORDS))]


def doubled(ts: list[tuple[int, str]]) -> Iterator[int]:
    for a, b in ts:
        if b:
            yield a * 2


class State:
    def __init__(self) -> None:
        self.fs: list[float] = []
        self.ws: list[str] = []
        self.ts: list[tuple[int, str]] = []
        self.bs: list[bool] = [True, False]
        self.nested: list[list[int]] = [[1], [], [2, 3]]
        self.by_float: dict[float, int] = {}
        self.by_tuple: dict[tuple[int, str], float] = {}
        self.by_union: dict[int | str, int] = {}
        self.heap: list[int] = []
        self.seen: set[tuple[int, str]] = set()


def spec_of_int(r: Rng) -> str:
    s = ["", "", "<", ">", "^", "=", "*<", "é^", "0="][r.below(9)]
    s += ["", "", "+", "-", " "][r.below(5)]
    s += ["", "", "#"][r.below(3)]
    s += ["", "0", "", ""][r.below(4)]
    s += ["", str(r.below(40))][r.below(2)]
    s += ["", "", ",", "_"][r.below(4)]
    return s + ["", "d", "x", "X", "o", "b", "n", "e", "f", "g", "%", "c"][r.below(12)]


def fixed(r: Rng) -> str:
    a = r.between(-(2**40), 2**40) * r.between(1, 2**20)
    b = r.between(-300, 300)
    x, y = i32(a & 0x7FFFFFFF), i32(b)
    p, q = u8(a & 255), u8(b & 255)
    m, n = i64(a), i64(b)
    c, d = u64(a & (2**64 - 1)), u64(b & (2**64 - 1))
    e = i8((a & 255) - 128)
    f = u32(a & 0xFFFFFFFF)
    s = r.below(8)
    out = f"{x + y} {x * y} {x - y} {p + q} {p * q} {p - q} {m * n} {m + n} {c + d} {c * d} {c - d} {e + e} {e * e} {-e} {f + f} {f * f}"
    out += f" {x & y} {x | y} {x ^ y} {~x} {p << s} {p >> s} {m >> s} {c >> s} {f << s} {x < y} {c > d} {int(c) + 1} {float(m)!r}"
    if b != 0:
        out += f" {m // n} {m % n} {x // y} {x % y} {c // d} {c % d}"
    return out


def step(r: Rng, st: State) -> str:
    op = r.below(40)
    if op < 3:
        st.fs.append(real(r))
        st.ws.append(word(r) + word(r))
        st.ts.append((r.between(-3, 3), word(r)))
        return f"{len(st.fs)}"
    if op == 3:
        st.fs.append(float("nan"))
        st.fs.sort(reverse=r.chance(50))
        return f"{st.fs}"
    if op == 4:
        st.fs.sort(key=lambda x: -x)
        return f"{st.fs}"
    if op == 5:
        return f"{sorted(st.fs)[:30]} {sum(st.fs, 0.0)!r}"
    if op == 6:
        st.ws.sort(reverse=r.chance(50))
        return ascii_of(str(st.ws))
    if op == 7:
        return ascii_of(str(sorted(st.ws, key=lambda w: (len(w), w))) + max(st.ws) + min(st.ws))
    if op == 8:
        st.ts.sort()
        return ascii_of(str(st.ts))
    if op == 9:
        st.ts.sort(key=lambda t: t[1], reverse=True)
        return ascii_of(str(st.ts) + str(max(st.ts)) + str(min(st.ts, key=lambda t: (t[1], -t[0]))))
    if op == 10:
        w = word(r)
        return f"{w in st.ws} {st.ws.count(w)} {st.ws.index(w)}"
    if op == 11:
        a = r.between(-9, 9)
        b = r.between(-9, 9)
        st.ws[a:b] = [word(r) for _ in range(r.below(4))]
        return ascii_of("|".join(st.ws))
    if op == 12:
        del st.fs[r.between(-9, 9):r.between(-9, 9):r.between(-2, 3)]
        return f"{st.fs}"
    if op == 13:
        x = real(r)
        st.by_float[x] = st.by_float.get(x, 0) + 1
        return f"{st.by_float}"
    if op == 14:
        return f"{st.by_float.pop(real(r))} {st.by_float}"
    if op == 15:
        k = (r.between(-3, 3), word(r))
        st.by_tuple[k] = real(r)
        st.seen.add(k)
        return ascii_of(f"{len(st.by_tuple)} {list(st.by_tuple.items())[-2:]}")
    if op == 16:
        k = (r.between(-3, 3), word(r))
        return f"{k in st.by_tuple} {st.by_tuple.get(k, -1.0)} {k in st.seen} {len(st.seen)}"
    if op == 17:
        st.by_union[r.below(12)] = 1
        st.by_union[str(r.below(12))] = 2
        return f"{st.by_union}"
    if op == 18:
        return f"{st.by_union.get(r.below(12), 0)} {st.by_union.get(word(r), 0)}"
    if op == 19:
        n = r.between(-40, 40) * 10 ** r.below(30)
        s = spec_of_int(r)
        return ascii_of(f"{s} {n:{s}}")
    if op == 20:
        s = spec_of_int(r)
        n = r.below(300)
        return ascii_of(f"{s} {n:{s}} {n > 5:{s}}")
    if op == 21:
        n = r.between(-(10**6), 10**6)
        x = real(r)
        w = word(r)
        return ascii_of("%5d|%-8d|%+d|%05d|%x|%o|%s|%r|%8.3f|%-10.2e|%g|%5s|%.1s|%%" % (n, n, n, n, abs(n), abs(n), w, w, x, x, x, w, w))
    if op == 22:
        return fixed(r)
    if op == 23:
        heapq.heappush(st.heap, r.below(50))
        if len(st.heap) > 9:
            return f"{heapq.heappop(st.heap)} {st.heap}"
        return f"{st.heap} {heapq.nsmallest(3, st.heap)} {heapq.nlargest(3, st.heap)}"
    if op == 24:
        xs = sorted([x for x in st.fs if x == x])
        x = real(r)
        i = bisect_left(xs, x)
        j = bisect_right(xs, x)
        insort(xs, x)
        return f"{i} {j} {xs[:12]}"
    if op == 25:
        st.nested.append([r.below(5) for _ in range(r.below(4))])
        st.nested.sort()
        return f"{st.nested} {max(st.nested)} {[1] in st.nested}"
    if op == 26:
        ns = st.nested
        ns[r.below(len(ns))] = ns[r.below(len(ns))]
        ns[0].append(r.below(9))
        if len(ns) > 9:
            del ns[1::2]
        return f"{ns}"
    if op == 27:
        st.bs.append(r.chance(50))
        st.bs.sort()
        return f"{st.bs} {sum([int(b) for b in st.bs])} {any(st.bs)} {all(st.bs)} {st.bs[::-1]}"
    if op == 28:
        out = 0
        for i, w in enumerate(st.ws):
            out += i * len(w)
            if w == "a":
                st.ws.append("bb")
            elif w == "ab":
                st.ws.pop()
        return f"{out} {len(st.ws)}"
    if op == 29:
        out = 0
        for x, w in zip(st.fs, st.ws):
            out += len(w) if x > 0 else 1
            if out % 3 == 0:
                st.fs.pop()
        return f"{out} {len(st.fs)}"
    if op == 30:
        return ascii_of(f"{[(k, len([g for g in gs])) for k, gs in itertools.groupby([w[:1] for w in st.ws])]}")
    if op == 31:
        return f"{[list(p) for p in itertools.chain(st.nested, [[7]])]} {[x for x in itertools.islice(st.fs, 1, 9, 2)]}"
    if op == 32:
        return f"{[a + b for a, b in itertools.pairwise([len(w) for w in st.ws])]} {[x for x in itertools.accumulate([len(w) for w in st.ws])]}"
    if op == 33:
        st.ws = st.ws[-6:] * r.below(3)
        st.fs = st.fs[r.below(4)::2]
        st.ts = st.ts[-7:]
        st.seen = {t for t in st.ts}
        return f"{len(st.ws)} {len(st.fs)} {len(st.ts)}"
    if op == 34:
        gen = doubled(st.ts)
        a = next(gen, -99)
        st.ts.append((5, "late"))
        return f"{a} {[x for x in gen]}"
    if op == 35:
        return ascii_of(str({w: [t[0] for t in st.ts if t[1] == w] for w in st.ws}))
    if op == 36:
        fs = [x for x in st.fs if x == x]   # (a nan is compared by value: SPEC.md 8.1 item 13)
        return f"{fs == fs[:]} {st.ts < st.ts[1:]} {st.ws <= [word(r)]} {tuple(st.nested[0]) == (1,)}"
    if op == 37:
        return f"{hash(real(r))} {hash((r.below(9), real(r), r.chance(50)))} {hash(r.between(-5, 5) * 2 ** r.below(90))}"
    if op == 38:
        a, b = divmod(r.between(-(2**66), 2**66) * r.word(), r.between(1, 99))
        return f"{a} {b} {[a, b, -a] == [a, b, -a]} {(a, b) < (a, b + 1)}"
    x = real(r)
    return f"{x:.2f} {x!r:>9} {x:8.3g}| {round(x, 1) if abs(x) < 1e18 else x} {min(x, 0.0)!r} {max(x, 0.0)!r}"


def main() -> None:
    seed, order = steps()
    st = State()
    for n in order:
        r = Rng(seed, n)
        try:
            line = step(r, st)
        except (ValueError, IndexError, KeyError, OverflowError) as e:
            line = f"{type(e).__name__}: {ascii_of(str(e))}"
        print(n, line)


main()
