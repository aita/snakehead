# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What Counter, defaultdict, OrderedDict and deque give back has the types that were put in (docs/design/flow-types.md)."""
import collections
from collections import OrderedDict, defaultdict, deque


def count(words):
    c = collections.Counter()
    for w in words:
        c[w] += 1
    c.update(["b", "z"])
    c.update({"a": 2}, q=4)
    c.subtract("b")
    top, n = c.most_common(1)[0]
    m = max(c, key=lambda k: c[k])
    print(top + "!", n + 1, m.upper(), c["none"] + 1, sorted(c.elements())[0] + ".", sum(c.values()))
    return c


def pairs(xs):
    seen = collections.Counter()
    for p in zip(xs[:-1], xs[1:]):
        seen[p] += 1
    best = max(seen, key=lambda p: (seen[p], p))
    return best[0] + best[1]


def groups(words):
    by = defaultdict(list)
    sizes = defaultdict(int, {"x": 1})
    deep = defaultdict(lambda: defaultdict(set))
    odd = defaultdict(None)
    for w in words:
        by[len(w)].append(w)
        sizes[w] += len(w)
        deep[w[0]][len(w)].add(w)
    for k, v in sorted(by.items()):
        print(k + 1, v[0] + "?", len(v))
    print(sizes["new"] + 1, sizes["x"], len(deep["a"][1]), isinstance(by, dict), type(by).__name__)
    try:
        odd["x"]
    except KeyError as e:
        print("KeyError", e)


def order():
    o = OrderedDict([("a", 1), ("b", 2)])
    o["c"] = 3
    o.move_to_end("a")
    k, v = o.popitem()
    print(k + "-", v + 1, list(o), [n * 2 for n in o.values()])


def queue():
    q = deque([1, 2, 3], maxlen=4)
    q.appendleft(0)
    q.extend([4])
    q.extendleft([9])
    q.rotate(1)
    x = q.popleft()
    y = q.pop()
    print(x + y, list(q), len(q), isinstance(q, list), q[0] + 1)
    if isinstance(q, list):
        n = "list"
    else:
        n = q
    print(n)


def noise(x):
    return x


c = count(["a", "b", "a"])
print(noise(c)["a"], noise("s"))
print(pairs([b"a", b"b", b"a", b"b"]))
groups(["a", "bb", "a", "cc"])
order()
queue()
