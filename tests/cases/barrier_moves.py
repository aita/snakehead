# References that move from object to object while a mark is under way: what the write barrier has to tell the
# collector of (tests/corpus_test.py --stress --stress-steps checks each mark).
from typing import Any


class Node:
    def __init__(self, value: int) -> None:
        self.value = value
        self.next: Node | None = None
        self.text = "node " + str(value)
        self.big = 10**20 + value
        self.any: Any = None
        self.items: list[int] = []


def chain(n: int) -> list[Node]:
    return [Node(i) for i in range(n)]


def move_fields(nodes: list[Node], rounds: int) -> int:
    n = len(nodes)
    for node in nodes:
        node.next = Node(node.value + 1000)
    for r in range(rounds):
        a, b = nodes[(r * 7) % n], nodes[(r * 11 + 3) % n]
        held = a.next
        a.next = None
        old = b.next
        b.next = held
        if a.next is None:
            a.next = old
        # the other kinds of field: a str, a big int, an Any, a list
        text = a.text
        a.text = ""
        spare = b.text
        b.text = text
        a.text = spare
        big = a.big
        a.big = 0
        other = b.big
        b.big = big
        a.big = other
        a.any, b.any = b.any, a.any
        if r % 5 == 0:
            a.any = Node(r)
        if r % 17 == 0:
            b.any = None
        a.items, b.items = b.items, a.items
        if r % 13 == 0:
            a.items = [r]
    total = 0
    for node in nodes:
        total += node.value + len(node.text) + node.big % 1000 + sum(node.items)
        if node.next is not None:
            total += node.next.value
        if isinstance(node.any, Node):
            total += node.any.value
    return total


def move_items(rounds: int) -> int:
    lists: list[list[Node | None]] = []
    table: dict[int, Node | None] = {}
    for i in range(8):
        row: list[Node | None] = []
        for k in range(6):
            row.append(Node(i * 10 + k))
        lists.append(row)
        table[i] = Node(i)
    for r in range(rounds):
        x, y = lists[r % 8], lists[(r * 3 + 1) % 8]
        held = x[r % 6]
        x[r % 6] = None
        kept = y[(r + 2) % 6]
        y[(r + 2) % 6] = held
        x[r % 6] = kept
        in_table = table[r % 8]
        table[r % 8] = x[0]
        x[0] = in_table
        if r % 9 == 0:
            y.append(y.pop(0))
    total = 0
    for items in lists:
        for node in items:
            if node is not None:
                total += node.value
    for i in range(8):
        found = table[i]
        if found is not None:
            total += found.value * 2
    return total


def move_from_closure(rounds: int) -> int:
    held: Node | None = Node(1)

    def swap(node: Node) -> None:
        nonlocal held
        was = held
        held = node.next
        node.next = was

    nodes = chain(9)
    for r in range(rounds):
        swap(nodes[r % 9])
    total = 0 if held is None else held.value
    return total + sum([node.next.value for node in nodes if node.next is not None])


print(move_fields(chain(40), 1500))
print(move_items(1500))
print(move_from_closure(400))
