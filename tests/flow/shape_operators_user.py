# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Seq:
    def __init__(self, items):
        self.items = items
    def __getitem__(self, i):
        return self.items[i]
    def __len__(self):
        return len(self.items)
    def __contains__(self, v):
        return v in self.items
    def __iter__(self):
        return iter(self.items)
    def __call__(self, *a):
        return a
    def __bool__(self):
        return len(self.items) > 1
    def __neg__(self):
        return Seq(self.items[::-1])
class Truthy:
    def __len__(self):
        return 0
class Ctx:
    def __enter__(self):
        return [1, "a"]
    def __exit__(self, *a):
        return False
s = Seq([1, "a", 2.5, None])
print(s[0] + 1, s[1] * 2, s[-1], len(s), "a" in s, 3 in s, [x for x in s], s(), s(1, "b"), bool(s), bool(Seq([1])), (-s).items, not Truthy(), list(s)[2] / 2)
with Ctx() as got:
    print(got[0] + 1, got[1] * 2)
a, b, *c = s
print(a, b, c, sum(v for v in s if isinstance(v, (int, float))), max(Seq([1, 2.5])), sorted(Seq([3, 1])), dict(Seq([("k", 1)])), tuple(s), set(Seq([1, 1])))
