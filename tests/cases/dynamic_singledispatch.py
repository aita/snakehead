# snakehead: mode=python
# functools.singledispatch: register(cls), register on a def with a hint, dispatch by the nearest class.
import functools
from functools import singledispatch
@singledispatch
def show(x, sep=","):
    "generic"
    return f"obj {x}"
@show.register(int)
def _(x, sep=","): return f"int {x}"
@show.register
def _(x: str, sep=","): return f"str {x!r}"
@show.register(list)
@show.register(tuple)
def show_seq(x, sep=","): return "seq " + sep.join(show(i) for i in x)
class A: pass
class B(A): pass
class C(B): pass
@show.register(A)
def _(x, sep=","): return "A"
print(show(1), show(True), show("a"), show([1, (2.5, "b")], sep=";"), show(None), show(B()))
@show.register(C)
def _(x, sep=","): return "C"
print(show(B()), show(C()), show.dispatch(bool) is show.dispatch(int), len(show.registry), show.__name__, show_seq([1]))
show.register(type(None), lambda x, sep=",": "none")
print(show(None))
try: show()
except TypeError as e: print(e)
try: show.register(3)
except TypeError as e: print(e)
@functools.singledispatch
def area(s): raise NotImplementedError(type(s).__name__)
class Sq:
    def __init__(self, a): self.a = a
@area.register
def _(s: Sq): return s.a ** 2
print(area(Sq(3)))
try: area(1.5)
except NotImplementedError as e: print("no", e)
