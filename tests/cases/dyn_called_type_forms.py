# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""list[int] as a value that is called, in dynamic code: an ordinary list, which the int says nothing of, as in CPython."""
import collections

T = list[int]


def make(f, *args):
    return f(*args)


def main():
    a = T()
    a.append("x")
    print(a, T([1, "b"]), type(a), T((1, 2)))
    b = list[int]()
    b.append("a")
    print(b, list[float]([0, 0]), dict[str, int](a="b"), set[float]([3]), tuple[int, str]((1, 2, 3)))
    c = make(dict[str, int])
    c["a"] = "b"
    d = collections.defaultdict(list[int])
    d["q"].append("z")
    print(c, d["q"], [make(k, (1, 2)) for k in (list[int], set[int], tuple[int, int], frozenset[int])])
    for args in ((1, 2), (3,)):
        try:
            make(T, *args)
        except TypeError as e:
            print(e)
    try:
        T(a=1)
    except TypeError as e:
        print(e)
    # a hint and the type in brackets change no value
    xs: list[float] = [0, 0]
    ys = [0, 0]
    ys.append(1.5)
    total = 0
    total += 1.5
    print(xs, ys, total)


main()
