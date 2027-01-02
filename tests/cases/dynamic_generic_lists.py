# snakehead: mode=python
"""A list of no known type given to a generic function of a standard module."""
import random
class D:
    def __init__(self, xs): self.xs = xs; self.r = random.Random(3)
    def pick(self): return self.r.choice(self.xs) in self.xs, sorted(map(str, self.r.sample(self.xs, 2))) != [], len(self.r.choices(self.xs, k=4))
    def mix(self): self.r.shuffle(self.xs); return sorted(self.xs, key=str)
d = D([1, "a", None]); print(d.pick(), d.mix(), random.choice(d.xs) in d.xs)
k = D(["x"]); print(k.r.choice(k.xs))
