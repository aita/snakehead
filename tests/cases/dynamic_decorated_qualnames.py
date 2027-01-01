# snakehead: mode=python
"""A decorated function's __name__, __qualname__ and repr() without hints: its own."""


def told(fn):
    def inner(*args):
        print("call", fn.__name__)
        return fn(*args)
    return inner
@told
def area(w, h):
    return w * h
print(area(2, 3), area.__name__)
def outer():
    @told
    def nested(x): return x
    return nested(3), nested.__name__
print(outer())
def plain(fn): return fn
@plain
def same(x): return x
print(same.__name__, same(1), [f.__name__ for f in [area, same]])


def names(fn):
    def inner(*args):
        return fn.__qualname__, fn.__name__, repr(fn).split(" at ")[0]
    return inner
@names
def size(w, h): return w * h
print(size(2, 3))
def around():
    @names
    def nested(x): return x
    return nested(3)
print(around())
class C:
    @staticmethod
    def s(): return 1
def a():
    def b(): return 1
    return b
print(a().__qualname__, a().__name__, names(a())())
