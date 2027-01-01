# snakehead: mode=python
"""zip() and map() with strict=True: the ValueError once one is at its end before the others, after the items that all have."""


def attempt(f):
    try:
        return f()
    except (ValueError, TypeError) as e:
        return type(e).__name__, str(e)


def walk(it):
    got = []
    try:
        for x in it:
            got.append(x)
    except ValueError as e:
        got.append(str(e))
    return got


def total(*a):
    return sum(a)


def count(*a):
    return len(a)


def numbers(n):
    for i in range(n):
        yield i
    if n == 3:
        raise ValueError("its own")


class Yes:
    def __bool__(self):
        print("asked")
        return True


for sizes in [(), (2,), (2, 2), (2, 1), (1, 2), (2, 2, 1), (2, 2, 3), (1, 2, 2), (1, 1, 2), (0, 0, 0), (0, 0, 1), (3, 4, 4, 2)]:
    print(sizes, walk(zip(*[range(n) for n in sizes], strict=True)), walk(zip(*[[7] * n for n in sizes])))
    if sizes:
        print("   ", walk(map(total, *[range(n) for n in sizes], strict=True)), walk(map(count, *["ab" * n for n in sizes], strict=False)))
print(walk(zip(numbers(3), [1, 2, 3], strict=True)), walk(zip([1, 2, 3], numbers(3), strict=True)), walk(zip([], numbers(3), strict=True)))
print(walk(zip([1], [2], strict=Yes())), walk(zip([1], [2, 3], strict=0)), dict(zip("ab", (1, 2), strict=True)))
z = zip([1, 2], [3], strict=True)
print(next(z), attempt(lambda: next(z)), attempt(lambda: next(z, "over")))
first = iter([1, 2, 3, 4])
z = zip(first, [10])
print(list(z), list(z), list(first))
for a, b in zip([1, 2], "xy", strict=True):
    print(a, b)
print([a + b for a, b in zip([1, 2], [3, 4], strict=True)], attempt(lambda: [a for a, b in zip([1, 2], [3], strict=True)]))
