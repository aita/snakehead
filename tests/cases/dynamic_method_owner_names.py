# snakehead: mode=python
# C.m of a method that a class above C has: the function of that class.
class A:
    def g(self): pass
    @staticmethod
    def s(): pass
    @classmethod
    def c(cls): pass
class B(A):
    def g(self): pass
class C(B): pass
print(A.g.__qualname__, B.g.__qualname__, C.g.__qualname__, C.s.__qualname__, C.c.__qualname__, C.g.__name__)
print(repr(A.g)[:18], repr(C.g)[:18])
