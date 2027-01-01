# snakehead: mode=python
# default_factory=lambda: a list, a dict or a set written out, whose items the field does not say.
from dataclasses import dataclass, field
@dataclass
class T: z: list = field(default_factory=lambda: ["top"])
@dataclass
class U:
    a: list = field(default_factory=lambda: [1, 2])
    b: dict = field(default_factory=lambda: {"k": 1})
    c: set = field(default_factory=lambda: {1})
    d: object = field(default_factory=lambda: (1, "x"))
    e: list = field(default_factory=lambda: [])
    f: list[int] = field(default_factory=lambda: [3])
    g: dict = field(default_factory=dict)
k = T; t = k(); t.z.append(5)
print(T(**{}), k(), t, T())
u = U(**{}); u.b[2] = None; u.a.append("s")
print(u, U())
def nested():
    @dataclass
    class V: z: list = field(default_factory=lambda: ["in"])
    m = V; return m(), V(**{})
r = nested(); print(r[0].z, r[1].z)
