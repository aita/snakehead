"""List and str slices with a step (read, assigned, deleted), sort(key=...) and sorted(key=...,
reverse=...), min() and max() with key= and default=, sum() of floats as CPython's compensated
sum adds them, and int ** int with an exponent known only when it runs. The last line assigns
to an extended slice of another length (ValueError)."""
import sys
from dataclasses import dataclass


@dataclass
class Unit:
    name: str
    hp: int
    speed: float


def score(u: Unit) -> int:
    print("score", u.name)
    return u.hp * 2


def by_len(s: str) -> int:
    return len(s)


def main() -> None:
    xs = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    print(xs[::2], xs[1::3], xs[::-1], xs[8:2:-2], xs[-3::-1], xs[:-3:-1], xs[100:0:-3])
    n = -2
    print(xs[::n], xs[2:8:n], xs[8:2:n])
    s = "héllo wörld"
    print(s[::2], s[::-1], s[1:9:3], "abcdef"[::-2], s[3:5:1], ""[::-1])
    ys = list(xs)
    ys[2:5] = [20, 30]
    print(ys)
    ys[::3] = [-1, -2, -3]
    print(ys)
    ys[1:1] = [7, 7, 7]
    print(ys)
    ys[:] = ys
    ys[5:2] = [0]
    print(ys)
    del ys[::2]
    print(ys)
    del ys[1:3]
    del ys[::-3]
    print(ys)
    words = ["pear", "fig", "banana", "kiwi", "apple"]
    words.sort(key=len)
    print(words)
    words.sort(key=lambda w: w[-1], reverse=True)
    print(words)
    print(sorted(words, key=by_len), sorted(words, reverse=True, key=lambda w: (len(w), w)), words)
    units = [Unit("a", 5, 1.5), Unit("b", 3, 2.5), Unit("c", 5, 0.5), Unit("d", 1, 2.5)]
    print([u.name for u in sorted(units, key=lambda u: u.hp)])
    print([u.name for u in sorted(units, key=lambda u: u.speed, reverse=True)])
    print(max(units, key=score).name, min(units, key=lambda u: u.speed).name)
    print(max(units, key=lambda u: u.hp).name, min(units, key=lambda u: u.hp).name)
    empty: list[Unit] = []
    noints: list[int] = []
    best = max(empty, key=lambda u: u.hp, default=None)
    print(best is None, max(empty, default=units[0], key=score).name)
    print(min([3, 1, 2], default=0), max(noints, default=7), min(words, key=len), max("ab", "c", "de", key=len))
    print(max(3, 1, 2, key=lambda x: -x), min(2.5, 1.5, key=lambda v: v * v))
    fs = [0.1] * 10
    print(sum(fs, 0.0), sum([1e100, 1.0, -1e100], 0.0), sum([0.1, 0.2, 0.3], 0.0), sum(fs, 1.0), sum([-0.0], 0.0), sum([-0.0], -0.0))
    print(sum([1.5, float("inf"), 2.0], 0.0), sum([float("inf"), float("-inf")], 0.0), sum((x / 3 for x in range(10)), 0.0), sum([1, 2], 10))
    print(sum([1e308, 1e308, -1e308], 0.0), sum([2.0 ** 53, 1.0, 1.0], 0.0), sum([1.0, 2.0 ** 53, 1.0], 0.0))
    k = 3
    print(2 ** k, (-3) ** k, 0 ** k, 7 ** (k - 3), 1 ** (k - 3))
    for i in range(-1, 2):
        if i >= 0:
            print(2 ** i)
    zs = [5, 3]
    zs.sort(key=lambda z: len(zs))
    print(zs)
    if len(sys.argv) > 0:
        zs[::2] = [1, 2]


if __name__ == "__main__":
    main()
