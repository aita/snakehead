# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Calls with fewer, more or other arguments than the function takes: a TypeError where they run
import math, dataclasses, collections
def t(g):
    try: print("ok", g())
    except Exception as e: print(type(e).__name__, e)
def ff(a, *, k): return a
def pos(a, b, /, c=1): return (a, b, c)
def kwo(*, x, y): return x
def gen(a): yield a
async def co(a): return a
@dataclasses.dataclass
class P:
    x: int
    y: int = 0
class N: pass
class S:
    @staticmethod
    def s(a): return a
    @classmethod
    def c(cls, a): return a
    @property
    def p(self): return 1
    def __call__(self, z): return z
class E(Exception):
    def __init__(self, code): self.code = code
Pt = collections.namedtuple("Pt", "x y")
t(lambda: ff(1)); t(lambda: ff(1, 2, k=1)); t(lambda: ff())
t(lambda: pos(1)); t(lambda: pos(a=1, b=2)); t(lambda: pos(1, 2, 3, 4)); t(lambda: pos(1, 2, c=3))
t(lambda: kwo()); t(lambda: kwo(x=1)); t(lambda: kwo(1))
t(lambda: gen()); t(lambda: co())
t(lambda: P()); t(lambda: P(1, 2, 3)); t(lambda: P(1, z=2)); t(lambda: P(1, x=2))
t(lambda: N(1)); t(lambda: N(a=1))
t(lambda: S.s()); t(lambda: S.c()); t(lambda: S().c(1, 2)); t(lambda: S()()); t(lambda: S()(1, 2))
t(lambda: E()); t(lambda: Pt(1)); t(lambda: Pt(1, 2, 3)); t(lambda: Pt(1, z=2))
t(lambda: abs()); t(lambda: abs(1, 2)); t(lambda: isinstance(1)); t(lambda: ord())
t(lambda: "a".join()); t(lambda: "a".split(1, 2, 3)); t(lambda: {}.get()); t(lambda: [].pop(1, 2)); t(lambda: "x".startswith())
t(lambda: (lambda a: a)()); t(lambda: (lambda: 1)(2))
def outer():
    def inner(q): return q
    return inner()
t(outer)
t(lambda: S.nope()); t(lambda: ff(*[1, 2], k=3))
class B:
    def __init__(self, a): self.a = a
class C(B):
    def __init__(self): super().__init__()
t(lambda: C())
t(lambda: range()); t(lambda: list(1, 2)); t(lambda: dict(1, 2)); t(lambda: str(1, 2, 3, 4)); t(lambda: sorted()); t(lambda: print(1, foo=2))
t(lambda: object(1)); t(lambda: getattr(1)); t(lambda: max()); t(lambda: sum()); t(lambda: zip(1)); t(lambda: enumerate()); t(lambda: float(1, 2)); t(lambda: bool(1, 2)); t(lambda: set(1, 2)); t(lambda: tuple(1, 2)); t(lambda: next()); t(lambda: iter()); t(lambda: round()); t(lambda: chr()); t(lambda: hash()); t(lambda: id())
