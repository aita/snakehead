# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The types of the built-in iterators, by name; iter() of a class and a sentinel."""


def f(x):
    return x


for x in [enumerate("a"), zip("a"), map(str, []), filter(None, []), iter(int, 0), enumerate(f("a")), map(f, f([1])), (i for i in "a")]:
    print(type(x), type(x).__name__, repr(x).split(" at ")[0].split(" <")[0], iter(x) is x)
print(repr(object())[:15], next(iter(list, None)), next(iter([1, 2].pop, 2), "over"))
