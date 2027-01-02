# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code in several threads: lists, fields and class attributes that all of them read and write."""
from threading import Lock, Thread


class Box:
    kind = 1

    def __init__(self, v):
        self.v = v
        self.items = [0, 0.5, "a", None]

    def step(self, k):
        self.v = k
        self.items[k % 4] = k if k % 2 else float(k)
        return self.items[(k + 1) % 4]


class Named(Box):
    def __repr__(self):
        return "Named(" + str(self.v) + ")"


def pick(table, key, other=None):
    return table[key] if key in table else other


lock = Lock()
done = []
box = Box(1)
box.v = "text"
shared = [1, "two", 3.0]
table = {"a": 1, 2: "b", None: 0.5}
box = [box, Named("n"), {"k": [1, None]}]


def work(n):
    seen = 0
    for i in range(2000):
        x = box[0].step(i)
        y = box[0].v
        table[i % 5] = [n]
        if pick(table, "a") != 1 or pick(table, "none", i) != i:
            seen = seen - 100
        if i % 500 == 0:
            seen = seen + len(repr(box[1:])) - len(repr([box[1], {"k": [1, None]}])) + len(f"{box[1]}") - 8
        shared[i % 3] = [i, n]
        z = shared[(i + 1) % 3]
        if x == y or z is None:
            seen = seen + 1
        a, b = [i, n]
        seen = seen + len(shared) - 3 + (b - n) + (a - i) + Box.kind - box[1].kind
    with lock:
        done.append(n)
    return seen


ts = [Thread(target=work, args=(k,)) for k in range(4)]
for t in ts:
    t.start()
for t in ts:
    t.join()
print(sorted(done), len(box[0].items), len(shared), len(shared[0]), len(table), repr(box[1:]))
