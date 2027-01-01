# SPDX-License-Identifier: MIT
# snakehead: mode=python
# loop_over_replaced without its hints
from collections.abc import Iterator

class Node:

    def __init__(self, v):
        self.v = v

def churn():
    keep = []
    for i in range(3000):
        keep.append([Node(i), Node(i + 1)])
        if len(keep) > 50:
            keep = []

class Base:

    def __init__(self):
        self.data = [Node(i) for i in range(40)]
        self.table = {str(i): Node(i) for i in range(40)}
        self.pairs = [(Node(i), str(i) * 20) for i in range(40)]
        self.names = [str(i) * 30 for i in range(40)]
        self.fixed = tuple([Node(i) for i in range(40)])
        self.one = ([Node(i) for i in range(40)], 1)

class Holder(Base):

    def drop(self):
        self.data = []
        self.table = {}
        self.pairs = []
        self.names = []
        self.fixed = ()
        self.one = ([], 0)
        churn()

    def walk(self):
        t = 0
        for c in self.data:
            if c.v == 0:
                self.drop()
            t += c.v
        return t

    def walk_index(self):
        t = 0
        for i, c in enumerate(self.data):
            if i == 0:
                self.drop()
            t += c.v + i
        return t

    def walk_table(self):
        t = 0
        for k, c in self.table.items():
            if t == 0:
                t = 1
                self.give()
            t += c.v + len(k)
        return t

    def give(self):
        self.table = dict(self.table)
        churn()

    def walk_pairs(self):
        t = 0
        for c, n in self.pairs:
            if t == 0:
                self.drop()
            t += c.v + len(n)
        return t

    def walk_names(self):
        s = ''
        for n in self.names:
            if s == '':
                self.drop()
            s += n[0]
        return s

    def walk_local(self):
        xs = self.data
        t = 0
        for c in xs:
            if c.v == 0:
                self.drop()
            t += c.v
        return t

    def first(self):
        c = self.data[0]
        self.drop()
        return c.v

    def built(self):
        return [self.seen(c) for c in self.data]

    def built_dict(self):
        return {self.seen(c): c.v * 2 for c in self.data}

    def built_set(self):
        return len({self.seen(c) for c in self.data})

    def built_if(self):
        return [c.v for c in self.data if self.seen(c) % 2 == 0]

    def summed(self):
        return sum((self.seen(c) for c in self.data))

    def all_any(self):
        return (all((self.seen(c) >= 0 for c in self.data)), any((self.seen(c) > 50 for c in self.fixed)))

    def most(self):
        return max((self.seen(c) for c in self.fixed))

    def joined(self):
        return ','.join((str(self.seen(c)) for c in self.data))

    def walk_fixed(self):
        t = 0
        for c in self.fixed:
            t += self.seen(c) + c.v
        return t

    def walk_inner(self):
        t = 0
        for c in self.one[0]:
            t += self.seen(c) + c.v
        return t

    def walk_reversed(self):
        t = 0
        for c in reversed(self.data):
            if c.v == 39:
                self.drop()
            t += c.v
        return t

    def walk_other(self, other):
        t = 0
        for c in other.data:
            if c.v == 0:
                other.drop()
            t += c.v
        return t

    def walk_twice(self):
        t = 0
        for c in self.data:
            for d in self.fixed:
                if c.v == 0 and d.v == 0:
                    self.drop()
                t += c.v * d.v
        return t

    def seen(self, c):
        if c.v == 0:
            self.drop()
        return c.v

    def zipped(self):
        t = 0
        for c, n in zip(self.data, self.names):
            if t == 0:
                self.drop()
            t += c.v + len(n)
        return t

    def each(self):
        for c in self.data:
            if c.v == 0:
                self.drop()
            yield c.v

    def given(self):
        return total(self.data, self)

def total(xs, h):
    t = 0
    for c in xs:
        if c.v == 0:
            h.drop()
        t += c.v
    return t
held = [Node(i) for i in range(40)]

def drop_held():
    global held
    held = []
    churn()

def walk_global():
    t = 0
    for c in held:
        if c.v == 0:
            drop_held()
        t += c.v
    return t

def walk_closure():
    xs = [Node(i) for i in range(40)]

    def drop():
        nonlocal xs
        xs = []
        churn()
    t = 0
    for c in xs:
        if c.v == 0:
            drop()
        t += c.v
    return t

def main():
    print(Holder().walk(), Holder().walk_index(), Holder().walk_table(), Holder().walk_pairs())
    print(Holder().walk_names(), Holder().walk_local(), Holder().first(), Holder().built())
    print(Holder().zipped(), Holder().given(), walk_global(), walk_closure(), sum(Holder().each()))
    print(Holder().built_dict(), Holder().built_set(), Holder().built_if(), Holder().summed(), Holder().all_any(), Holder().most())
    print(Holder().joined(), Holder().walk_fixed(), Holder().walk_inner(), Holder().walk_reversed(), Holder().walk_other(Holder()))
    print(Holder().walk_twice())
main()
