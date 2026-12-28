# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Numbers that a class's body computes of constants alone, read by self: the values that CPython computes, and what is none."""


class Numbers(object):
    bits = 32
    one = 1
    top = (one << (bits - 2)) + ((one << (bits - 2)) - one)
    scale = 1.0 / float(top)
    third = one / 3
    down = -7 // 2
    rest = -7 % 5
    halves = -7.5 // 2
    left = -7.5 % 2
    zero = -0.0
    minus = -bits
    huge = one << 80
    lowest = -(1 << 63)
    power = 2 ** 10
    root = 2 ** 0.5
    tiny = 5e-324
    big = 1e308 * 10
    exact = 0.1 + 0.2
    whole = float(3)
    long = float((1 << 53) + 1)
    mixed = 3 + 0.5
    flag = True
    flagged = flag + 1

    def all(self):
        return [self.bits, self.top, self.scale, self.third, self.down, self.rest, self.halves, self.left, self.zero, self.minus, self.huge,
                self.lowest, self.power, self.root, self.tiny, self.big, self.exact, self.whole, self.long, self.mixed, self.flag, self.flagged]

    def used(self, k):
        if k < 0:
            k += self.top
        return k * self.scale, self.zero * 1, self.minus // 3, self.huge % 7, self.lowest - 1, self.whole


n = Numbers()
print([repr(v) for v in n.all()])
print(n.used(-5), n.used(5), n.used(0.25))


class Made(object):
    count = 0
    count2 = len("abc")
    names = [1, 2]
    first = names[0]

    def read(self):
        return self.count, self.count2, self.first, self.count2 + 0.5


class Twice(object):
    rate = 2
    rate = rate + 1

    def read(self):
        return self.rate


class Stored(object):
    limit = 10
    half = limit / 2

    def read(self):
        return self.limit, self.half


print(Made().read(), Twice().read(), Stored().read())
Stored.limit = 20
print(Stored().read())
