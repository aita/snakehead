# snakehead: mode=python
# print(*xs), beside other values, with sep=, end= and file=.
xs = [1, 2, 3]
print(*xs)
print("a", *xs)
print(*xs, "b", sep=",")
print("a", *xs, *(4, 5), 6, sep="-", end="!\n")
print(*map(str, xs), *"xy")
print(*[], "z")


def f(p, q): print(p, *q); print(*p, *q, sep="|")
f([1], [2]); f("ab", (3,))
import sys
print("e", *[1, 2], file=sys.stderr)


import io
b = io.StringIO(); xs = [1, 2]
print("a", *xs, file=b); print(*xs, sep=":", file=b); print(repr(b.getvalue()))
