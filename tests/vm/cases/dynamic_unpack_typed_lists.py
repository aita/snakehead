# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list of one type unpacked into names, in a module that has a value of no known type as well


def energy(bodies):
    e = 0.0
    for r, [vx, vy], m in bodies:
        e += m * vx - vy
    return e, r


def swap(xs):
    a, b, c = xs
    xs[0] = 100
    c, a = [a + 1, b + 1]
    return a, b, c


def into(xs, other):
    x = other
    print(x)
    x, y = xs
    return x, y


def errors(xs):
    try:
        a, b = xs
        return a, b
    except ValueError as e:
        return str(e)


loose = range(3)
print(energy([([0.5, 1.0], [2.0, 3.0], 2.0), ([1.5], [4.0, 0.5], 1.0)]), len(loose))
print(swap([1, 2, 3]))
print(into([1, 2], "s"), into([3, 4], None), into([5, 6], [1]))
for ys in ([1, 2], [1], [1, 2, 3], []):
    print(errors(ys))
words = ["p", "q"]
first, second = words
first, first = words
print(first, second)
