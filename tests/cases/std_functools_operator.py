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
    print(operator.invert(5), operator.lshift(1, 10), operator.rshift(-1024, 3), operator.index(42))
    print(string.ascii_letters, string.digits, string.hexdigits, string.octdigits)
    print(repr(string.whitespace), string.punctuation, len(string.printable))
    print(string.ascii_lowercase.upper() == string.ascii_uppercase)


if __name__ == "__main__":
    main()
