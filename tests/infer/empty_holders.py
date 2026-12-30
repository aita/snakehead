# SPDX-License-Identifier: MIT
"""Objects of collections that begin empty: what they hold is said by their first uses, as with a list's `[]`."""
import collections
from collections import Counter, OrderedDict, defaultdict, deque

GROUPS = defaultdict(list)
GROUPS["a"].append(1)
print(GROUPS["a"], len(GROUPS))

COUNTS = Counter()
for word in ["a", "b", "a"]:
    COUNTS[word] += 1
print(COUNTS)


def tally(words):
    seen = defaultdict(int)
    for w in words:
        seen[w] += 1
    waiting = deque()
    waiting.append(len(words))
    counted = Counter()
    counted.update(words)
    by_length = defaultdict(set)
    for w in words:
        by_length[len(w)].add(w)
    return seen, waiting, counted, by_length


print(tally(["a", "bb", "a"]))


class Graph:
    def __init__(self):
        self.next = defaultdict(list)
        self.queue = deque()
        self.weights = collections.defaultdict(lambda: 0)

    def edge(self, a, b):
        self.next[a].append(b)
        self.next[b].append(a)
        self.weights[(a, b)] += 1

    def distances(self, start):
        self.queue.append((start, 0))
        found = OrderedDict()
        while self.queue:
            node, d = self.queue.popleft()
            if node in found:
                continue
            found[node] = d
            for other in self.next[node]:
                self.queue.append((other, d + 1))
        return found


g = Graph()
g.edge("a", "b")
g.edge("b", "c")
print(g.distances("a"), g.weights[("a", "b")])

nested = defaultdict(lambda: defaultdict(int))
nested["x"][1] += 2
print(nested["x"][1])


def add(counts, key):
    counts[key] += 1


passed = Counter()
add(passed, "z")
print(passed)


class Shape:
    pass


class Circle(Shape):
    pass


class Square(Shape):
    pass


shapes = deque()
shapes.append(Circle())
shapes.append(Square())
maybe = deque(maxlen=2)
maybe.append(1)
maybe.append(None)
print(len(shapes), maybe)


class Stack[T]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def push(self, x: T) -> None:
        self.items.append(x)


stack = Stack()
stack.push(3)
print(stack.items)
