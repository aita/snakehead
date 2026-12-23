# SPDX-License-Identifier: MIT
"""A graph of objects that is linked again and again (tests/model_test.py): fields, lists, dicts,
Optionals, closures, suspended generators and caught exceptions hold the only reference to
others, among much garbage, so that marks run while the graph changes."""

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field

from rng import Rng, steps


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.big = 2**64 + n
        self.name = f"node {n} é"
        self.left: Node | None = None
        self.right: Node | None = None
        self.kids: list[Node] = []
        self.by_name: dict[str, Node] = {}
        self.call: Callable[[int], int] | None = None
        self.pair: tuple[str, int] = (self.name, self.big)
        self.what: int | str | None = None

    def total(self, depth: int) -> int:
        t = self.n + self.big % 1000 + len(self.name) + len(self.pair[0]) + self.pair[1] % 7
        if self.what is not None:
            t += len(str(self.what))
        if depth > 0:
            if self.left is not None:
                t += self.left.total(depth - 1)
            if self.right is not None:
                t += 3 * self.right.total(depth - 1)
            for k in self.kids:
                t += k.total(depth - 1)
            for name, k in self.by_name.items():
                t += len(name) + k.total(depth - 1)
        return t % 1000003


class Child(Node):
    def __init__(self, n: int, seen: list[str]) -> None:
        super().__init__(n)
        self.seen = seen

    def total(self, depth: int) -> int:
        return (super().total(depth) + len("".join(self.seen))) % 1000003


class Lost(Exception):
    def __init__(self, node: Node) -> None:
        super().__init__(node.name)
        self.node = node


@dataclass
class Shelf:
    label: str
    nodes: list[Node] = field(default_factory=list)
    extra: Node | None = None


def walk(start: Node, r: Rng) -> Iterator[Node]:
    """Suspended with what it holds in its own locals."""
    here: Node | None = start
    path: list[Node] = []
    while here is not None:
        path.append(here)
        made = Node(here.n + 1)
        made.left = here
        yield made
        here = here.left if r.chance(50) else here.right
        if len(path) > 5:
            break


def adder(node: Node, k: int) -> Callable[[int], int]:
    kept = Node(k)

    def add(x: int) -> int:
        kept.n += 1
        return node.n + kept.n + x + len(kept.name)

    return add


def lose(node: Node, deep: int) -> int:
    held = Node(deep)
    if deep == 0:
        raise Lost(node)
    return lose(node, deep - 1) + held.n


def garbage(n: int) -> int:
    t = 0
    for i in range(n):
        x = Node(i)
        x.kids = [Node(i + 1), Child(i, [str(i)])]
        t += len(x.kids) + len(x.name[1:])
    return t


class State:
    def __init__(self) -> None:
        self.roots: list[Node] = [Node(i) for i in range(5)]
        self.gens: list[Iterator[Node]] = []
        self.shelves: dict[str, Shelf] = {}
        self.errors: list[Lost] = []


def step(r: Rng, st: State) -> str:
    i = r.below(5)
    a = st.roots[i]
    b = st.roots[r.below(5)]
    op = r.below(24)
    if op == 0:
        a.left = b
    elif op == 1:
        a.right = Node(r.below(100))
    elif op == 2:
        a.left, a.right = a.right, a.left
    elif op == 3:
        st.roots[i] = Child(r.below(100), [a.name, "x"])
    elif op == 4:
        a.kids.append(Node(r.below(50)))
        if len(a.kids) > 6:
            a.kids = a.kids[3:]
    elif op == 5:
        a.kids, b.kids = b.kids, a.kids
    elif op == 6:
        a.by_name[str(r.below(6))] = Node(r.below(60))
    elif op == 7:
        if a.left is not None:
            st.roots[i] = a.left
            a.left = None
    elif op == 8:
        a.call = adder(b, r.below(30))
    elif op == 9:
        call = a.call
        return f"call {call(3) if call is not None else -1}"
    elif op == 10:
        st.gens.append(walk(a, r))
        if len(st.gens) > 8:
            st.gens.pop(0)
    elif op in (11, 12):
        if st.gens:
            g = st.gens[r.below(len(st.gens))]
            n = next(g, None)
            if n is None:
                return "ended"
            b.right = n
            return f"gen {n.total(2)}"
    elif op == 13:
        try:
            lose(Node(r.below(70)), r.below(9))
        except Lost as e:
            st.errors.append(e)
            a.left = e.node
        if len(st.errors) > 4:
            del st.errors[:2]
    elif op == 14:
        return f"errors {[x.node.total(1) for x in st.errors]} {[str(x) for x in st.errors]}"
    elif op == 15:
        sh = st.shelves.setdefault(str(r.below(4)), Shelf("s" + str(r.below(9))))
        sh.nodes.append(a)
        sh.extra = Node(r.below(9)) if r.chance(50) else b
        if len(sh.nodes) > 5:
            sh.nodes = sorted(sh.nodes, key=lambda x: x.name)[:2]
    elif op == 16:
        return f"shelves {[(k, s.label, len(s.nodes), s.extra.n if s.extra is not None else 0) for k, s in st.shelves.items()]}"
    elif op == 17:
        st.shelves.pop(str(r.below(4)), Shelf("none"))
    elif op == 18:
        kinds: list[int | str | None] = [None, 2**70, a.name + "!"]
        a.what = kinds[r.below(3)]
        a.pair = (b.name + str(r.below(9)), b.big * 3)
        a.name += "+" if len(a.name) < 30 else ""
        a.big += b.big
        if a.big > 2**200:
            a.big = 2**64
    elif op == 19:
        return f"garbage {garbage(r.below(60))}"
    elif op == 20:
        chain = a
        for j in range(r.below(12)):
            link = Node(j)
            link.right = chain
            chain = link
        st.roots[i] = chain
        return f"chain {chain.total(3)}"
    elif op == 21:
        a.kids = [k for k in a.kids + b.kids if k.n % 3 != 0][:5]
    elif op == 22:
        best = max(a.kids + [a], key=lambda x: x.n)
        a.by_name = {k: v for k, v in b.by_name.items() if v is not best}
    else:
        a.left = None
        a.by_name.clear()
    return f"{op} {st.roots[i].total(3)} {b.total(2)}"


def main() -> None:
    seed, order = steps()
    st = State()
    for n in order:
        print(n, step(Rng(seed, n), st))
    print([a.total(4) for a in st.roots])


main()
