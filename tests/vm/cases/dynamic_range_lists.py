# snakehead: mode=python
# list(range(...)): its values, of any size, and what is too long for a list


def shown(a, b, k):
    if k == 1:
        return list(range(a, b))
    if k == 3:
        return list(range(a, b, 3))
    if k == -1:
        return list(range(a, b, -1))
    return list(range(a, b, -5))


for a, b in ((0, 5), (5, 0), (-3, 3), (3, 3), (2**62 - 2, 2**62 + 2), (-2**62 + 1, -2**62 - 2), (2**62 + 3, 2**62 - 1), (2**63 - 2, 2**63 + 1),
             (2**70, 2**70 + 4), (2**70 + 4, 2**70)):
    for k in (1, 3, -1, -2):
        if abs(b - a) < 20:
            print(a, b, k, shown(a, b, k))


def order():
    seen = []

    def told(n):
        seen.append(n)
        return n

    xs = list(range(told(2), told(6)))
    xs.append(9)
    ys = list(range(len(xs)))
    return seen, xs, ys, [x for x in range(3)], [list(range(n)) for n in range(4)]


print(order())


def up(n):
    return len(list(range(n)))


def down(n):
    xs = list(range(0, -n, -1))
    return len(xs)


for f, name in ((up, "up"), (down, "down")):
    for n in (4, 2**57 + 1, 2**62, 2**63 - 1, 2**63, 2**70):
        try:
            print(name, f(n))
        except (MemoryError, OverflowError) as e:
            print(name, type(e).__name__, e)


def long_steps(a, b):   # (a step past what a small int holds)
    return (list(range(a, b, 4611686018427387904)), list(range(b, a, -4611686018427387904)), list(range(a, b, 9223372036854775807)),
            list(range(b, a, -9223372036854775807)))


print(long_steps(-2**63, 2**63), long_steps(0, 5))
