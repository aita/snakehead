"""An attribute whose class value is None (or another type of a union), given to objects: tests of
it narrow, and a read after a call that changed it is checked."""


class Node:
    next: "Node | None" = None
    tag: int | str = 0
    items: list[int] = []
    ready = False

    def __init__(self, v: int) -> None:
        self.v = v
        if v > 5:
            self.ready = True

    def link(self, n: "Node") -> None:
        self.next = n
        print(self.next.v)

    def drop(self) -> None:
        self.next = None
        self.tag = "dropped"

    def total(self) -> int:
        if self.next is not None:
            return self.v + self.next.total()
        return self.v

    def bad(self) -> str:
        if self.next is not None:
            self.drop()
            try:
                return str(self.next.v)
            except AttributeError as e:
                return str(e)
        return "none"

    def tagged(self) -> int:
        if isinstance(self.tag, int):
            self.drop()
            try:
                return self.tag + 1
            except TypeError:
                return -1
        return 0

    def add(self, x: int) -> None:
        self.items = self.items + [x]


class Sub(Node):
    ready = True


a, b = Node(1), Node(9)
a.link(b)
print(a.total(), b.total(), a.ready, b.ready, Sub(1).ready, Node.ready)
print(a.bad(), a.bad())
print(a.tag, b.tag, b.tagged(), b.tag)
a.add(3)
a.add(4)
Node.items.append(100)
print(a.items, b.items, Node.items)
a.items.append(5)
print(a.items, Sub(2).items)
n: Node | None = a
while n is not None:
    print(n.v)
    n = n.next
if a.next is None:
    a.next = Sub(3)
    print(a.next.v, a.total())
nodes = [Node(i) for i in range(4)]
for x, y in zip(nodes, nodes[1:]):
    x.next = y
print(nodes[0].total())


class Temp:
    unit = "C"
    value = 1.5

    def __str__(self) -> str:
        return f"{self.value}{self.unit}"


t = Temp()
t.value += 1.0
t.unit = "F"
u = Temp()
print(t, u, t.unit == u.unit)
