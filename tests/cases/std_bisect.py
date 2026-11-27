"""bisect from snakehead's standard modules (stdlib/bisect.py), against CPython's."""

import bisect
from bisect import bisect_left, bisect_right, insort


def grade(score: int) -> str:
    # the bisect module's documented example: a score to a letter
    i = bisect.bisect([60, 70, 80, 90], score)
    return "FDCBA"[i]


def main() -> None:
    xs = [1, 2, 2, 2, 3, 5, 8]
    for x in [0, 1, 2, 4, 8, 9]:
        print(x, bisect_left(xs, x), bisect_right(xs, x), bisect.bisect(xs, x))
    print(bisect_left(xs, 2, 2), bisect_right(xs, 2, 0, 3), bisect_left(xs, 5, hi=4), bisect_right(xs, 9, lo=7))
    print(bisect_left(xs, 2, 0, -1), bisect_right(xs, 2, 5, 2))
    print([grade(s) for s in [33, 99, 77, 70, 89, 90, 100]])
    ys: list[int] = []
    for v in [5, 1, 4, 1, 5, 9, 2, 6]:
        insort(ys, v)
    print(ys)
    bisect.insort_left(ys, 4)
    bisect.insort_right(ys, 4, 0, len(ys))
    print(ys)
    words = ["apple", "fig", "kiwi"]
    bisect.insort(words, "grape")
    print(words, bisect_left(words, "fig"), bisect_right(words, "zzz"))
    fs = [0.5, 1.5, 2.5]
    print(bisect_left(fs, 1.5), bisect_right(fs, -0.0))
    pairs = [(1, "a"), (2, "b"), (2, "d")]
    print(bisect_left(pairs, (2, "c")), bisect_right(pairs, (2, "b")))


if __name__ == "__main__":
    main()
