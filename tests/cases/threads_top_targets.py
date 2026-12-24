"""What the module's top binds in a program with threads (a loop, an unpacking, a `with`, a field that was
not set) is every thread's: it outlives the collections of the thread that bound it."""

import threading


KINDS: tuple[str, ...] = ("a", "b" * 3)


class Node:
    next: "Node | None" = None

    def __init__(self, n: int) -> None:
        self.text = "node " + str(n)

    def __enter__(self) -> "Node":
        return Node(100)

    def __exit__(self, a: object, b: object, c: object) -> None:
        pass


def churn(n: int) -> int:
    total = 0
    for i in range(n):
        xs = [str(i), str(i + 1), str(i + 2)]
        total += len(xs[1])
    return total


def seen() -> str:
    return node.text + " " + str(number) + " " + word


number = 0
word = ""
node = Node(0)
for node in [Node(1), Node(2), Node(3)]:
    churn(400)
    print(node.text)
for number in range(1 << 70, (1 << 70) + 2):
    churn(400)
    print(number)
for number, node in enumerate([Node(4), Node(5)]):
    churn(400)
    print(seen())
node, word = Node(6), "w" + str(number)
churn(400)
print(seen())
with Node(7) as node:
    churn(400)
    print(node.text)
node.next = Node(8)
churn(400)
print(node.next.text, KINDS, threading.get_ident() > 0)
for word in ["x" + str(k) for k in range(3)]:
    churn(400)
    print(seen())
