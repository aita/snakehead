# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A property that __init__ sets, and attributes that a decorator gives a class
class P:
    @property
    def x(self): return self._x
    @x.setter
    def x(self, value):
        if value is None: raise ValueError("none")
        self._x = value
    def __init__(self, x, flag=0):
        if flag: self.x = x
        else:
            self.x = [x]
        self.y = 1
class Q(P):
    def __init__(self, x):
        self.x = x
        self.z = self.x
print(P(1).x, P("s", 1).x, Q(3).z)
for f in (lambda: Q(None),):
    try: f()
    except Exception as e: print(type(e).__name__, e)
class P3:
    @property
    def x(self): return self._x
    @x.setter
    def x(self, value): self._x = value
    def __init__(self, x): self.x = x
p = P3(1); print(p.x)
q = P3("s"); print(q.x, vars(q))
registry = {}
def register(cls):
    registry[cls.__name__] = cls
    cls.tag = cls.__name__.lower()
    return cls
def named(name):
    def deco(cls):
        cls.title = name
        def hello(self): return "hi " + self.title
        cls.hello = hello
        return cls
    return deco
@register
class A: pass
@named("bee")
class B:
    def __init__(self, x): self.x = x
print(registry, A.tag, A().tag, B.title, B(1).hello(), B(2).x)
