# python: >= 3.14
"""CPython's sort (runtime/include/snakehead/listsort.hpp): floats with a nan sort in CPython's
order, wherever the nan is, with and without key= and reverse=True; infinities and signed zeros;
sorted, reversed, sawtooth and random inputs of sizes 0 to 2000 (a fixed seed), each shown by a
hash of the order it leaves; stability with reverse=True among equal keys; min() and max() with
a nan first, in the middle and last, as CPython's linear scan keeps it; heapq's nsmallest and
nlargest with a nan on each of CPython's paths (min() or max(), sorted(), its heap). The port is
v3.14.0's, and count_run changed in 3.13 (a descending run takes in equal elements), which moves
a nan in a small list: corpus_test skips it under an older CPython (the oracle's 3.12)."""
import heapq


class Lcg:
    """A small linear congruential generator (glibc's constants), the same in both runs."""

    def __init__(self, seed: int) -> None:
        self.state = seed

    def next(self) -> int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state // 65536


def signature(xs: list[float]) -> int:
    """A hash of the order of xs: a nan, and each finite value, a code of its own."""
    h = 0
    for x in xs:
        code = 1000003 if x != x else int(x) + 1
        h = (h * 31 + code) % 1000000007
    return h


def index_signature(idx: list[int]) -> int:
    h = 0
    for i in idx:
        h = (h * 131 + i + 1) % 1000000007
    return h


def make(kind: str, n: int, seed: int) -> list[float]:
    rng = Lcg(seed)
    nan = float("nan")
    out: list[float] = []
    for i in range(n):
        r = rng.next()
        if kind == "random":
            out.append(float(r % 100000))
        elif kind == "dups":
            out.append(float(r % 8))
        elif kind == "sorted":
            out.append(float(i))
        elif kind == "reversed":
            out.append(float(n - i))
        elif kind == "sawtooth":
            out.append(float(i % 23))
        elif kind == "nan":
            out.append(nan if r % 9 == 0 else float(r % 1000))
        else:  # nan_dups
            out.append(nan if r % 3 == 0 else float(r % 4))
    return out


def small_cases() -> None:
    nan = float("nan")
    inf = float("inf")
    # a nan first, in the middle, last, alone among equal values
    cases: list[list[float]] = [
        [nan, 3.0, 1.0, 2.0], [3.0, 1.0, nan, 2.0, 0.5], [3.0, 2.0, 1.0, nan],
        [2.0, nan, 1.0, nan, 0.0], [nan, nan, 1.0], [1.0, 1.0, nan, 1.0],
        [5.0, 4.0, nan, 3.0, 2.0, 1.0], [1.0, 2.0, 3.0, nan, 0.0, -1.0]]
    for xs in cases:
        print(sorted(xs), sorted(xs, reverse=True))
        ys = list(xs)
        ys.sort()
        zs = list(xs)
        zs.sort(reverse=True)
        print(ys, zs)
    # infinities, signed zeros (equal: they keep their order)
    zs = [0.0, -0.0, inf, -inf, 1.0, -1.0, -0.0, 0.0, nan, -inf]
    print(sorted(zs), sorted(zs, reverse=True))
    print(sorted([-0.0, 0.0, -0.0]), sorted([0.0, -0.0, 0.0], reverse=True))
    # key= with nan keys: the elements in the order of their keys
    names = ["a", "b", "c", "d", "e", "f"]
    keys = [2.0, nan, 1.0, nan, 0.0, 1.0]
    print(sorted(names, key=lambda s: keys[names.index(s)]))
    print(sorted(names, key=lambda s: keys[names.index(s)], reverse=True))
    idx = [i for i in range(6)]
    idx.sort(key=lambda i: keys[i])
    print(idx)
    # reverse=True keeps equal keys in their order
    words = ["pear", "fig", "apple", "kiwi", "plum", "date", "lime", "banana"]
    print(sorted(words, key=len, reverse=True), sorted(words, key=len))
    pairs = [(1, "x"), (0, "y"), (1, "z"), (0, "w"), (2, "v"), (1, "u")]
    print(sorted(pairs, key=lambda p: p[0], reverse=True))
    print(sorted([True, False, True, False], reverse=True), sorted([3, 1, 2, 1, 3], reverse=True))
    # min() and max(): the first element kept until one compares less (greater)
    scans: list[list[float]] = [[nan, 1.0, 2.0], [1.0, nan, 2.0], [2.0, 1.0, nan], [nan, nan], [1.0, 2.0, 1.0]]
    for xs in scans:
        print(min(xs), max(xs), min(xs, key=lambda x: -x), max(xs, key=lambda x: -x))
    print(min(nan, 1.0), min(1.0, nan), max(nan, 1.0), max(1.0, nan), min(2.0, nan, 1.0), max(1.0, nan, 2.0))


def big_cases() -> None:
    sizes = [0, 1, 2, 3, 5, 10, 31, 32, 33, 63, 64, 65, 100, 127, 128, 129, 255, 256, 257, 500,
             1000, 1999, 2000]
    for kind in ["random", "dups", "sorted", "reversed", "sawtooth", "nan", "nan_dups"]:
        row: list[int] = []
        for n in sizes:
            xs = make(kind, n, 7 * n + len(kind))
            row.append(signature(sorted(xs)))
            row.append(signature(sorted(xs, reverse=True)))
            idx = [i for i in range(n)]
            idx.sort(key=lambda i: xs[i])
            row.append(index_signature(idx))
            idx = [i for i in range(n)]
            idx.sort(key=lambda i: xs[i], reverse=True)
            row.append(index_signature(idx))
            ys = list(xs)
            ys.sort()
            row.append(signature(ys))
        print(kind, row)


def heapq_cases() -> None:
    nan = float("nan")
    xs = [3.0, nan, 1.0, 2.0, nan, 0.5]
    print(heapq.nsmallest(1, xs), heapq.nlargest(1, xs), heapq.nsmallest(6, xs), heapq.nlargest(9, xs))
    print(heapq.nsmallest(1, [nan, 1.0]), heapq.nlargest(1, [nan, 1.0]), heapq.nsmallest(0, xs))
    # fewer than all: CPython's heap of (element, order) entries, compared by value; each nan a
    # float object of its own, so CPython's == of two of them is False, as compiled code's is
    ys = [3.0, float("nan"), 1.0, 2.0]
    print(heapq.nsmallest(2, ys), heapq.nlargest(2, ys), heapq.nsmallest(3, [2, 1, 2, 1]))
    g = Lcg(11)
    total = 0
    for _ in range(2000):
        size = 2 + g.next() % 90
        zs: list[float] = []
        for _ in range(size):
            zs.append(float("nan") if g.next() % 10 == 0 else float(g.next() % 7))
        n = 2 + g.next() % size
        small = signature(heapq.nsmallest(n, zs))
        large = signature(heapq.nlargest(n, zs))
        total = (total * 31 + small * 7 + large) % 1000000007
    print("heap paths", total)


def main() -> None:
    small_cases()
    heapq_cases()
    big_cases()


if __name__ == "__main__":
    main()
