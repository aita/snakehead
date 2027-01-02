"""Base.__init__(self, *args, **kw) in dynamic code: the arguments are bound to the typed base's parameters when it runs."""
# snakehead: mode=python
from base_kw import B


class C(B):
    def __init__(self, **kw):
        B.__init__(self, **kw)
        self.kw = kw


class D(C):
    def __init__(self, *args, **kw):
        if args:
            C.__init__(self, n=args[0], **kw)
        else:
            C.__init__(self, **kw)
        self.args = args


class E(object):
    def __init__(self, a, b=2, *rest, c=3):
        self.all = (a, b, rest, c)


class F(E):
    def __init__(self, *args, **kw):
        E.__init__(self, *args, **kw)


c = C(flag=False)
print(c.flag, c.n, c.kw, C().flag, C(n=5).n)
print(D(7, flag=False).n, D().args, D(1).kw)
print(F(1).all, F(1, 5, 6, 7, c=8).all)
for f in (lambda: C(zz=1), lambda: F(), lambda: F(1, a=2), lambda: D(1, n=2)):
    try:
        f()
    except TypeError as e:
        print(e)


class S(E):
    def __init__(self, **kw):
        super().__init__(1, b=4, **kw)

    def both(self, **kw):
        return self.named(n=1, **kw)

    def named(self, n=0, **kw):
        return n, kw


print(S(c=5).all, S().both(q=2))
try:
    S(b=6)
except TypeError as e:
    print(e)
