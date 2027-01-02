# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Descriptors: __get__, __set__, __delete__, __set_name__ (Syntax.Descriptors, stdlib/_dyn_descriptors.py)
import functools
class Field:
    n = 0
    def __init__(self, default=None):
        self.default = default
        Field.n += 1
        self.order = Field.n
    def __set_name__(self, owner, name):
        self.name = name
        owner.fields = getattr(owner, "fields", []) + [name]
    def __get__(self, obj, owner):
        if obj is None:
            return self
        return obj.__dict__.get(self.name, self.default)
    def __set__(self, obj, value):
        self.validate(value)
        obj.__dict__[self.name] = value
    def __delete__(self, obj):
        del obj.__dict__[self.name]
    def validate(self, v): pass
class IntField(Field):
    def validate(self, v):
        if not isinstance(v, int): raise TypeError(f"{self.name}: {v!r}")
class Model:
    def __init__(self, **kw):
        for k, v in kw.items(): setattr(self, k, v)
class User(Model):
    age = IntField(18)
    name = Field()
u = User(name="bob"); print(u.age, u.name, User.fields, u.__dict__, User.age.order, User.age is User.age)
u.age = 20; print(u.age, vars(u), getattr(u, "age"), hasattr(u, "age"))
try: u.age = "x"
except TypeError as e: print(e)
class Admin(User):
    level = IntField(1)
a = Admin(level=3, age=5); print(a.level, a.age, a.name, Admin.fields)
class cached:
    def __init__(self, f): self.f = f; self.__doc__ = f.__doc__
    def __set_name__(self, o, n): self.n = n
    def __get__(self, o, t=None):
        if o is None: return self
        print("compute", self.n, self.f.__name__)
        v = self.f(o)
        o.__dict__[self.n] = v
        return v
class C:
    @cached
    def big(self): return [1, 2]
c = C(); print(c.big, c.big, c.big is c.big, vars(c)); c.big = 5; print(c.big)
class Deco:
    def __init__(self, fn): self.fn = fn; self.calls = 0
    def __call__(self, *a, **k):
        self.calls += 1
        return self.fn(*a, **k)
    def __get__(self, obj, t=None):
        return functools.partial(self, obj)
class S:
    @Deco
    def add(self, x, y=1): return self.k + x + y
    k = 10
s = S(); print(s.add(1), s.add(2, y=5), S.__name__)
class Meth:
    def __init__(self, f): self.f = f
    def __get__(self, obj, cls): return self.f.__get__(obj, cls)
class W:
    @Meth
    def hi(self, n): return (self.v, n)
    v = 3
print(W().hi(4))
class ClassProp:
    def __init__(self, f): self.f = f
    def __get__(self, o, owner): return self.f(owner)
class T:
    @ClassProp
    def tag(cls): return cls.__name__.lower()
print(T.tag, T().tag)
class RO:
    def __get__(self, o, t): return 1
    def __set__(self, o, v): raise AttributeError("read only")
class Z: r = RO()
z = Z()
try: z.r = 3
except AttributeError as e: print(e)
print(z.r)
class Typed:
    def __init__(self, t): self.t = t
    def __set_name__(self, owner, name): self.name = "_" + name
    def __get__(self, obj, owner=None):
        if obj is None: return self
        return getattr(obj, self.name, None)
    def __set__(self, obj, v):
        if not isinstance(v, self.t): raise TypeError(f"{self.name} wants {self.t.__name__}")
        setattr(obj, self.name, v)
class P9:
    x = Typed(int)
    s = Typed(str)
    def __init__(self, x, s): self.x = x; self.s = s
p = P9(1, "a"); print(p.x, p.s); p.x = 5; print(p.x, p.__dict__)
try: p.x = "no"
except TypeError as e: print(e)
class Lazy:
    def __init__(self, f): self.f = f
    def __get__(self, o, t=None): return self.f(o)
class Q9:
    @Lazy
    def v(self): return 42
print(Q9().v)
