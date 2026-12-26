# SPDX-License-Identifier: MIT
# Container classes whose objects hold values of one type each: a vector, a bag that has a vector, a table
# of entries in chains, a function that makes a vector. No hints. The solver keeps the objects of such a class
# apart by the place that makes them, so what comes out of one is what went into it (flow_test.py):
# holds: weight e = Edge,NoneType
# holds: main found = Node,NoneType
# holds: main label = NoneType,str
# holds: main first = Node,NoneType
# holds: main word = NoneType,str
# holds: Edge a = Node,NoneType
# holds: get e = Entry,NoneType


class Vector:
    def __init__(self, size=0):
        self._storage = [None] * size
        self._last = 0

    def append(self, elem):
        if self._last >= len(self._storage):
            self._storage = self._storage + [None] * (len(self._storage) + 4)
        self._storage[self._last] = elem
        self._last += 1

    def at(self, idx):
        return self._storage[idx]

    def size(self):
        return self._last

    def for_each(self, fn):
        for i in range(self._last):
            fn(self._storage[i])


def vector_with(elem):
    v = Vector(1)
    v.append(elem)
    return v


class Bag:
    def __init__(self):
        self._items = Vector()

    def add(self, obj):
        self._items.append(obj)

    def first(self):
        return self._items.at(0)

    def collect(self, fn):
        out = Vector()
        self._items.for_each(lambda x: out.append(fn(x)))
        return out


class Entry:
    def __init__(self, key, value, nxt):
        self.key = key
        self.value = value
        self.nxt = nxt


class Table:
    def __init__(self):
        self._buckets = [None] * 8
        self._size = 0

    def put(self, key, value):
        i = key % 8
        self._buckets[i] = self._new_entry(key, value, self._buckets[i])
        self._size += 1

    def _new_entry(self, key, value, nxt):
        return Entry(key, value, nxt)

    def get(self, key):
        e = self._buckets[key % 8]
        while e is not None:
            if e.key == key:
                return e.value
            e = e.nxt
        return None

    def values(self):
        out = Vector(self._size)
        for b in self._buckets:
            e = b
            while e is not None:
                out.append(e.value)
                e = e.nxt
        return out


class Node:
    def __init__(self, k):
        self.k = k


class Edge:
    def __init__(self, a, b):
        self.a = a
        self.b = b


def weight(edges):
    total = 0
    for i in range(edges.size()):
        e = edges.at(i)
        total += e.a.k + e.b.k
    return total


def main():
    nodes = Vector()
    edges = Vector()
    for i in range(4):
        nodes.append(Node(i))
    for i in range(3):
        edges.append(Edge(nodes.at(i), nodes.at(i + 1)))
    names = vector_with("a")
    names.append("b")
    counts = vector_with(1)
    bag = Bag()
    bag.add(nodes.at(0))
    words = Bag()
    words.add("x")
    ks = bag.collect(lambda n: n.k)
    by_k = Table()
    by_name = Table()
    for i in range(4):
        by_k.put(i, nodes.at(i))
        by_name.put(i, "n" + str(i))
    found = by_k.get(2)
    label = by_name.get(3)
    vs = by_name.values()
    first = bag.first()
    word = words.first()
    print(weight(edges), names.at(1), counts.at(0), ks.at(0), found.k, label, vs.size(), first.k, word)


main()
