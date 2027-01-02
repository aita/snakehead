# snakehead: mode=python
# A generator method's **kw holds the keywords of its call.


class S:
    def g(self, a, *xs, b=1, **kw):
        yield a, xs, b, kw

    def h(self, **kw):
        kw["z"] = 1
        yield kw

    def where(self, **kw):
        for it in [1, 2, 3]:
            if all(it == v if not callable(v) else v(it) for v in kw.values()):
                yield it

    @staticmethod
    def s(**kw):
        yield kw

    @classmethod
    def c(cls, *a, **kw):
        yield cls.__name__, a, kw


class T(S):
    def g(self, a, *xs, **kw):
        yield a
        yield from super().g(a, *xs, x=1, **kw)


def go(o):
    print(list(o.g(1, 2, 3, b=4, c=5)), list(o.h(q=2)), [*o.g(*[1, 2], **{"b": 3, "u": 4})], list(o.g(1)))


s = S()
print(list(s.g(1, 2, 3, b=4, c=5)), list(s.h(q=1)), list(s.where(p=2)), list(s.where(p=lambda x: x > 1, q=lambda x: x < 3)))
go(s)
go(T())
print(list(S.s(w=1)), list(S.c(1, w=2)), list(T.c(k=3)), next(s.where(p=9), "none"))
