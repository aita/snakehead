# SPDX-License-Identifier: MIT
"""Lists made anew, of objects that are shared already and of new ones, and stored where another thread reads them
(docs/design/threads-gc.md section 18): what is new in them, and below it, is shared as well."""
import threading


class Point:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y


class Node:
    def __init__(self, n: int, at: Point) -> None:
        self.n = n
        self.at = at
        self.next: Node | None = None
        self.names: list[str] = []


class Data:
    def __init__(self) -> None:
        self.nodes: list[Node] = []
        self.maybe: list[Node | None] = []
        self.groups: list[list[Node]] = []
        self.round = 0


DATA = Data()
WRONG: list[str] = []
STOP = threading.Event()


def new_node(n: int) -> Node:
    node = Node(n, Point(n * 1.0, n * 2.0))
    node.next = Node(-n, Point(0.0, n * 1.0))
    node.names.append(f"node {n}")
    return node


def look(node: Node) -> None:
    below = node.next
    if node.at.y != 2.0 * node.n or node.at.x != 1.0 * node.n:
        WRONG.append("a place")
    if below is None or below.n != -node.n or below.at.y != 1.0 * node.n:
        WRONG.append("what is below")
    if node.names[0] != f"node {node.n}":
        WRONG.append("a name")


def read(d: Data) -> None:
    while not STOP.is_set():
        for node in d.nodes:
            look(node)
        for maybe in d.maybe:
            if maybe is not None:
                look(maybe)
        for group in d.groups:
            for node in group:
                look(node)


def renew(d: Data, rounds: int) -> None:
    for r in range(rounds):
        kept: list[Node] = []
        for i, node in enumerate(d.nodes):
            if (i + r) % 5 != 0:
                kept.append(node)
        at = r % 7
        for k in range(12):
            kept.insert(min(at * k, len(kept)), new_node(r * 20 + k))
        d.nodes = kept
        d.maybe = [None if i % 3 == 0 else node if i % 3 == 1 else new_node(i) for i, node in enumerate(kept)]
        d.groups = [kept[i::4] for i in range(4)]
        d.groups[r % 4] = [new_node(r), kept[0], new_node(r + 1)]
        d.round = r


t = threading.Thread(target=read, args=(DATA,))
t.start()
renew(DATA, 300)
STOP.set()
t.join()
print(WRONG[:3], len(DATA.nodes), DATA.round, sum(node.n for node in DATA.nodes))
