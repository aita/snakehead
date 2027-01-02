# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Descriptors given to a class by another name of their class, two at once, in an if, by setattr(); what vars() and __getattr__ see of them
import sys
class D:
    def __init__(self, v): self.v = v
    def __set_name__(self, o, n): print("name", n)
    def __get__(self, o, c=None): return self.v
E = D
def t():
    class A:
        a = b = D(1)
        c, d = D(2), D(3)
        if len(sys.argv) < 9: x = D(4)
        else: x = 5
        y = E(6)
        z = a.v
        w = a
    o = A()
    print(o.a, o.b, o.c, o.d, o.x, o.y, o.z, o.w, A.x)
    class B: pass
    setattr(B, "q", D(7))
    print(B().q)
t()
class M:
    a = b = D(1)
    if len(sys.argv) > 9: x = D(4)
    elif a: x = 5
    else: x = D(8)
    z = a.v
    w = a
print(M().a, M().x, M().z, M().w, type(vars(M)["w"]).__name__)
class N(M):
    a = 3
print(N().a, vars(N)["a"])
class F:
    def __get__(self, o, c=None): raise AttributeError("no")
class G:
    x = F()
    def __getattr__(self, n): return "ga " + n
print(G().x)
