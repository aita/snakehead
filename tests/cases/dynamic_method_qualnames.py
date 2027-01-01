# snakehead: mode=python
# The __qualname__ and the text of methods of classes that a function or a class holds, and what a wrong call of one says.
def f():
    class B:
        def g(self):
            def h(): pass
            return h
        @staticmethod
        def s(): pass
        @classmethod
        def c(cls): pass
        def __call__(self, a): pass
    return B
def outer():
    def inner():
        class D:
            def m(self, x): pass
        return D()
    return inner()
class A:
    class In:
        def k(self): pass
    def mk(self):
        class L:
            def q(self): pass
        return L()
B = f(); b = B()
print(b.g.__qualname__, B.g.__qualname__, B.__qualname__, b.g().__qualname__, b.g.__name__)
print(b.s.__qualname__, B.s.__qualname__, B.c.__qualname__, b.c.__qualname__)
print(outer().m.__qualname__, A.In().k.__qualname__, A().mk().q.__qualname__, A.In.k.__qualname__)
for bad in (lambda: b.g(1), lambda: outer().m(), lambda: b(), lambda: A().mk().q(4), lambda: b.g(z=1)):
    try: bad()
    except TypeError as e: print(e)
print(repr(B.g)[:26], repr(b.g)[:36], repr(A.In.k)[:20])
