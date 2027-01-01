# SPDX-License-Identifier: MIT
# snakehead: mode=python
# for k, v in d.items() of values of no known type: the pair that the loop takes apart is one tuple, which nobody else may meet
import sys


def hide(x):
    return [x, 0.5][len(sys.argv) - len(sys.argv)]


def shared(d):
    # the iterator is the program's too: what next() gives stays as it is
    it = iter(d.items())
    kept = []
    for k, v in it:
        kept.append((k, v))
        kept.append(next(it, None))
    return kept


def whole(d):
    kept = []
    for p in d.items():
        kept.append(p)
    return kept


def pairs(d):
    return [(a, b) for a, x in d.items() for b, y in d.items() if a != b]


def steps(d):
    for k, v in d.items():
        yield k
        yield v


def changed(d, how):
    seen = []
    try:
        for k, v in d.items():
            seen.append(k)
            if how == 0:
                d[len(d) + 100] = v
            elif how == 1:
                del d[k]
            elif len(seen) < 50:
                del d[k]
                d[k + "1"] = v
    except RuntimeError as e:
        return (len(seen), str(e))
    return seen


def torn(d):
    try:
        for a, b, c in d.items():
            print(a, b, c)
    except ValueError as e:
        return str(e)


d = hide({"a": 1, (2, "b"): [3], 4.5: None, 7: {"x": 1}})
print(shared(d))
print(whole(d))
print(pairs(d))
print(list(steps(d)))
print(torn(d), torn({}))
for how in (0, 1, 2):
    print(changed(hide({"a": 1, "b": 2, "c": 3}), how))
print([k for k, v in enumerate(d.items())], [(i, k) for i, (k, v) in enumerate(d.items())])
t = hide({(i % 5, "x" * i): i for i in range(12)})
print(t[(1, "x")], t.get((1, "x")), t.get((1, "y")), t.get((1, "y"), 5), (True, "x") in t, (1.0, "x") in t, (1, "x", 1) in t, (0, "") in t)
for bad in ((1, [2]), [1], ({},)):
    for f in (lambda k: t[k], lambda k: t.get(k), lambda k: k in t, lambda k: t.pop(k, 0), lambda k: t.setdefault(k, 1)):
        try:
            print(f(bad))
        except TypeError as e:
            print(e)
try:
    del t[(9, 9)]
except KeyError as e:
    print("KeyError", e, e.args)
del t[(1, "x")]
print(t.pop((2, "xx")), t.pop((2, "xx"), "gone"), len(t), list(t)[:3])
