# snakehead: mode=python
# expect: setting 'b' of the class 'Q' over a cached_property is not supported in dynamic code yet
# expect-line: 34
"""What a class cannot be given as the program runs is an error there, not another result than CPython's."""
from functools import cached_property


class S:
    __slots__ = ("a",)
class T(S): pass
class P:
    @cached_property
    def b(self): return 2
class Q(P): pass


def slot():
    S.a = 4
def slot_above():
    T.a = 5
def special():
    P.__repr__ = lambda self: "x"


for f in (slot, slot_above, special):
    try:
        f()
    except TypeError as e:
        print(e)
    else:
        raise SystemExit("given")
t = T()
t.a = 3
Q.b = t.a + Q().b
