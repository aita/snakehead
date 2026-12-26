# SPDX-License-Identifier: MIT
"""A graph of blocks and edges kept in lists, dicts and sets, walked by recursion; tuples as results; floats in
fields; a generator of numbers that is an object. Without hints (tests/flow_test.py)."""


class Random:
    def __init__(self):
        self.seed = 74755

    def next(self):
        self.seed = ((self.seed * 1309) + 13849) & 65535
        return self.seed


class Block:
    def __init__(self, name):
        self.name = name
        self.in_edges = []
        self.out_edges = []
        self.weight = 0.5


class Edge:
    def __init__(self, graph, src, dst):
        self.src = graph.block(src)
        self.dst = graph.block(dst)
        self.src.out_edges.append(self)
        self.dst.in_edges.append(self)


class Graph:
    def __init__(self):
        self.blocks = {}
        self.edges = []
        self.start = None

    def block(self, name):
        if name not in self.blocks:
            self.blocks[name] = Block(name)
        if self.start is None:
            self.start = self.blocks[name]
        return self.blocks[name]

    def connect(self, a, b):
        self.edges.append(Edge(self, a, b))

    def depth_first(self, block, seen, order):
        if block.name in seen:
            return order
        seen.add(block.name)
        order.append(block.name)
        for e in block.out_edges:
            self.depth_first(e.dst, seen, order)
        return order

    def heaviest(self):
        best = None
        total = 0.0
        for name, b in sorted(self.blocks.items()):
            total += b.weight
            if best is None or b.weight > best.weight:
                best = b
        return best, total


def build(n):
    rnd = Random()
    g = Graph()
    for i in range(n):
        g.connect(i, (i + 1) % n)
        g.connect(i, rnd.next() % n)
        g.block(i).weight = (rnd.next() % 100) / 8
    return g


def main():
    g = build(9)
    start = g.start
    if start is not None:
        order = g.depth_first(start, set(), [])
        print(order, len(g.edges))
    best, total = g.heaviest()
    if best is not None:
        print(best.name, best.weight, total, [len(b.in_edges) for b in g.blocks.values()])
    pairs = [(e.src.name, e.dst.name) for e in g.edges if e.src.name < e.dst.name]
    print(len(pairs), pairs[0], max(b for a, b in pairs))


main()
