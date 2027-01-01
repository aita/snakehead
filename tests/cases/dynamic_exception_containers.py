# snakehead: mode=python
class X(Exception):
    pass


def f(v):
    e = ValueError(KeyError(v))
    print(repr(e), str(e), e)
    e = ValueError(KeyError(v), v)
    print(repr(e), str(e), e)
    e = X(v)
    print(repr(e), str(e), e)


f([1, "a"])
f({"a": 1})
f({1: 2.5})
f({1})
f((1, 2))
f(None)
f(3)
