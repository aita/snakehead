"""A local that a call was the last to use, and that is given another value before it is read again: no safe point between is given what it held,
which a collection under the call may have let go of (run with a collection at every safe point: corpus_test.py --stress --poison-freed)."""

class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = f"node {n}"
        self.kids = [str(n), str(n + 1)]


def use(x: Node) -> int:
    n = x.n
    t = 0
    for i in range(30):
        t += len([str(i), str(i + n)][0])
    return t


def make(n: int, seen: list[Node]) -> Node:
    x = Node(n)
    if n < 0:
        seen.append(x)
    return x


def walk(n: int) -> int:
    total = 0
    seen: list[Node] = []
    x = make(0, seen)
    total += use(x)
    for i in range(n):
        x = make(i, seen)
        total += use(x)
        y = [i, total]
        total += len(y)
        if i % 3 == 0:
            x = make(i + 1, seen)
            total += x.n
    return total


def main() -> None:
    print(walk(200))


main()
