# snakehead: dynamic
# operator and functools.reduce in dynamic code: functions of any values, and values themselves.
import functools
import functools as ft
import operator
from functools import reduce
from operator import itemgetter, add


class V:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return V(self.x + o.x)

    def __iadd__(self, o):
        self.x += o.x
        return self

    def __abs__(self):
        return V(-self.x if self.x < 0 else self.x)

    def __repr__(self):
        return f"V({self.x})"

    def times(self, n):
        return V(self.x * n)


ops = {"+": operator.add, "-": operator.sub, "*": operator.mul, "/": operator.truediv, "**": operator.pow}
for k, f in ops.items():
    print(k, f(7, 2), f(7.5, 2))
v = V(-3)
w = operator.iadd(v, V(1))
print(w is v, abs(v), operator.abs(v), operator.abs(-4), operator.abs(-0.5), operator.add(v, v))
xs = [[3, 1], [1, 2], [2, 0]]
print(sorted(xs, key=itemgetter(1)), sorted(xs, key=itemgetter(0, 1)), itemgetter("a")({"a": 5}))
print(operator.attrgetter("x")(v), operator.attrgetter("x", "x")(v), operator.methodcaller("times", 3)(v))
print(operator.methodcaller("upper")("abc"), operator.contains("abc", "b"), operator.countOf([1, 1.0, 2], 1))
print(operator.concat([1], [2]), operator.not_([]), operator.truth("x"), operator.is_(v, w), operator.eq({1: 2}, {1: 2}))
d = {}
operator.setitem(d, (1, 2), "q")
print(d, operator.getitem(d, (1, 2)))
operator.delitem(d, (1, 2))
print(d, operator.iconcat([1], (2, 3)), operator.xor({1, 2}, {2, 3}), operator.or_({1: 2}, {3: 4}), operator.invert(5))
for g in (lambda: operator.add(1, "a"), lambda: operator.getitem([1], 4), lambda: operator.concat(1, 2),
          lambda: operator.indexOf([1], 3), lambda: operator.attrgetter(3), lambda: operator.neg("a")):
    try:
        print(g())
    except (TypeError, IndexError, ValueError) as e:
        print(type(e).__name__, e)
print(operator.abs(True), operator.abs(0.0), operator.abs(-0.0), operator.abs(float("nan")), operator.index(True), operator.index(7))


def fold(f, xs, *start):
    return functools.reduce(f, xs, *start)


def local(xs):
    import functools as fn
    from operator import mul as m
    return fn.reduce(m, xs)


print(fold(add, [1, 2, 3]), fold(operator.mul, [2, 3], 10), fold(add, [[1], [2]]), fold(add, "abc", "z"), local([2, 3, 4]))
r = functools.reduce
print(ft.reduce(max, [3, 9, 2]), reduce(lambda a, b: a + b, (1.5, 2)), ft.reduce(operator.or_, [{1}, {2}]), [reduce, r][0] is r)
for h in (lambda: reduce(add, []), lambda: reduce(add, [1], 2, 3), lambda: reduce(add, 5)):
    try:
        print(h())
    except TypeError as e:
        print(e)
total: int = functools.reduce(operator.add, [1, 2, 3])
print(total + 1, reduce(add, [], None))


print(reduce(min, [4, 2, 8]), [f([5, 1, 3]) for f in (max, min, sum, len)], sorted([[1, 2], [3]], key=max), reduce(max, ["a", "c"], "b"))
