# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The types of the built-in iterators, by name; iter() of a class and a sentinel."""


def f(x):
    return x


for x in [enumerate("a"), zip("a"), map(str, []), filter(None, []), iter(int, 0), enumerate(f("a")), map(f, f([1])), (i for i in "a")]:
    print(type(x), type(x).__name__, repr(x).split(" at ")[0].split(" <")[0], iter(x) is x)
print(repr(object())[:15], next(iter(list, None)), next(iter([1, 2].pop, 2), "over"))
x = f(range(3))
print(type(reversed(x)), type(iter(x)), list(reversed(x)))
for r in [range(0), range(5), range(1, 10, 3), range(10, 0, -4), range(3, 3, -1), range(-5, 2)]:
    r = f(r)
    print(list(reversed(r)), next(reversed(r), None))
print(next(reversed(f(range(10**12)))))
