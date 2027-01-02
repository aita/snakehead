# snakehead: mode=python
"""Which comparisons sort(), min(), heapq and bisect make without hints, in which order (a __lt__ may print, raise or
change the list), and what they give where < is no total order (a nan)."""
import bisect
import heapq


class Rng:
    """Numbers that look drawn, the same each time."""

    def __init__(self, seed):
        self.n = seed

    def randrange(self, k):
        self.n = (self.n * 1103515245 + 12345) % 2147483648
        return self.n // 65536 % k

    def choice(self, xs):
        return xs[self.randrange(len(xs))]


class Version:
    def __init__(self, n):
        self.n = n

    def __lt__(self, other):
        print("lt", self.n, other.n)
        return self.n < other.n

    def __gt__(self, other):
        print("gt", self.n, other.n)
        return self.n > other.n


class Dev(Version):
    def __lt__(self, other):
        return not isinstance(other, Dev) or self.n < other.n

    def __gt__(self, other):
        return isinstance(other, Dev) and self.n > other.n


def shown(vs):
    return " ".join(f"{type(v).__name__}{v.n}" for v in vs)


vs = [Version(3), Dev(5), Version(1), Dev(2), Dev(4), Version(2)]
print("sort", shown(sorted(vs)))
print("rev", shown(sorted(vs, reverse=True)))
print("min", min(vs).n, max(vs).n, min(vs[0], vs[1]).n, max(vs[0], vs[1]).n)
heap = []
for x in vs:
    heapq.heappush(heap, x)
print("heap", shown(heap))
print("pop", shown([heapq.heappop(heap) for _ in vs]))
vs.sort()
print("bisect", bisect.bisect_left(vs, Version(2)), bisect.bisect_right(vs, Dev(4)))


class Job:
    def __init__(self, name, pri):
        self.name = name
        self.pri = pri

    def __lt__(self, other):
        if self.pri is None or other.pri is None:
            raise ValueError("no priority")
        return self.pri < other.pri


jobs = [Job("root", None), Job("b", 4), Job("c", 3), Job("d", 8), Job("e", 5), Job("f", 9)]
try:
    heapq.heappush(jobs, Job("new", 1))
except ValueError as e:
    print(e, [j.name for j in jobs])
try:
    heapq.heappop(jobs)
except ValueError as e:
    print(e, [j.name for j in jobs])


class Grows:
    """Its < changes the heap while it is sifted."""

    def __init__(self, n):
        self.n = n

    def __lt__(self, other):
        if len(held) < 8:
            held.append(self)
        return self.n < other.n


held = [Grows(n) for n in (5, 6, 7, 8)]
try:
    heapq.heappush(held, Grows(1))
except RuntimeError as e:
    print(e, [g.n for g in held])

rng = Rng(3)
xs = [rng.randrange(100) for _ in range(200)]
h = []
for x in xs:
    heapq.heappush(h, x)
print(h[:20])
g = list(xs)
heapq.heapify(g)
print(g[:20], heapq.heappushpop(g, 5), heapq.heapreplace(g, 50), g[:9])
m = list(xs)
heapq.heapify_max(m)
heapq.heappush_max(m, 1000)
print(m[:9], heapq.heappop_max(m), heapq.heapreplace_max(m, 3), heapq.heappushpop_max(m, 2), m[:9])
print([heapq.heappop(h) for _ in range(12)], heapq.nsmallest(5, xs), heapq.nlargest(5, xs), heapq.nsmallest(3, xs, key=lambda x: -x))
try:
    heapq.heapify(["a", 1, "b"])
except TypeError as e:
    print(e)


def key(x):
    return x[1]


nan = float("nan")
rng = Rng(5)
xs = [rng.choice([1.5, nan, 2, 0.5, -3, 7.25]) for _ in range(40)]
print(sorted(xs))
print(sorted(xs, reverse=True))
ys = [(i, rng.randrange(9)) for i in range(150)]
print(sorted(ys, key=key)[:30], sorted(ys, key=key, reverse=True)[:30])
zs = [rng.randrange(1000) for _ in range(500)]
print(sorted(zs) == sorted(sorted(zs)), sorted(zs)[::50], sorted(map(str, zs))[:9])
count = [0]


class C:
    def __init__(self, n):
        self.n = n

    def __lt__(self, other):
        count[0] += 1
        if self.n == 77 and other.n > 990:
            raise ValueError("stop")
        return self.n < other.n


print([c.n for c in sorted([C(z) for z in zs])][::60], count)
try:
    sorted([C(77), C(995), C(3)])
except ValueError as e:
    print(e, count)
try:
    sorted([1, "a", 2])
except TypeError as e:
    print(e)
ws = [C(z) for z in zs[:80]]
ws.sort(reverse=True)
print([w.n for w in ws][:10], count)
ws.sort(key=lambda w: w.n % 10)
print([w.n for w in ws][:10], count)
