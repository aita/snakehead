# snakehead: mode=python
"""Shortest paths and the containers of collections without hints."""
import collections, heapq, functools, operator
class Graph:
    def __init__(self, edges):
        self.adj = collections.defaultdict(dict)
        for a, b, w in edges: self.adj[a][b] = w; self.adj[b][a] = w
    def dijkstra(self, s):
        dist, prev, q = {s: 0}, {}, [(0, s)]
        while q:
            d, u = heapq.heappop(q)
            if d > dist.get(u, float("inf")): continue
            for v, w in self.adj[u].items():
                nd = d + w
                if nd < dist.get(v, float("inf")): dist[v] = nd; prev[v] = u; heapq.heappush(q, (nd, v))
        return dist, prev
    def path(self, s, t):
        _, prev = self.dijkstra(s); out = [t]
        while out[-1] != s: out.append(prev[out[-1]])
        return out[::-1]
g = Graph([("a", "b", 7), ("a", "c", 3), ("c", "b", 1.5), ("b", "d", 2)])
print(g.dijkstra("a")[0], g.path("a", "d"))
c = collections.Counter("mississippi"); print(c.most_common(2), c["z"], sum(c.values()), c - collections.Counter("miss"), sorted(c.elements())[:3])
print(functools.reduce(operator.mul, [1, 2, 3, 4]), functools.partial(int, base=2)("101"), dict(collections.ChainMap({"a": 1}, {"a": 2, "b": 3})))
od = collections.OrderedDict([("x", 1), ("y", 2)]); od.move_to_end("x"); print(od, list(od), od == {"x": 1, "y": 2})
P = collections.namedtuple("P", "x y"); p = P(1, y="b"); print(p, p._asdict(), p._replace(x=5), p[0], P._fields, P._make([3, 4]))
