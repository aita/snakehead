# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""getattr(o, "__dict__") gives the object's own attributes to change, as o.__dict__ does: they hold what is put there."""

class V:
    def __init__(self, n):
        self.n = n
        self.xs = [n]


class W:
    def __init__(self, n):
        self.n = n

    def add(self, k):
        return self.n + k


def run():
    v = V(4)
    d = getattr(v, "__dict__")
    d["n"] = "text"
    d["xs"].append("b")
    print(v.n, v.xs, d)
    w = W(3)
    print(w.add(2), sorted(getattr(w, "__dict__").items()))
    getattr(w, "__dict__")["n"] = 2.5
    print(w.add(2))


run()
