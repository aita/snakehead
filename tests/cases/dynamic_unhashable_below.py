# snakehead: mode=python
"""A class with an __eq__ and no __hash__ is unhashable, though a class above it has a __hash__; one below it that writes
one is hashable again. Dataclasses the same."""
from dataclasses import dataclass
class H:
    def __init__(self, a): self.a = a
    def __hash__(self): return 1
class H0:
    def __hash__(self): return 1
class E(H):
    def __eq__(self, o): return True
class F(H): pass
class G(E):
    def __hash__(self): return 5
class K(E): pass
@dataclass
class D1(H0):
    a: object
@dataclass(frozen=True)
class D2:
    a: object
@dataclass
class D5:
    a: object
    def __hash__(self): return 9
class D6(D5): pass
@dataclass
class D7(D5):
    b: object = 2
@dataclass(eq=False)
class D8(H0):
    a: object
def f(h):
    try: hash(h)
    except TypeError as e: r = str(e)
    else: r = "hashed"
    try: return r, len({h}), {h: 1}[h]
    except TypeError as e: return r, "no key"
for h in [H(1), E("a"), F(None), G(2), K(3), D1(1), D2(1), D5(3), D6(3), D7(3), D8(1)]: print(type(h).__name__, f(h))
