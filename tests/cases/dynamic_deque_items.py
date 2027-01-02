# snakehead: mode=python
"""deques of items of several types."""
from collections import deque
d = deque(maxlen=3)
for i in range(5): d.append(i)
print(d, d.maxlen, sum(d), d == deque([2, 3, 4], maxlen=3))
d = 5
print(d)
def f(d, x):
    d.append(x)
    d += [1]
    for y in d: print(y, end=" ")
    print(d[-1], d[0], bool(d), sorted(d, key=str), type(d).__name__, isinstance(d, deque))
    d[0] = 7
    del d[1]
    c = d.copy(); c.clear()
    return d, c
print(f(deque(), "a")); print(f(deque([1, 2]), None))
print(f(deque("abc", 2), 3.5))
class Q:
    def __init__(self, it=None): self.d = deque(it or [])
    def push(self, x): self.d.append(x); return self
    def bfs(self, g, s):
        q = deque([s]); seen = {s}
        while q:
            n = q.popleft()
            yield n
            for m in g.get(n, []):
                if m not in seen: seen.add(m); q.append(m)
q = Q().push(1).push("a")
print(q.d, len(q.d), q.d[0], list(q.d), 1 in q.d)
q.d.rotate(1); q.d.extend([3, 4]); q.d.appendleft(None); q.d.extendleft("xy")
print(q.d, q.d.pop(), q.d.index(3), q.d.count("a"))
print(list(Q().bfs({1: [2, 3], 2: [4], 3: [4]}, 1)))
