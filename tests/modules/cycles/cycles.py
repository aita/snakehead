"""Recursion and raise sets over the call graph (Effects, Callgraph): a cycle across two
modules through an override of an imported method (Deep.visit -> walker.walk ->
Node.visit), an override on no cycle (Shallow.visit), mutual recursion whose raise sets meet
(ping, pong: each may raise what the other raises, in the order found), a method calling
itself (Counter.down), a constructor on a cycle (Chain.__init__), and callers of recursive
functions that are on no cycle themselves (caller, twice)."""
from walker import Bad, Node, countdown, leaf, twice, walk


class Other(Exception):
    pass


class Deep(Node):
    def visit(self, depth: int) -> int:
        return walk(self, depth)


class Shallow(Node):
    def visit(self, depth: int) -> int:
        return leaf(depth)


def ping(n: int) -> int:
    if n == 1:
        raise Other()
    if n <= 0:
        return 0
    return pong(n - 1)


def pong(n: int) -> int:
    if n == 7:
        raise Bad()
    return ping(n - 1) + countdown(n)


def caller(n: int) -> int:
    return ping(n) + twice(n)


class Counter:
    def __init__(self) -> None:
        self.calls = 0

    def down(self, n: int) -> int:
        self.calls += 1
        if n == 0:
            return 0
        return self.down(n - 1) + 1


class Chain:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Chain | None = None
        if n > 0:
            self.next = Chain(n - 1)

    def length(self) -> int:
        nxt = self.next
        return 1 if nxt is None else 1 + nxt.length()


def main() -> None:
    print(walk(Deep(1), 0), walk(Shallow(2), 0), walk(Node(3), 0))
    print(caller(4))
    for n in [1, 8, -1]:
        try:
            print(ping(n), countdown(n))
        except Other:
            print("other", n)
        except Bad:
            print("bad", n)
    c = Counter()
    print(c.down(5), c.calls)
    print(Chain(4).length())


if __name__ == "__main__":
    main()
