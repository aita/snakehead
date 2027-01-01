# SPDX-License-Identifier: MIT
# snakehead: mode=python
# frozenset in dynamic code: a set's operations giving frozensets, a hash, no changes.


def show(f, *args):
    try:
        print(f(*args))
    except (TypeError, AttributeError, KeyError) as e:
        print(type(e).__name__, e)


def main(xs, ys):
    a = frozenset(xs)
    b = frozenset(ys)
    s = set(ys)
    print(a, b, frozenset(), len(a), frozenset(a) is a, a.copy() is a, type(a).__name__, type(a) is frozenset)
    print(a | b, a & b, a - b, a ^ b, a | s, s | a, type(s | a).__name__, type(a & s).__name__)
    print(a.union(ys), a.intersection(ys), a.difference(ys), a.symmetric_difference(ys), a.union([9], [10]))
    print(a == set(xs), a == b, a <= a | b, a < a, a.issubset(xs), a.issuperset([1]), a.isdisjoint([7]))
    print(1 in a, 5 in a, sorted(a), max(a), [x + 1 for x in a], bool(a), bool(frozenset()))
    print(hash(a) == hash(frozenset(reversed(xs))), hash(frozenset([1, 2, 3])), hash(frozenset()))
    d = {a: "a", frozenset([a, b]): "both"}
    print(d[frozenset(xs)], d[frozenset([b, a])], b in d)
    print(isinstance(a, frozenset), isinstance(a, set), isinstance(s, frozenset), isinstance(a, (list, frozenset)))
    show(lambda: a.add(4))
    show(lambda: a.remove(1))
    show(hash, s)
    show(lambda: frozenset(3))
    show(lambda: frozenset([[1]]))
    print(repr([a, "x"]), str(b), f"{a}")


main([1, 2, 3], [3, 4])
