# snakehead: mode=python
"""vars() of an object without hints: its attributes in the order they were first set."""
class Base:
    def __init__(self, k):
        self.a = 1
        if k: self.b = 2
class D(Base):
    def __init__(self, k):
        super().__init__(k)
        self.c = 3
class Root:
    def __init__(self): self.tag = 'r'
class Mid(Root):
    def __init__(self):
        self.mid = 1
        super().__init__()
        self.z = 3
class Lazy:
    x = 5
    def __init__(self, k):
        self.q = 1
        if k: self.x = 7
def show(o):
    print([k for k, v in vars(o).items()])
for o in [D(0), Base(1), Mid(), Lazy(0), Lazy(1)]: show(o)
class N:
    def __init__(self, k):
        self.z = 0
        if k > 1:
            self.y = 1
            self.b = 2
        elif k:
            self.y = 5
            self.b = 3
        else:
            self.y = self.b = None
        self.a = 4
for k in range(3): show(N(k))
class D2(N):
    def __init__(self, k):
        self.first = 1
        super().__init__(k)
        self.last = 2
d = D2(1); d.more = 5; show(d)
class E(Exception):
    def __init__(self, code):
        super().__init__(code)
        self.code = code
        self.extra = 1
show(E(1))
class Few:
    def __init__(self, k):
        if k: self.p = 1
class More(Few):
    def __init__(self, k):
        super().__init__(k)
        self.a = 2
m = More(1)
m.late = 3
def names(o):
    return sorted(vars(o)), sorted(vars(o).items()), sorted(k for k, _ in vars(o).items()), sorted((k, v) for k, v in vars(o).items()), vars(o) == {'a': 2, 'late': 3, 'p': 1}
print(names(m), names(More(0)))
