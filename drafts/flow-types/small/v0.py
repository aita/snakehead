# snakehead: dynamic
import time
class Vector:
    def __init__(self):
        self._storage = []
    def append(self, e):
        self._storage.append(e)
    def at(self, i):
        return self._storage[i]
    def size(self):
        return len(self._storage)
class Node:
    def __init__(self, k):
        self.k = k
    def weight(self):
        return self.k + 1
class Edge:
    def __init__(self, a, b):
        self.a = a
        self.b = b
    def span(self):
        return self.b.k - self.a.k
def go(n):
    nodes = Vector()
    edges = Vector()
    for i in range(100):
        nodes.append(Node(i))
    for i in range(99):
        edges.append(Edge(nodes.at(i), nodes.at(i + 1)))
    s = 0
    for k in range(n):
        for i in range(nodes.size()):
            s += nodes.at(i).weight()
        for i in range(edges.size()):
            s += edges.at(i).span()
    return s
for r in range(5):
    t0 = time.perf_counter_ns()
    v = go(50000)
    print(v, (time.perf_counter_ns() - t0) // 1000000, "ms")
