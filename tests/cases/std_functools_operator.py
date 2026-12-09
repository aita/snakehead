"""functools.reduce, operator and string from snakehead's standard modules (stdlib/), against
CPython's."""

import operator
import string
from functools import reduce
from itertools import accumulate


def main() -> None:
    xs = [3, 1, 4, 1, 5, 9, 2, 6]
    print(reduce(operator.add, xs), reduce(operator.mul, xs, 1), reduce(lambda a, b: a if a > b else b, xs))
    print(reduce(operator.add, ["a", "b", "c"]), reduce(operator.sub, [10.0, 0.5], 1.0), reduce(operator.add, [7]))
    empty: list[int] = []
    print(reduce(operator.add, empty, 0))
    print([x for x in accumulate(xs, operator.mul)])
    print(operator.lt(1, 2), operator.le("b", "a"), operator.eq(2.0, 2.0), operator.ne((1, "a"), (1, "b")))
    print(operator.ge(3, 3), operator.gt(-1.5, -2.5))
    print(operator.add(2, 3), operator.add(0.5, 0.25), operator.add("x", "y"), operator.sub(7, 10), operator.mul(2.5, 4.0))
    print(operator.truediv(7, 2), operator.truediv(1.0, 4.0), operator.floordiv(-7, 2), operator.mod(-7, 3), operator.mod(7.5, -2.0))
    print(operator.neg(5), operator.neg(-0.0), operator.and_(12, 10), operator.or_(12, 10), operator.xor(12, 10))
    # & | ^ of two bools is a bool
    print(operator.and_(True, False), operator.or_(True, False), operator.xor(True, True), operator.xor(False, True))
    print(operator.and_(1, 3), operator.or_(2, 8), operator.xor(5, 3))
    # a constrained type parameter given a bool and an int (or an int and a float) takes their join
    print(operator.and_(True, 1), operator.and_(1, True), operator.or_(False, 2), operator.xor(True, 3))
    print(reduce(operator.and_, [True, False]), reduce(operator.or_, [True, False]), reduce(operator.xor, [True, True, True]))
    print(operator.add(1, 2.0), operator.add(2.5, 1), operator.add(1, 2), operator.add(True, 2.5))
    b = True
    c = False
    b &= c
    c |= True
    c ^= True
    print(b, c)
    print(True & False, True | False, True ^ True, [x & y for x in (True, False) for y in (True, False)])
    print(operator.invert(5), operator.lshift(1, 10), operator.rshift(-1024, 3), operator.index(42))
    print(string.ascii_letters, string.digits, string.hexdigits, string.octdigits)
    print(repr(string.whitespace), string.punctuation, len(string.printable))
    print(string.ascii_lowercase.upper() == string.ascii_uppercase)
    print(operator.pos(-3), operator.pos(2.5), operator.pos(-0.0), operator.abs(-3), operator.abs(0), operator.abs(-0.0), operator.abs(-2.5))
    print(operator.abs(0.0), operator.abs(1.0 - 1.0), operator.abs(-0.0) + 0.0)  # 0.0, never -0.0
    print(operator.contains([1, 2], 2), operator.contains(["a"], "b"), operator.contains([(1, "a")], (1, "a")))
    print(operator.countOf([1, 2, 1], 1), operator.countOf(["x"], "y"), operator.countOf([0.0, -0.0], 0.0))
    print(operator.indexOf([1, 2, 2], 2), operator.indexOf(["a", "b"], "a"), operator.getitem([1, 2, 3], -1), operator.getitem(["a"], 0))
    stored = [10, 20, 30]
    operator.setitem(stored, 0, 5)
    operator.setitem(stored, -1, 7)
    print(stored)
    operator.delitem(stored, 1)
    print(stored)
    operator.setitem(stored, 0, stored[1])
    print(stored)
    print(string.capwords("hello  world  "), string.capwords("a-b--c", "-"), string.capwords(" mIxed\tcase\n"), repr(string.capwords("")))


if __name__ == "__main__":
    main()
