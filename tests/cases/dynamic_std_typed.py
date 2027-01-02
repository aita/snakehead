# snakehead: mode=python
# SPDX-License-Identifier: MIT
# The standard modules' functions and classes in a module that is typed but for some names: typed code's where the
# program gives them values of one type, dynamic code's where one is an Any (compiler/ocaml/src/semantic/std_uses.ml).
import bisect
import heapq
import math
import random
import re
from bisect import insort
from collections import Counter, OrderedDict, defaultdict, deque
from heapq import heappop, heappush


def odd(flag):   # (no type for its result: the module is no ordinary one)
    if flag:
        v = 1
    else:
        v = "one"
    return v


def shortest(edges, start, n):   # ints alone
    dist = [10**9] * n
    dist[start] = 0
    heap = [(0, start)]
    while heap:
        d, u = heapq.heappop(heap)
        if d > dist[u]:
            continue
        for v, w in edges[u]:
            if d + w < dist[v]:
                dist[v] = d + w
                heapq.heappush(heap, (d + w, v))
    return dist


def mixed_heap(xs):   # ints and floats in one heap, then a str, which < does not take
    h = []
    for x in xs:
        heappush(h, x)
    out = [heappop(h) for _ in range(len(h))]
    try:
        heappush(h, 1)
        heappush(h, odd(False))
    except TypeError as e:
        out.append(str(e))
    return out


def shadowed(heappush, h):   # a parameter of the name
    heappush(h, 3)
    return h


class Task:
    def __init__(self, rank, name):
        self.rank = rank
        self.name = name

    def __lt__(self, other):
        return self.rank < other.rank


def tasks():
    h = []
    for i, n in enumerate(["c", "a", "b"]):
        heapq.heappush(h, Task((i * 2) % 3, n))
    return [heapq.heappop(h).name for _ in range(3)]


def words(text):
    seen = Counter(re.findall(r"\w+", text))
    by_size = defaultdict(list)
    for w in sorted(seen):
        by_size[len(w)].append(w)
    last = deque(maxlen=2)
    for w in text.split():
        last.append(w)
    return seen.most_common(2), dict(by_size), list(last)


def kinds():
    box = [deque([1, 2]), Counter("abca"), re.match(r"(\d+)", "12 x"), OrderedDict(a=1), odd(True), "s"]
    for b in box:
        print(type(b).__name__, isinstance(b, deque), isinstance(b, (Counter, dict)), end="; ")
    print()
    box[0].append("three")   # (a deque of ints as long as nothing else is put into it)
    box[1]["z"] += 5
    print(box[0], box[1].most_common(1), box[2].group(1))


def places():
    ints = [1, 3, 5]
    insort(ints, 4)
    some = [1, 2.5, 7]
    insort(some, odd(True))
    names = ["a", "c"]
    print(ints, some, bisect.bisect_left(ints, 4), bisect.bisect(names, odd(False)))
    print(math.prod([2, 3]), math.prod([2, odd(True), 1.5]), math.prod(ints, start=2))
    random.seed(3)
    print(random.choice(ints) in ints, random.choice(["x", 1]) in ("x", 1), len(random.sample(names, 2)))


print(shortest([[(1, 4), (2, 1)], [(3, 1)], [(1, 2), (3, 5)], []], 0, 4))
print(mixed_heap([3, 1.5, 2]), shadowed(lambda h, x: h.append(x * 2), [1]), tasks())
print(words("a bb a cc bb a ddd"))
kinds()
places()
try:
    heapq.heappush(odd(True), 1)
except TypeError as e:
    print(e)
try:
    heapq.heappop([])
except IndexError as e:
    print(e)
