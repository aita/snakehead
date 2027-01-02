# snakehead: mode=python
def t():
    class MyEG(ExceptionGroup): pass
    e = MyEG("a", [ValueError()])
    print(type(e) is MyEG, repr(e))
t()
def u():
    class MyE(Exception): pass
    print(repr(MyE("a")))
u()
import collections
print(isinstance([], collections.abc.Sequence))
def tr():
    VE = ValueError
    def f(x): return x
    for C, v in [(VE, [VE(1), VE(2)])]: print(C, v)
tr()
def w(x):
    class M(Exception): pass
    y = M(x)
    print(x + 2j, (-8.0) ** x)
w(0.5)
