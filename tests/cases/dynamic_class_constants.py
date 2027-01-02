# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A number that a class's body alone gives its objects, and the ways another value can hide it.


class Draw(object):
    BITS = 32
    top = (1 << (BITS - 2)) + ((1 << (BITS - 2)) - 1)
    scale = 1.0 / float(top)
    label = "draw"
    big = 1 << 70

    def __init__(self, seed):
        self.start(seed)

    def start(self, seed):
        self.k = seed * 0.5

    def step(self):
        k = self.k - 3
        if k < 0:
            k += self.top
        self.k = k
        return k * self.scale

    def text(self):
        return self.label + str(self.big + 1)


d = Draw(3)
print([round(d.step(), 9) for _ in range(4)], d.text(), type(d.k).__name__)


class Below(object):
    unit = 2

    def twice(self):
        return self.unit * 2


class Under(Below):
    unit = 2.5


class Plain(Below):
    pass


print(Below().twice(), Under().twice(), Plain().twice())


class Own(object):
    rate = 3

    def get(self):
        return self.rate + 1


a = Own()
b = Own()
b.rate = 10
print(a.get(), b.get())
b.rate = -1
print(b.get())


class Counted(object):
    made = 0

    def __init__(self):
        Counted.made += 1

    def count(self):
        return self.made


Counted()
c = Counted()
print(c.count(), Counted().count(), c.count())


class Itself(object):
    turns = 5

    def spend(self):
        self.turns -= 1
        return self.turns


t = Itself()
print(t.spend(), t.spend(), Itself.turns, Itself().spend())


class Given(object):
    mark = 7

    def show(self):
        return self.mark


g = Given()
setattr(g, "mark", "seven")
print(g.show(), Given().show())
