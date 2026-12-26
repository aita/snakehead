# SPDX-License-Identifier: MIT
# snakehead: dynamic
# [x] * n in dynamic code, made at once: None, an object shared by all, a count of any type, the errors
class Counter:
    def __init__(self):
        self.n = 0

    def next(self):
        self.n += 1
        return self.n


def table(n):
    rows = [None] * n
    for i in range(n):
        rows[i] = [None] * (i + 1)
        rows[i][0] = i
    return rows


def tries(n):
    try:
        print(len([None] * n))
    except (TypeError, MemoryError, OverflowError) as e:
        print(type(e).__name__, e)


c = Counter()
print(table(4), [None] * c.next(), [c.n] * c.next(), [c] * 0)
xs = [c] * 3
xs[1].n = 9
print([x.n for x in xs], xs[0] is xs[2])
for n in (2, -1, True, "a", 1.5, None, 2**61, 2**70):
    tries(n)
print(["ab"] * 2, [1.5] * 2, [(1, 2)] * 2, 2 * [None])
