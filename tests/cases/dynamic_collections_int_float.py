# snakehead: mode=python
"""An int or a bool given to an object of collections that held floats, or ints, first: it stays what it is."""
from collections import ChainMap, Counter, OrderedDict, defaultdict, deque

q = deque()
q.append(1.0)
q.append(9007199254740993)
print(q.pop() == 9007199254740993, q)
q.append(2)
q.appendleft(3)
q.insert(1, True)
q[0] = 4
q.extend([5, 6])
more = [7, 8]
q.extend(more)
q += [9]
print(q, q.count(1), q.index(5), 2.0 in q)

n = deque([1])
n.append(True)
print(n, n.pop() is True)

rows = deque([(0.5, "a")])
rows.append((1, "b"))
print(rows)


class Window:
    def __init__(self, size):
        self.items = deque([0.5], maxlen=size)

    def add(self, v):
        self.items.append(v)

    def start(self, values):
        self.items = deque(values)


w = Window(2)
w.add(1)
w.add(2)
print(w.items)
w.start([3, 4])
print(w.items)

dist = defaultdict(lambda: float("inf"))
dist["s"] = 0
dist["a"] = dist["s"] + 2
print(dist["s"], dist["a"], dist["t"])

d = defaultdict(float)
d["a"] = 1
d["b"] += 1
d.update({"c": 2})
print(d, d.get("z", 0), d.setdefault("k", 4), d.pop("q", 0))
by = defaultdict(int)
by[1.0] += 1
by[2] += 1
print(by)

o = OrderedDict()
o["a"] = 1.5
o["b"] = 2
print(list(o.items()), o.setdefault("c", 3))
c = Counter([1.0])
c[2] += 1
print(c)
m = ChainMap({"a": 1.5})
m["b"] = 2
print(m["b"], m)
