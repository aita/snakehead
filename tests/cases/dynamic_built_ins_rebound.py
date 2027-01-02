# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A built-in's name that the module's top gives another value: until then a function that reads it finds the built-in.
import sys
sys.setrecursionlimit(5000)
input = "not read"


def kinds(x):
    return isinstance(x, int), isinstance(x, str), [int(y) for y in "12"], str(x), list("ab"), max(1, 2), float("1.5")


def conv(x):
    return bool(x), dict(a=1), len("abc"), sorted([2, 1]), min([3, 2])


print(kinds(1), conv(0), input)
max = min
int = float
print(kinds(1))
list = tuple
dict = sorted = bool = None
print(list("ab"))
try:
    print(conv(1))
except TypeError as e:
    print(e)
print(len("ab"))
len = sum
print(len([4, 5]))


def total(xs):
    return isinstance(xs, tuple), sum(xs), str(xs)


print(total([1, 2]))
if total([1])[0] is False:
    str = repr
sum = max
tuple = list
print(total([1, 2]), total((1, 2)), str("a"))
