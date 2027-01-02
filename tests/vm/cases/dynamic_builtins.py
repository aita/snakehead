# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Built-ins of dynamic code as CPython's: sorted, sum, min, max, enumerate, zip (lazy over a
# generator), list, tuple, any, all, reversed, iter, range objects, a built-in as a key, lambdas,
# list.sort(key=, reverse=), printf-style % formatting and augmented assignments.
def gen():
    n = 0
    while True:
        yield n
        n += 1

def main_b2():
    xs = [3, 1, 2]
    print(sorted(xs), sorted(xs, reverse=True), sorted("cab"), sorted(xs, key=lambda v: -v))
    print(sum(xs), min(xs), max(xs), min(4, 2), max("a", "b"), min([], default=7), max(xs, key=lambda v: -v))
    words = ["bb", "a", "ccc"]
    print(sorted(words, key=len), sum([0.5, 1]), sum(x * x for x in range(3)))
    for i, w in enumerate(words):
        print(i, w)
    for i, w in enumerate(words, 1):
        print(i, w)
    for a, b in zip(words, [1, 2]):
        print(a, b)
    for i, n in zip(range(3), gen()):
        print(i, n)
    t = (1, 2)
    print(list(t), tuple(xs), list("ab"), list(range(3)), tuple(), list())
    print(any(xs), all([1, 0]), list(reversed(xs)), any([]), all(()))
    it = iter(xs)
    print(next(it), next(it))
    e = enumerate(gen())
    print(next(e), next(e))
    try:
        min([])
    except ValueError as err:
        print("VE", err)
    pairs = [(2, "b"), (1, "z"), (1, "a")]
    print(sorted(pairs), sorted(pairs, key=lambda p: p[1]))
    ys = list(xs)
    ys.append(9)
    print(xs, ys)


def main_pct():
    n = 3
    f = 3.14159
    s = "hi"
    print("%d-%s" % (n, "x"), "%5d|%-5d|%05d" % (n, n, n), "%.2f %e %g" % (f, f, f))
    print("%x %X %o %#x %#o" % (255, 255, 8, 255, 8), "%+d % d" % (n, n), "%c%c" % (65, "b"))
    print("%s %r %5s %-5s| %.1s" % (s, s, s, s, s), "%d%%" % n, "%s" % [1, 2], "%s" % (None,))
    fmt = "%s=%d"
    print(fmt % ("k", 7), "%*d|%-*d" % (4, n, 4, n), "%.*f" % (1, f), "%d" % 3.9, "%s" % True)
    for bad in [("%d", "x"), ("%s %s", (1,)), ("%s", (1, 2)), ("%y", (1,)), ("%x", 1.5)]:
        try:
            print(bad[0] % bad[1])
        except TypeError as e:
            print("TypeError", e)
        except ValueError as e:
            print("ValueError", e)


def main_b_lambda():
    f = lambda x: x + 1
    print(f(2))
    xs = [3, 1, 2]
    xs.sort(key=lambda v: -v)
    print(xs)


def main_aug():
    xs = [1]
    ys = xs
    xs += (2, 3)
    n = 1
    n += 2.5
    s = "a"
    s *= 3
    d = {"k": 1}
    d["k"] += 10
    print(xs, ys, n, s, d)


if __name__ == "__main__":
    main_b2()
    main_pct()
    main_b_lambda()
    main_aug()
