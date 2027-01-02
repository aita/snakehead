# snakehead: mode=python
# vars(obj), as a loop walks it, in dynamic code: with the attributes set after __init__ and by setattr().
from dataclasses import dataclass


class N:
    def __init__(self, **kw):
        for k in kw:
            setattr(self, k, kw[k])


class M:
    z = 1

    def __init__(self):
        self.a = 1
        self.xs = [1, 2]


class K(M):
    def __init__(self):
        super().__init__()
        self.late = None

    def shown(self):
        return [f"{k}={v!r}" for k, v in vars(self).items()]


@dataclass
class P:
    x: int
    y: str = "y"


def pairs(o):
    out = []
    for k, v in vars(o).items():
        out.append((k, v))
    return out


n = N(a=1, b="x")
n.c = 3
print(pairs(n), pairs(N()))
m = M()
m.q = 2
setattr(m, "r", [3])
m.a = "changed"
print(pairs(m), pairs(M()))
k = K()
k.extra = (1, 2)
print(k.shown(), pairs(P(1)))
for name in vars(n):
    print(name)
for v in vars(k).values():
    print(v)
for bad in (3, "s", [1], None):
    try:
        pairs(bad)
    except TypeError as e:
        print(e)
