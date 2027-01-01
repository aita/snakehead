# snakehead: mode=python
"""asdict(), astuple(), fields(), replace() and is_dataclass() of objects of no known type."""
import dataclasses, collections, copy, json
from dataclasses import dataclass, field, asdict, replace, astuple, fields, is_dataclass
@dataclass
class A:
    x: int
    y: object = None
    z: object = field(default_factory=dict, repr=False)
@dataclass
class B:
    a: A
    n: object = field(default_factory=list, compare=False)
    k: int = field(default=7, kw_only=True)
@dataclass(frozen=True)
class F:
    p: object
    q: float = 1.5
@dataclass(repr=False, eq=False)
class Q:
    m: object = field(init=False, default=3)
    w: int = 1
class C(A): pass
P = collections.namedtuple("P", "u v")
class Plain:
    def __init__(self): self.v = 1
def dump(o): return asdict(o), astuple(o), [f.name for f in fields(o)], is_dataclass(o)
def e(g, *a, **k):
    try: return g(*a, **k)
    except TypeError as x: return str(x)
l = [1, {"k": A(2)}]
b = B(A(1, "q"), l)
d = dump(b); print(d); d[0]["n"].append(9); print(l)
for o in [F(1), F((1, F(2))), Q(), C(4, [A(5)]), A(1, P(A(1), 2)), A(1, collections.defaultdict(list, a=[F(1)]))]: print(dump(o))
for o in [1, "a", None, Plain(), P(1, 2), A, [A(1)], int]: print(is_dataclass(o), e(asdict, o), e(astuple, o), e(replace, o))
print(e(fields, 3), [f.name for f in fields(A)], [(f.name, f.init, f.repr, f.compare, f.kw_only) for f in fields(B)], [(f.name, f.init) for f in fields(Q())])
def r(o, **k): return replace(o, **k)
print(r(b, k=1), r(F(1), p="z"), e(r, Q(), m=1), e(r, F(1), nope=1), r(C(1), y=2), type(r(C(1))).__name__)
print(asdict(b, dict_factory=collections.OrderedDict), astuple(F(1), tuple_factory=list), json.dumps(asdict(F([1, "x"]))))
print(dataclasses.asdict(A(1)), dataclasses.is_dataclass(b), asdict(C(1)) == asdict(A(1)))
