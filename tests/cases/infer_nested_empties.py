# SPDX-License-Identifier: MIT
"""Empty lists, sets and dicts inside others, in results and in comprehensions: what is put into them later gives their types.
(A comprehension is on a line of its own: a hint written before it moves no name made of its column.)"""


def f(n):
    if not n:
        return []
    return [n]


print(f(3), f(0))


def group(xs):
    d = {}
    for x in xs:
        k = x % 2
        if k not in d:
            d[k] = []
        d[k].append(x)
    return d


print(group([1, 2, 3]))


def group_c(ws):
    d = {}
    for w in ws:
        d.setdefault(len(w), []).append(w)
    return d


print(group_c(["a", "bb", "c"]))


def buckets(xs, n):
    g = (
        [[] for _ in range(n)])
    for x in xs:
        g[x % n].append(x)
    return g


print(buckets([1, 2, 3], 2))


def graph(es):
    g = {}
    for a, b in es:
        g.setdefault(a, {})
        g[a][b] = 1.5
    return g


def rows(n):
    m = []
    for i in range(n):
        m.append([])
        for j in range(i):
            m[i].append(j)
    return m


print(graph([("a", "b"), ("a", "c")]), rows(3))


def countdown(n):
    if n == 0:
        return []
    return [n] + countdown(n - 1)


def pair(n):
    if n == 0:
        return (0, [])
    return (n, [str(n)])


def table(n):
    if n < 0:
        return {}
    return {n: "x"}


print(countdown(3), pair(0), pair(2), table(-1), table(2))


def h(xs):
    out = None
    for x in xs:
        if out is None:
            out = []
        out.append(x)
    return out


def adj(es):
    d = {}
    for a, b in es:
        if a not in d:
            d[a] = set()
        d[a].add(b)
    return {k: sorted(v) for k, v in d.items()}


print(h([1, 2]), h([]), adj([(1, 2), (1, 3)]))


class G:
    def __init__(self):
        self.edges = {}
        self.grid = (
            [[] for _ in range(3)])

    def add(self, a, b):
        if a not in self.edges:
            self.edges[a] = []
        self.edges[a].append(b)
        self.grid[a].append(b)


g = G()
g.add(1, "x")
print(g.edges, g.grid)


def comp(n):
    d = (
        {i: [] for i in range(n)})
    d[0].append("s")
    e = (
        {i: set() for i in range(n)})
    e[1].add(2.5)
    return d, e


def deep(ps):
    t = {}
    for a, b, v in ps:
        t.setdefault(a, {}).setdefault(b, []).append(v)
    return t


print(comp(2), deep([(1, "a", 2.0), (1, "b", 3.0)]))
