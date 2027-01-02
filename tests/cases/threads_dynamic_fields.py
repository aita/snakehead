# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Threads that store and read the attributes of one object through Anys: each read is a value some thread
# stored, whole (an Any is two words, its type and what it holds)
import threading


class Node:
    count = 0

    def __init__(self, v):
        self.v = v
        self.name = "n"
        self.next = None
        self.n: int = 0
        self.f: float = 0.0
        self.s: str = ""
        self.xs: list[int] = []


def work(o, k, bad):
    values = [k, float(k), "s" * (k + 1), (k, k), [k], None, 10**20 + k, Node(k)]
    for i in range(2000):
        o.v = values[i % 8]
        v = o.v
        t = type(v).__name__
        if t not in ("int", "float", "str", "tuple", "list", "NoneType", "Node"):
            bad.append(t)
        if t == "tuple" and v[0] != v[1]:
            bad.append(v)
        if t == "str" and v.strip("s") != "":
            bad.append(v)
        if t == "Node" and v.v not in range(4):
            bad.append("node")
        setattr(o, "name", str(k) * 3)
        if getattr(o, "name") not in ("n", "000", "111", "222", "333"):
            bad.append("name")
        o.next = values[7]
        o.n = 10**25 + k
        o.f = float(k)
        o.s = str(k) * 20
        o.xs = [k, k]
        if o.n % 10**25 not in range(4) or o.f > 3.0 or len(set(o.s)) != 1 or len(set(o.xs)) != 1:
            bad.append("typed")
        if o.next.v not in range(4):
            bad.append("next")
        Node.count = k
        if o.count not in range(4):
            bad.append("count")


def main():
    o = Node(0)
    bad = []
    ts = [threading.Thread(target=work, args=([o][0], k, bad)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(bad[:5], len(bad), type(o.next).__name__, len(o.s))


main()
