# SPDX-License-Identifier: MIT
"""A list, a dict of a field, of a module or of a closure that is replaced, and collected, while a loop goes over it."""

from collections.abc import Iterator


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


def churn() -> None:
    keep = []
    for i in range(3000):
        keep.append([Node(i), Node(i + 1)])
        if len(keep) > 50:
            keep = []


class Base:
    def __init__(self) -> None:
        self.data = [Node(i) for i in range(40)]
        self.table = {str(i): Node(i) for i in range(40)}
        self.pairs = [(Node(i), str(i) * 20) for i in range(40)]
        self.names = [str(i) * 30 for i in range(40)]


class Holder(Base):
    def drop(self) -> None:
        self.data = []
        self.table = {}
        self.pairs = []
        self.names = []
        churn()

    def walk(self) -> int:
        t = 0
        for c in self.data:
            if c.v == 0:
                self.drop()
            t += c.v
        return t

    def walk_index(self) -> int:
        t = 0
        for i, c in enumerate(self.data):
            if i == 0:
                self.drop()
            t += c.v + i
        return t

    def walk_table(self) -> int:
        t = 0
        for k, c in self.table.items():
            if t == 0:
                t = 1
                self.give()
            t += c.v + len(k)
        return t

    def give(self) -> None:
        self.table = dict(self.table)
        churn()

    def walk_pairs(self) -> int:
        t = 0
        for c, n in self.pairs:
            if t == 0:
                self.drop()
            t += c.v + len(n)
        return t

    def walk_names(self) -> str:
        s = ""
        for n in self.names:
            if s == "":
                self.drop()
            s += n[0]
        return s

    def walk_local(self) -> int:
        xs = self.data
        t = 0
        for c in xs:
            if c.v == 0:
                self.drop()
            t += c.v
        return t

    def first(self) -> int:
        c = self.data[0]
        self.drop()
        return c.v

    def built(self) -> list[int]:
        return [self.seen(c) for c in self.data]

    def seen(self, c: Node) -> int:
        if c.v == 0:
            self.drop()
        return c.v

    def zipped(self) -> int:
        t = 0
        for c, n in zip(self.data, self.names):
            if t == 0:
                self.drop()
            t += c.v + len(n)
        return t

    def each(self) -> Iterator[int]:
        for c in self.data:
            if c.v == 0:
                self.drop()
            yield c.v

    def given(self) -> int:
        return total(self.data, self)


def total(xs: list[Node], h: Holder) -> int:
    t = 0
    for c in xs:
        if c.v == 0:
            h.drop()
        t += c.v
    return t


held = [Node(i) for i in range(40)]


def drop_held() -> None:
    global held
    held = []
    churn()


def walk_global() -> int:
    t = 0
    for c in held:
        if c.v == 0:
            drop_held()
        t += c.v
    return t


def walk_closure() -> int:
    xs = [Node(i) for i in range(40)]

    def drop() -> None:
        nonlocal xs
        xs = []
        churn()

    t = 0
    for c in xs:
        if c.v == 0:
            drop()
        t += c.v
    return t


def main() -> None:
    print(Holder().walk(), Holder().walk_index(), Holder().walk_table(), Holder().walk_pairs())
    print(Holder().walk_names(), Holder().walk_local(), Holder().first(), Holder().built())
    print(Holder().zipped(), Holder().given(), walk_global(), walk_closure(), sum(Holder().each()))


main()
