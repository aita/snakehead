# snakehead: mode=python
# A dataclass with a default_factory, called by what is known as it runs: T(**d), map(T, xs), a class as a parameter.
from dataclasses import dataclass, field
from collections import defaultdict
@dataclass
class T:
    a: int
    b: object = field(default_factory=list)
    c: object = field(default_factory=lambda: {"k": [1]})
    d: object = field(default_factory=lambda: defaultdict(int))
    e: str = "e"
    f: object = field(default_factory=dict, repr=False)
d = {"a": 1}
x, y = T(**d), T(**d)
x.b.append(3); x.c["z"] = 1; x.d["q"] += 1; x.f[1] = 2
print(x, y, x.f, y.f)
print(T(*[5, "B"]), T(*(6,), e="E"), [t.a for t in map(T, [1, 2])], T(**{"a": 2, "c": 0}))
@dataclass
class U(T):
    g: object = field(default_factory=set, kw_only=True)
def make(cls, **k): return cls(**k)
u = make(U, a=9); u.g.add(1); print(u, make(U, a=1).g, make(T, a=3, b=1).b)
try: T(**{})
except TypeError as e: print(e)
