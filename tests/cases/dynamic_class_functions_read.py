# SPDX-License-Identifier: MIT
# snakehead: mode=python
# self.p of a function that the class body alone binds is bound to the object, however it is read; a constant is not.
def function(self, x=1): return "function", type(self).__name__, x
class Desc:
    def __get__(self, o, t): return "got"
class Plain:
    def __init__(self): self.v = 3
class A:
    p = function
    n = lambda self: "lam"
    k = 5
    f = 2.5
    s = "text"
    xs = [1, 2]
    c = Plain
    o = Plain()
    b = len
    def go(self):
        v = self.p; w = self.n
        return v(), w(), self.k + 1, self.f * 2, self.s + "!", self.xs, self.c().v, self.o.v, self.b([1])
class B(A): pass
print(A().go(), B().go())
print(A().p(4), callable(A().p))
