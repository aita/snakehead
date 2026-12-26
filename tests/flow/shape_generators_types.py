# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def gen(vals):
    for v in vals:
        yield v
def pairs(a, b):
    for x in a:
        for y in b:
            yield x, y
def chain(*its):
    for it in its:
        yield from it
def running(vals):
    t = None
    for v in vals:
        t = v if t is None else t + v
        yield t
class Stream:
    def __init__(self, vals):
        self.vals = vals
    def __iter__(self):
        return gen(self.vals)
    def take(self, n):
        out = []
        for v in self:
            if len(out) == n:
                break
            out.append(v)
        return out
print(list(gen([1, "a", 2.5])), list(pairs([1, "x"], (2.5, None))), list(chain([1], "ab", (2.5,), {"k": 1}, gen([None]))), list(running([1, 2, 3.5])), list(running(["a", "b"])), list(running([[1], [2]])), Stream([1, "s", None]).take(2), sum(gen([1, 2 ** 64])), max(gen([1.5, 2])), dict(pairs("ab", [1])), [v * 2 for v in gen([1, "a"])], any(v is None for v in gen([0, None])), sorted(gen([3, 1.5, True])))
g = (v * 2 for v in [1, "a", 2.5])
print(next(g), next(g), list(g), list(x for x in range(3) if x), {k: v for k, v in zip("ab", gen([1, "s"]))})
