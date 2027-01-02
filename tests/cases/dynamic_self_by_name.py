# snakehead: mode=python
"""A keyword argument named self or cls: the method has its own already, unless it takes it by position alone."""


class A:
    def func(self, **kw):
        return kw

    def two(self, a, **kw):
        return a, kw

    @classmethod
    def made(cls, **kw):
        return kw

    @staticmethod
    def free(**kw):
        return kw

    def only(self, /, **kw):
        return kw

    def __call__(self, **kw):
        return kw


class B:
    def __init__(self, **kw):
        self.kw = kw


class C:
    def __init__(self, /, **kw):
        self.kw = kw


def plain(**kw):
    return kw


def says(f, **kw):
    try:
        print(f(**kw))
    except TypeError as e:
        print("TypeError:", e)


says(B, self=1)
a = A()
f = a.func
for g in [f, a.two, a.made, A.made, a.free, a.only, a, plain]:
    says(g, self=23)
    says(g, cls=1)
    says(g, a=1, self=2)
    says(g, a=1, kw=3)
print(C(self=1, cls=2).kw, B(kw=1).kw, a.func(kw=2))
for call in [lambda: f(self=23), lambda: a.func(self=23), lambda: a(self=1)]:
    try:
        print(call())
    except TypeError as e:
        print(e)
