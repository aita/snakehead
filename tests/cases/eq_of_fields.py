"""== and != where one operand is a field and the other a local or another field."""

from dataclasses import dataclass, field


@dataclass
class Node:
    v: int
    next: "Node | None" = None


@dataclass
class P:
    x: int


@dataclass
class Q(P):
    y: int = 0


class Own:
    def __init__(self, k: int, o: "Own | None" = None) -> None:
        self.k = k
        self.o = o

    def __eq__(self, other: object) -> bool:
        print("eq", self.k)
        return isinstance(other, Own) and other.k == self.k


class Sub(Own):
    def __eq__(self, other: object) -> bool:
        print("sub", self.k)
        return super().__eq__(other)


class L:
    def __init__(self) -> None:
        self.head: Node | None = None
        self.p = P(1)
        self.q: P = Q(1)
        self.qq = Q(1, 2)
        self.op: P | None = P(1)
        self.items = [Node(1), Node(2)]
        self.own: Own | None = Sub(1)
        self.sub = Sub(1)

    def has(self, n: Node) -> str:
        return f"{n == self.head} {self.head != n} {n != self.head} {self.head == None} {None == self.head} {self.head == self.head} {n in self.items} {n not in self.items} {n in [self.head]}"


def go(l: L, b: P, ob: P | None) -> None:
    print(
        l.p == b,
        l.p == l.p,
        b == l.p,
        l.p != ob,
        ob == l.p,
        l.op == b,
        b == l.op,
        l.op == ob,
        l.op == l.p,
        l.p == l.op,
    )
    print(l.q == l.p, l.p == l.q, l.q == l.qq, l.qq == l.q, l.qq == b)
    o = Own(1)
    print(o == l.sub, l.sub == o, l.sub == l.sub, l.sub != o, o != l.sub)


l = L()
n = Node(1, Node(2, Node(1)))
print(l.has(n))
l.head = Node(1, Node(2, Node(1)))
print(l.has(n), l.has(Node(1)))
nn = n.next
assert nn is not None
print(n == nn.next, nn.next == n, nn.next == n.next, n == n.next, n.next != None)
go(l, P(1), None)
go(l, Q(1), P(1))
t = (n, l.p)
print(
    t == (l.head, l.p),
    (l.p, 1) == (P(1), 1),
    [l.p] == [P(1)],
    {"a": l.head} == {"a": n},
)
