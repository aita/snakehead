# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code compiled to C++ (docs/design/microcontroller.md 9.8): numbers, str, lists, dicts
# of str keys and loops over them through the shared runtime's snakehead::dyn::eval.


def area(w, h):
    return w * h


def describe(v):
    if v is None:
        return "nothing"
    if isinstance(v, str):
        return "text " + v
    return "value " + str(v)


def total(xs):
    s = 0
    for x in xs:
        s += x
    return s


def words(text):
    counts = {}
    for w in text.split():
        w = w.lower().strip(".,")
        if w in counts:
            counts[w] = counts[w] + 1
        else:
            counts[w] = 1
    return counts


def main():
    x = 7
    y = 2
    print(x / y, x // y, x % y, -x, x ** 2, x ** -1, area(3, 4.5), abs(-2.5))
    print(x << 3, x >> 1, x & 3, x | 8, x ^ 5, ~x, True + 1, 7.5 // 2, -7 % 3)
    s = "ab" + "c"
    print(s * 2, len(s), s[1], s[-1], s.upper(), f"{x:>4}|{s!r}|{2.5:.3f}|{x}")
    print(s.replace("b", "B"), "-".join(["a", "b", s]), s.find("c"), s.startswith("a"), "x,y".split(","))
    print("%d items, %s" % (x, s) if False else "%d items" % x, s.center(7) + "|", s.zfill(5))
    n = 0
    while n < 3:
        n += 1
    print(n, x > y, x == 7.0, not s, str(x) + "!", int("12") + 1, float(x), int(3.9), round(2.5) if False else 0)
    v = None
    print(v is None, v is not None, 1 if v else 2, "a" in s, "z" not in s, describe(v), describe(s), describe(x))

    xs = [3, 1, 2]
    xs.append(10)
    xs += [5]
    xs[0] = 4
    print(xs, len(xs), xs[-1], total(xs), xs.index(10), xs.count(1), xs.pop(), xs, 2 in xs, [1] * 3 + xs)
    print(xs[1:3], xs[::-1], xs[:-1], s[::2], s[1:], s[5:])
    zs = list(xs)
    zs[1:3] = "pq"
    del zs[0]
    zs += "r"
    del zs[::2]
    print(zs, xs)
    ys = []
    for i in range(4):
        ys.append(i * i)
    print(ys, ys == [0, 1, 4, 9], ys != [0], bool(ys), bool([]))
    for ch in "hi":
        print(ch, end=" ")
    print()

    d = words("The cat and the hat. The end.")
    print(d, len(d), d["the"], "cat" in d, d.get("dog"), d.get("dog", 0))
    for k in d:
        if d[k] > 1:
            print(k, d[k])
    d["new"] = [1, 2]
    del d["and"]
    print(d["new"], d == {"the": 3}, {"a": 1} == {"a": 1}, dict(d) == d, dict(a=1, b=x), dict())
    vals = [5, 3, 8, 1, 9, 2, 7, 3]
    print(sorted(vals), sorted(["b", "a", "c"]), sorted([]), sum(vals), sum([1.5, 2], 10), min(vals), max(vals), min(4, x, 9))
    print(max("abc"), any([0, "", None]), any(vals), all(vals), all([]), list("ab"), list(), list(d)[:0] == [])
    print(chr(65 + y), ord("a") + x, hex(x * 40), oct(x), bin(-x))

    try:
        print(x + s)
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(xs[10])
    except IndexError as e:
        print("IndexError:", e)
    try:
        print(d["dog"])
    except KeyError as e:
        print("KeyError:", e)
    try:
        print(x < s)
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(x / 0)
    except ZeroDivisionError as e:
        print("ZeroDivisionError:", e)
    try:
        print(s.nope())
    except AttributeError as e:
        print("AttributeError:", e)
    try:
        print(sorted([1, "a"]))
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(max([]))
    except ValueError as e:
        print("ValueError:", e)
    try:
        print(int("x1"))
    except ValueError as e:
        print("ValueError:", e)


main()
