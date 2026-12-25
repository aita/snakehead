"""Old objects whose only reference moves from one field, item or cell to another, over and over: what a collector that
marks beside the program must be told of (docs/design/vm-in-programs.md, 4)."""
from typing import Any, Callable, Iterator, Optional


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.text = "node " + str(n)
        self.big = 10**20 + n
        self.left: Optional["Node"] = None
        self.right: Optional["Node"] = None
        self.items: list[int] = [n, n + 1]
        self.any: Any = None


class Moved(Node):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.pair: tuple[str, int] = ("pair " + str(n), n)
        self.call: Callable[[int], int] = lambda k: k + n


def rotate(ring: list[Node], turns: int) -> None:
    """Each node's left moves on to the next node's: held by one field and, in between, a register."""
    n = len(ring)
    for t in range(turns):
        carried = ring[t % n].left
        ring[t % n].left = None
        i = (t * 7 + 3) % n
        while carried is not None:
            nxt = ring[i].left
            ring[i].left = carried
            carried = nxt
            i = (i + 11) % n
            if ring[i].left is None:
                ring[i].left = carried
                carried = None


def swap_all(a: Node, b: Node) -> None:
    a.text, b.text = b.text, a.text
    a.big, b.big = b.big, a.big
    a.items, b.items = b.items, a.items
    a.right, b.right = b.right, a.right
    a.any, b.any = b.any, a.any


def swap_moved(a: Moved, b: Moved) -> None:
    a.pair, b.pair = b.pair, a.pair
    a.call, b.call = b.call, a.call


def walk(ring: list[Node]) -> Iterator[Node]:
    held = ring[0].right
    for i in range(1, len(ring)):
        got = ring[i].right
        ring[i].right = held
        held = got
        if held is not None:
            yield held
    ring[0].right = held


def cell(n: int) -> Callable[[str], str]:
    kept = "kept " + str(n)

    def change(new: str) -> str:
        nonlocal kept
        old, kept = kept, new
        return old
    return change


def total(ring: list[Node]) -> int:
    s = 0
    for x in ring:
        for y in (x.left, x.right):
            if y is not None:
                s += y.n + len(y.text) + int(y.text[5:]) + sum(y.items) + y.big % 1000
        s += x.big % 1000 + len(x.text) + sum(x.items)
        if isinstance(x.any, str):
            s += len(x.any)
    return s


def move_items(rows: list[list[str]], dicts: list[dict[str, str]], k: int) -> None:
    n = len(rows)
    row, entry = rows[k % n][0], dicts[k % n]["k"]
    rows[k % n][0] = dicts[k % n]["k"] = ""
    for i in range(1, n):
        x, d = rows[(k + i * 7) % n], dicts[(k + i * 5) % n]
        x[0], row = row, x[0]
        d["k"], entry = entry, d["k"]
    rows[k % n][0] = row
    dicts[k % n]["k"] = entry


def main() -> None:
    rows = [["row " + str(i)] for i in range(71)]
    dicts = [{"k": "dict " + str(i)} for i in range(71)]
    for t in range(300):
        move_items(rows, dicts, t)
    print(sorted(x[0] for x in rows) == sorted("row " + str(i) for i in range(71)), len(set(d["k"] for d in dicts)))
    ring: list[Node] = [Moved(i) for i in range(60)]
    for i, x in enumerate(ring):
        x.left = Node(1000 + i)
        x.right = Node(2000 + i)
        x.any = "any " + str(i) if i % 2 else 10**30 + i
    print(total(ring))
    cells = [cell(i) for i in range(40)]
    carried = "carried"
    seen = 0
    for turn in range(120):
        rotate(ring, 40)
        for i in range(0, 58, 2):
            a, b = ring[i], ring[(i * 13 + turn) % 60]
            if a is not b:
                swap_all(a, b)
                if isinstance(a, Moved) and isinstance(b, Moved):
                    swap_moved(a, b)
        seen = 0
        for y in walk(ring):
            seen += y.n
        for c in cells:
            carried = c(carried)
    print(total(ring), seen, carried)
    print(sorted(x.text for x in ring) == sorted("node " + str(i) for i in range(60)))
    moved = [x for x in ring if isinstance(x, Moved)]
    print(sum(m.pair[1] for m in moved), sum(m.call(1) for m in moved), sorted(m.pair[0] for m in moved)[:3])
    print(sorted(c("end") for c in cells)[:4])


main()
