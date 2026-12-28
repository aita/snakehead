# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class M:
    def __init__(self, v):
        self.v = v
        self.seen = []
    def __add__(self, o):
        self.seen.append(o)
        return M(self.v)
    def __getitem__(self, k):
        self.seen.append(k)
        return k
    def __setitem__(self, k, v):
        self.seen.append((k, v))
    def __call__(self, *a, **k):
        self.seen.append((a, sorted(k)))
        return a
    def __lt__(self, o):
        self.seen.append(o)
        return True
    def __contains__(self, o):
        self.seen.append(o)
        return o is None
    def __format__(self, spec):
        self.seen.append(spec)
        return "M"
m = M(1)
r = [m + 1, m + "s", m + 2.5, m + None, m + [1]]
m[1]; m["k"]; m[1.5]; m[(1, "a")]
m[0] = "v"; m["x"] = 2.5
m(1, "a", k=2); m()
m < 1; m < "s"; m < 2.5
print(None in m, 3 in m, f"{m:>3}{m}", format(m, "x"))
def kinds(xs):
    return [type(x).__name__ for x in xs]
print(kinds(m.seen), m.seen[1] * 2, m.seen[0] + 1, m.seen[2] / 2)
