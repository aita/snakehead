import time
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
class Vector:
    def __init__(self) -> None:
        self._storage: list[Node | Edge] = []
    def append(self, e: Node | Edge) -> None:
        self._storage.append(e)
    def at(self, i: int) -> Node | Edge:
        return self._storage[i]
    def size(self) -> int:
        return len(self._storage)
def go(n: int) -> int:
    nodes = Vector()
    edges = Vector()
    for i in range(100):
        nodes.append(Node(i))
    for i in range(99):
        a = nodes.at(i)
        b = nodes.at(i + 1)
        if isinstance(a, Node) and isinstance(b, Node):
            edges.append(Edge(a, b))
    s = 0
    for k in range(n):
        for i in range(nodes.size()):
            x = nodes.at(i)
            if isinstance(x, Node):
                s += x.weight()
            else:
                raise AttributeError("weight")
        for i in range(edges.size()):
            y = edges.at(i)
            if isinstance(y, Edge):
                s += y.span()
            else:
                raise AttributeError("span")
    return s
for r in range(5):
    t0 = time.perf_counter_ns()
    v = go(50000)
    print(v, (time.perf_counter_ns() - t0) // 1000000, "ms")
