# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Sets of small ints and strs searched, compared and taken the least of without a call for each element, and those that need one


class K:
    def __init__(self, v):
        self.v = v

    def __hash__(self):
        return self.v % 4

    def __eq__(self, o):
        print("eq", self.v, o.v if isinstance(o, K) else o)
        return isinstance(o, K) and self.v == o.v

    def __lt__(self, o):
        print("lt", self.v, o.v)
        return self.v < o.v


big = 2**61 - 1
xs = {1, 2, 3, 40, -1, -2, big, big + 1, 0}
for y in (1, 1.0, True, -1, -2, 5, big, 0, False, 2.5, "1", None, (1,), 2**70, big * 2):
    print(y, y in xs, {y} <= xs, {y} < xs, xs >= {y}, xs & {y} == {y})
print(
    {1, 2} <= {2.0, 1.0, 3},
    {1, 2} < {1, 2},
    {1, 2} <= {1, 2},
    set() <= set(),
    {1, "a"} <= {"a", 1},
)
print(frozenset({1, 2}) <= {1, 2, 3}, {"ab", "c"} <= {"a" + "b", "c", 1})
ks = {K(1), K(5), K(9)}
print(K(5) in ks, K(13) in ks, 1 in ks, {K(1)} <= ks)
for s in (
    [3, 1, 2],
    (5, 4),
    {7, 6, 9},
    frozenset({-3, 8}),
    [1, 1.0, 0.5],
    [True, 2],
    [2, True, False],
    ["b", "a"],
    [2**70, 1],
    [4],
    {2.5, 2},
):
    print(
        min(s),
        max(s),
        min(s, default=None),
        max(s, key=lambda v: -v if not isinstance(v, str) else 0),
    )
print(min([K(3), K(2)]).v, min([], default=5), max(set(), default="d"))
for bad in ([], set(), [1, "a"], [1, None]):
    try:
        print(min(bad))
    except (ValueError, TypeError) as e:
        print(type(e).__name__, e)
for q in (1, "a", None, [1]):
    try:
        print({1} <= q)
    except TypeError as e:
        print(e)
s = set(range(200))
for i in range(0, 200, 3):
    s.discard(i)
print(
    min(s),
    max(s),
    3 in s,
    4 in s,
    {1, 2} <= s,
    {1, 3} <= s,
    sum(1 for i in range(-5, 205) if i in s),
)


# None, 0 and -1 (whose hashes are close to what a table's free places hold), put in and taken out
def few(values):
    s = set()
    seen = []
    for v in values:
        seen.append((v in s, len(s)))
        s.add(v)
    for v in values:
        s.discard(v)
        seen.append((v in s, None in s, 0 in s, -1 in s, -2 in s, len(s)))
        s.add("again")
    s.add(None)
    return seen, len(s), None in s, sorted(s, key=str), s == {None, "again"}, {None} <= s, s - {None}


print(few([None, 0, -1, -2, "", 0.0, False]))
print(few([0, None]), few([-1, None, 0]))


# elements that share a hash, and what each asks of the others, in the operations that make a new set
class Same:
    def __init__(self, name, h):
        self.name = name
        self.h = h

    def __hash__(self):
        return self.h

    def __eq__(self, other):
        print("eq", self.name, getattr(other, "name", other))
        return isinstance(other, Same) and self.name == other.name


def made(a, b):
    for r in (a - b, a & b, b - a, a <= b, a >= (a | set()), a < b, (a & b) <= a):
        print(len(r) if isinstance(r, (set, frozenset)) else r)


p, q = Same("p", 5), Same("q", 5)
made({p, q, 5}, {1, 2, 3, 4})
made({p, 7}, frozenset([q, 5, 7, 9]))
made({n * 8 for n in range(40)}, {n * 16 for n in range(30)})
made(frozenset(range(-3, 60)), {58, -1, -2, "x", None})
print(list({n * 8 for n in range(40)} - {8, 16}), list({n * 32 for n in range(20)} & {n * 64 for n in range(9)}))
