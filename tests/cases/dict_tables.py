# SPDX-License-Identifier: MIT
# Dicts of each kind of key through random operations, beside a list of pairs that says what they hold: the order, the errors and
# what a change under a loop does. The keys' tables (dict.hpp: the index's tags, the hashes an entry keeps, copies by blocks).
#   dict_tables.py [numbers | texts]: the many keys alone, of numbers or of the others; without a word, all but these
import sys
from typing import Callable


class Random:
    def __init__(self, seed: int) -> None:
        self.x = seed

    def below(self, n: int) -> int:
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % n


def drive[K: (int, float, str, tuple[int, int], tuple[str, int, bool], tuple[tuple[int, str], float])](name: str, key: Callable[[int], K], seed: int, steps: int, span: int) -> None:
    r = Random(seed)
    d: dict[K, int] = {}
    held: list[tuple[K, int]] = []   # (what d holds, in its order)

    def place(k: K) -> int:
        for i in range(len(held)):
            if held[i][0] == k:
                return i
        return -1

    def store(k: K, v: int) -> None:
        at = place(k)
        if at < 0:
            held.append((k, v))
        else:
            held[at] = (held[at][0], v)

    sums = 0
    for step in range(steps):
        op = r.below(20)
        k = key(r.below(span))
        at = place(k)
        if op < 8:
            d[k] = step
            store(k, step)
        elif op < 11:
            assert d.get(k, -1) == (held[at][1] if at >= 0 else -1), name
            assert (k in d) == (at >= 0), name
            try:
                sums += d[k]
                assert at >= 0
            except KeyError as e:
                assert at < 0
                assert str(e) == repr(k), name
        elif op < 14:
            if at >= 0:
                del d[k]
                held.pop(at)
            else:
                assert d.pop(k, -7) == -7
        elif op == 14:
            assert d.setdefault(k, step) == (held[at][1] if at >= 0 else step)
            if at < 0:
                store(k, step)
        elif op == 15:
            d[k] = d.get(k, 0) + 1
            store(k, held[at][1] + 1 if at >= 0 else 1)
        elif op == 16 and len(d) > 0:
            assert d.popitem() == held.pop(), name
        elif op == 17:
            own = d.copy()
            assert list(own.items()) == held, name
            own[k] = -step
            own.pop(k)
            assert (k in d) == (at >= 0)
            d = d.copy()
        elif op == 18:
            other = {key(r.below(span)): i for i in range(r.below(12))}
            d.update(other)
            for k2, v2 in other.items():
                store(k2, v2)
        elif op == 19 and r.below(40) == 0:
            d.clear()
            held.clear()
        if step % 16 == 0:
            assert len(d) == len(held)
            assert [x for x in d] == [p[0] for p in held], name
            assert [v for v in d.values()] == [p[1] for p in held], name
            assert [(a, v) for a, v in d.items()] == held, name
    print(name, len(d), sums, list(d.items())[:3])


def changed[K: (int, str, tuple[int, int])](name: str, key: Callable[[int], K]) -> None:
    for n in (3, 9, 40):
        d = {key(i): i for i in range(n)}
        seen = 0
        try:
            for k in d:
                seen += 1
                d[key(1000)] = 1
        except RuntimeError as e:
            print(name, n, seen, e)
        d = {key(i): i for i in range(n)}
        seen = 0
        try:
            for k, v in d.items():
                seen += 1
                del d[k]
        except RuntimeError as e:
            print(name, n, seen, e)
        d = {key(i): i for i in range(n)}
        seen = 0
        try:
            for v in d.values():
                seen += 1
                if seen > 200:
                    break
                del d[key(v if v < 1000 else v)]
                d[key(1000 + v)] = 1000 + v
        except RuntimeError as e:
            print(name, n, seen, e)
        print(name, n, seen, len(d))


def text(i: int) -> str:
    return "k" + str(i)


def long_text(i: int) -> str:
    return "/usr/share/a/common/start/of/many/names/" + str(i)


def wide_text(i: int) -> str:
    return "\u00e9\u4e2d" * (i % 30) + str(i)


def whole(i: int) -> int:
    return i * 7919 - 5000


def huge(i: int) -> int:
    return (i - 10) << (40 + i % 40)


def low_bits(i: int) -> int:
    return i << 44


def real(i: int) -> float:
    return i / 8 - 3.0


def pair(i: int) -> tuple[int, int]:
    return (i % 7 - 3, i // 7)


def mixed(i: int) -> tuple[str, int, bool]:
    return ("n" + str(i % 5), (i // 5) << (i % 60), i % 2 == 0)


def nested(i: int) -> tuple[tuple[int, str], float]:
    return ((i % 4, long_text(i % 9)), i / 4)


def numbers(seed: int, steps: int, span: int) -> None:
    drive("int", whole, seed, steps, span)
    drive("huge", huge, seed, steps, span)
    drive("low bits", low_bits, seed, steps, span)
    drive("float", real, seed, steps, span)


def texts(seed: int, steps: int, span: int) -> None:
    drive("str", text, seed, steps, span)
    drive("long str", long_text, seed, steps, span)
    drive("wide str", wide_text, seed, steps, span)
    drive("pair", pair, seed, steps, span)
    drive("mixed", mixed, seed, steps, span)
    drive("nested", nested, seed, steps, span)


def main() -> None:
    if len(sys.argv) > 1:
        if sys.argv[1] == "numbers":
            numbers(3, 1500, 700)
        else:
            texts(3, 900, 400)   # (each key is a text or more, all of them live at every collection of a build that collects at every step)
        return
    for seed, span in ((1, 12), (2, 90)):
        numbers(seed, 1500, span)
        texts(seed, 1500, span)
    changed("int", whole)
    changed("str", long_text)
    changed("pair", pair)
    zeros: dict[float, str] = {0.0: "zero"}
    zeros[-0.0] = "minus"
    print(zeros, zeros[0.0], len(zeros))
    trues: dict[bool, int] = {True: 1, False: 0}
    print(trues[1 > 0], trues)
    grown: dict[int, int] = {}
    for i in range(50000):
        grown[i * 65536] = i
    print(sum(grown[i * 65536] for i in range(50000)), 3 in grown, len(grown))
    for i in range(0, 50000, 2):
        del grown[i * 65536]
    small = grown.copy()
    print(len(small), list(small)[0], sum(small.values()))


main()
