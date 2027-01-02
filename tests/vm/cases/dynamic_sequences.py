# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code as CPython runs it: comparison chains, a TypeError of two literals when it runs,
# slices (read, assigned, deleted), tuples (boxed, unpacked, compared, indexed), dict.items().
def main_chain():
    a = 1
    b = 2
    c = 3
    print(a < b < c, a < b > c, 1 <= a == 1)


def a():
    return 1 + "a"
def b():
    return "a" * "b"
def c():
    return 3 < "a"
def d():
    return [1] + "x"
def g():
    return 2 < 3 < "z"
def main_lit():
    for f in [a, b, c, d, g]:
        try:
            print(f())
        except TypeError as e:
            print("TE", e)
    print(1 < 2 < 3, "a" * 2)


def main_slice():
    xs = [1, 2, 3, 4, 5]
    s = "hello"
    n = 2
    print(xs[1:3], xs[::-1], s[1:], s[:-1], xs[-2:], s[::n], xs[n:], s[10:])
    xs[1:3] = [9]
    print(xs)
    xs[::2] = "ab"
    print(xs)
    xs[len(xs):] = [7, 8]
    del xs[0]
    del xs[::3]
    print(xs)
    d = {"a": 1, "b": 2}
    del d["a"]
    print(d)
    try:
        print(xs[::0])
    except ValueError as e:
        print("VE", e)
    try:
        xs[0:1:2] = [1, 2]
    except ValueError as e:
        print("VE", e)
    try:
        del d["zz"]
    except KeyError as e:
        print("KE", e)
    t = s
    try:
        t[0:1] = "x"
    except TypeError as e:
        print("TE", e)


def pair(a, b):
    return a, b

def gen():
    yield 1
    yield 2
    yield 3

def main_tup():
    t = (1, "a")
    a, b = t
    print(t, a, b, len(t), t[1], t[-1], t[0:1], (5,), ())
    x, y = pair(3, [4])
    print(x, y, pair(1, 2) == (1, 2), (1, 2) < (1, 3), [1, 2] < [1, 2, 0], (1,) + (2,), (0,) * 3)
    p, q = "hi"
    print(p, q, 2 in t, "a" in t, t.index("a"), t.count(1))
    d = {"a": 1, "b": 2}
    for k, v in d.items():
        print(k, v)
    try:
        m, n = [1, 2, 3]
    except ValueError as e:
        print("VE", e)
    try:
        m, n = gen()
    except ValueError as e:
        print("VE", e)
    try:
        m, n = 5
    except TypeError as e:
        print("TE", e)
    try:
        print(t[5])
    except IndexError as e:
        print("IE", e)
    try:
        print(t + [1])
    except TypeError as e:
        print("TE", e)
    s = [(2, "b"), (1, "z"), (1, "a")]
    s.sort()
    print(s, s[0])


if __name__ == "__main__":
    main_chain()
    main_lit()
    main_slice()
    main_tup()
