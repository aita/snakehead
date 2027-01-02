# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""obj.__dict__.update() with the dicts there are: **kwargs, a dict[str, Any] that typed code has, one of its own; setters that
collect, or that change the dict on the way."""
import gc


class Rec:
    def __init__(self, **k):
        self.__dict__.update(k)


class Told:
    seen = []

    def __init__(self, k):
        self.held = k
        for name in list(k):
            setattr(self, name, k[name])
        self.__dict__.update({"z" + str(i): [i] * 3 for i in range(20)})

    @property
    def level(self):
        return self._level

    @level.setter
    def level(self, v):
        gc.collect()
        Told.seen.append([v] * 50)
        self._level = v


for n in range(3):
    r = Rec(a=[n] * 5, b=str(n) * 30, c={"x": n}, d=n + 0.5)
    print(r.a, r.b, r.c, r.d, sorted(vars(r)))
t = Told({"level": "high", "other": (1, "two")})
print(t.level, t.other, t.z19, len(Told.seen))
print(sorted(vars(Rec(**{f"k{i}": "v" * i for i in range(12)})).items()))
