import across as api
from functools import partial
def f(*a, **k):
    return a, k
class C:
    def m(self, a, b=0):
        return a, b
d = {"a": 1, "b": "x"}
api.keep(d)
print(f(**d), f(1, **d), f(*[1, 2], **d))
print(C().m(**d))
print(partial(f, **d)(5), partial(f, 1, **d)(z=1))
own = {}
own.update(**d)
print(own)
print("{a} {b}".format(**d))
print(dict(**d), dict(d, c=1), {**d, "z": 1}, d | {"q": 1}, {"q": 1} | d)
def kw(**k):
    api.keep(k)
    return f(**k)
print(kw(a=1, b=2))
