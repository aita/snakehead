# snakehead: dynamic
# Attributes given to classes as the program runs: cls.n = v, type(self).n = v, C.n = v and setattr(C, "n", v), each class its own.
class P_0:
    count = 0
    @classmethod
    def inc(cls): cls.count += 1; return cls.count
class A_0(P_0): pass
class B_0(P_0): pass
print(A_0.inc(), A_0.inc(), B_0.inc(), P_0.count, A_0.count, B_0.count, P_0.inc())


class P_1:
    @classmethod
    def setup(cls, v): cls.value = v
class A_1(P_1): pass
class B_1(P_1): pass
A_1.setup(1); B_1.setup(2)
print(A_1.value, B_1.value, hasattr(P_1, "value"))
P_1.setup(3)
class C_1(P_1): pass
print(C_1.value, C_1().value, A_1().value)


class M_2:
    def go(self): type(self).seen = 1; return self.seen
class N_2(M_2): pass
print(N_2().go(), N_2.seen, hasattr(M_2, "seen"))


class Reg_3:
    items = {}
    total = 0
    @classmethod
    def add(cls, k): cls.items[k] = cls.__name__; cls.total += 1; return cls
    def bump(self): self.__class__.total += 10; type(self).last = "b"
class R1_3(Reg_3): pass
class R2_3(Reg_3): total = 100
R1_3.add("a").add("b"); R2_3.add("c")
print(Reg_3.items, Reg_3.total, R1_3.total, R2_3.total, R1_3().total)
R1_3().bump(); R2_3().bump(); print(Reg_3.total, R1_3.total, R2_3.total, R1_3.last, hasattr(Reg_3, "last"), hasattr(Reg_3(), "last"), R1_3().last)
R1_3.total = 7; R1_3.fresh = [1]; print(R1_3.total, R1_3().fresh, hasattr(Reg_3, "fresh"))
o = R1_3(); o.total = "own"; print(o.total, R1_3.total); R1_3.total += 1; print(o.total, R1_3().total)
setattr(R2_3, "last", 5); print(R2_3.last, getattr(R2_3, "nope", None))
def each(cs): return [c.total for c in cs]
print(each([Reg_3, R1_3, R2_3]))


class Model_4:
    fields = None
    @classmethod
    def build(cls):
        cls.fields = [k for k in ("a", "b") if hasattr(cls, k)]
        cls.make = lambda self, x: (type(self).__name__, x)
        return cls
class U_4(Model_4): a = 1
class V_4(Model_4): a = 1; b = 2
print(U_4.build().fields, V_4.build().fields, Model_4.fields, U_4().make(3))


class P_5:
    n = 0
    @classmethod
    def inc(cls): cls.n += 1; return cls.n
print(P_5.inc(), P_5.inc(), P_5.n, P_5().n, P_5().inc())


class P_6:
    n = 0
class A_6(P_6): pass
A_6.n = 5
print(P_6.n, A_6.n, A_6().n, P_6().n); P_6.n = 7; print(A_6.n, P_6.n)


class P_7:
    n = 0
P_7.n += 1; P_7.m = 3; print(P_7.n, P_7.m, P_7().m)
def f(c): c.n = 9
f(P_7); print(P_7.n)


class P_8:
    n = 0
    def __init__(self): P_8.n += 1; type(self).n += 1; self.__class__.n += 1
P_8(); print(P_8.n)


class P_9:
    pass
setattr(P_9, "z", 4); print(P_9.z, P_9().z, getattr(P_9, "z"))


class Plugin_10:
    plugins = []
    def __init_subclass__(cls, name=None, **kw):
        super().__init_subclass__(**kw)
        cls.name = name or cls.__name__.lower()
        Plugin_10.plugins.append(cls)
class A_10(Plugin_10, name="alpha"): pass
class B_10(Plugin_10): x = 1
print([p.name for p in Plugin_10.plugins], A_10.name, B_10().name, len(Plugin_10.plugins))
