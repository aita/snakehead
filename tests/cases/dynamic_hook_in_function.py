# snakehead: mode=python
# A class of a function below one with an __init_subclass__, which runs each time the function does.
class P:
    seen = []
    def __init_subclass__(cls, tag=0, **k):
        super().__init_subclass__(**k)
        P.seen.append((cls.__name__, tag))
def f(i):
    print("before", len(P.seen))
    class A(P, tag=i * 2):
        def hi(self): return "hi"
    return A().hi()
print(f(1), f(2))
def g(yes):
    if yes: return 0
    class B(P): pass
    class C(B, tag=len(P.seen)): pass
    return C.__name__
print(g(True), g(False), P.seen)
def deco():
    def inner(n):
        class D(P, tag=n): pass
        return D
    return inner
print(deco()(7).__name__, P.seen[-1])
def own():
    class Q:
        def __init_subclass__(cls): print("Q hook", cls.__name__)
    class R(Q): pass
    return R().__class__.__name__
print(own(), own())
class H:
    def m(self, t):
        class E(P, tag=t): pass
        return E
H().m("x"); H().m("y"); print(P.seen[-2:])
