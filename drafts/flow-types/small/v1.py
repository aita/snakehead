import time
class Vector[T]:
    def __init__(self) -> None:
        self._storage: list[T] = []
    def append(self, e: T) -> None:
        self._storage.append(e)
    def at(self, i: int) -> T:
        return self._storage[i]
    def size(self) -> int:
        return len(self._storage)
class Node:
    def __init__(self, k: int) -> None:
        self.k = k
    def weight(self) -> int:
        return self.k + 1
class Edge:
    def __init__(self, a: Node, b: Node) -> None:
        self.a = a
        self.b = b
    def span(self) -> int:
        return self.b.k - self.a.k
def go(n: int) -> int:
    nodes: Vector[Node] = Vector()
    edges: Vector[Edge] = Vector()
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
