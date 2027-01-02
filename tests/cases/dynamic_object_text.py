# snakehead: mode=python
"""The text of an object whose class has no __repr__, without hints: its class and its address, in a dataclass and in a list too."""
from dataclasses import dataclass
class V:
    def __init__(self, x): self.x = x
@dataclass
class D:
    v: V
    n: int
@dataclass
class E:
    d: D
def cut(s): return "?".join([p.split(" at 0x")[0] for p in s.split(">")])
def f(d, xs):
    print(cut(str(d)), cut(repr(d)), cut(f"{d} {d!r}"), cut(str(xs)), cut(f"{xs}"))
    print(cut("%s %r" % (d, xs)), cut("{} {!r}".format(d, d)))
d = D(V(1), 2)
f(d, [V(1)]); print(cut(str(E(d))), cut(str({"a": d})), cut(str((V(1), 1))), cut(str([V(3)])), cut(str(V(2))))
