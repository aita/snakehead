"""What the shadow stack's pass passes over (docs/memory.md, "The shadow stack"): functions in which
no collection can run, which have no frame and no safe point, called while their callers hold objects
nothing else does; loops whose safe point stands at a block of steps, or in the branch that
allocates; and what must not be passed over: an override, an argument of `raise`, an
__init__ that allocates. tests/corpus_test.py --stress collects at every safe point."""
from __future__ import annotations


class Node:
    def __init__(self, tag: int, next_: Node | None) -> None:
        self.tag = tag
        self.next = next_


class Bag:
    """An __init__ in which a collection may run."""

    def __init__(self, n: int) -> None:
        self.items = [Node(i, None) for i in range(n)]
        self.label = "bag " + str(n)


class Counter:
    def __init__(self) -> None:
        self.n = 1

    def bump(self, by: int) -> int:
        self.n = (self.n * 31 + by) % 1000003
        return self.n


class Loud(Counter):
    """The override allocates, so a call through the base may collect."""

    def bump(self, by: int) -> int:
        junk = [Node(i, None) for i in range(by % 7 + 1)]
        return len(junk) + len(self.name(by))

    def name(self, by: int) -> str:
        return "loud" + str(by)


class TooMany(Exception):
    def __init__(self, text: str, node: Node) -> None:
        super().__init__(text)
        self.node = node


def total(node: Node | None) -> int:
    if node is None:
        return 0
    if node.next is None:
        return node.tag
    return node.tag + total(node.next)


def length(head: Node) -> int:
    n = 1
    while head.next is not None:
        head = head.next
        n += head.tag
    return n


def describe(node: Node) -> str:
    return ", ".join([str(node.tag), str(total(node)), "x" * 20])


def check(node: Node, limit: int) -> int:
    """Allocates nothing but where it raises."""
    if node.tag > limit:
        raise TooMany(describe(node), Node(node.tag, Node(1, None)))
    return node.tag


def through_base(c: Counter, k: int) -> int:
    held = Node(k, Node(k + 1, None))      # held by this frame alone, across the call
    got = c.bump(k)
    return got + total(held)


def chain(n: int) -> Node:
    """One object a step, held by the local alone, over several blocks of steps."""
    head = Node(0, None)
    for i in range(n):
        head = Node(i % 10, head)
    return head


def in_a_branch(nodes: list[Node]) -> list[Node]:
    kept: list[Node] = []
    for n in nodes:
        twin = n.next
        if n.tag % 3 == 0:
            kept.append(Node(n.tag * 2, twin))
            if twin is None:
                kept.append(Node(-1, n))
        elif n.tag % 3 == 1:
            continue
    return kept


def grids(w: int, h: int) -> int:
    rows = [[Node(x * y, None) for x in range(w)] for y in range(h)]
    t = 0
    for row in rows:
        for x in range(w):
            other = Node(row[x].tag, row[x - 1])
            row[x] = other
            t += total(other.next)
    return t % 1000003


def big_locals(c: Counter, n: int) -> int:
    """Ints past 64 bits, which are objects, held across calls that may collect."""
    a = 3**50 + n
    b = a * a
    for i in range(5):
        b = b - c.bump(i) + a
    return b % (a - 1) + a


def replaced(c: Counter, n: int) -> int:
    """A local assigned a new big int again and again, each held across a call that may collect."""
    t = 0
    v = 3**60
    for i in range(1, n):
        v = 7**40 * i
        t += c.bump(i)
        t += v % 1000003
        v = v - t
        t += c.bump(i)
        t += v % 999983
    return t


def main() -> None:
    counters: list[Counter] = [Counter(), Loud(), Counter()]
    print([through_base(c, k) for k in range(12) for c in counters])
    nodes = [Node(i, Node(i * i, None) if i % 2 else None) for i in range(40)]
    try:
        print(sum(check(n, 30) for n in nodes))
    except TooMany as e:
        print(e, e.node.tag, total(e.node))
    print(length(chain(10000)))
    kept = in_a_branch(nodes)
    print([(k.tag, total(k)) for k in kept])
    print(grids(20, 15))
    bags = [Bag(k) for k in range(6)]
    print([(b.label, sum(n.tag for n in b.items)) for b in bags])
    print([big_locals(c, k) for k, c in enumerate(counters)])
    print([replaced(c, 30) for c in counters])


if __name__ == "__main__":
    main()
