# snakehead: mode=python
# next() of a generator expression, with a value for none and without.
class T:
    def __init__(self, xs): self.xs = xs
    def find(self, k, d=None): return next((x for x in self.xs if x == k), d)
    def first(self): return next(x * 2 for x in self.xs)
t = T([3, "a", 2.5])
print(t.find("a"), t.find(9), t.find(9, "no"), t.first(), next((i for i, x in enumerate(t.xs) if x == 2.5), -1))
try: T([]).first()
except StopIteration as e: print("stop", repr(e))
print([next((y for y in t.xs if type(y) is type(x)), None) for x in [1, "q", 1.0, None]])
d = {"a": 1, "b": 2}
print(next((k for k, v in d.items() if v == 2), "none"), next((k for k in d if k > "z"), ""), next(iter(d)), next((c for c in "xyz" if c > "x")))


def f(xs, k):
    it = (x for x in xs if x > k)
    return next(it, None)
print(f([1, 2, 3], 1), f([], 1))
