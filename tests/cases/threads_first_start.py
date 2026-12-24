"""What the module variables reach before the first thread is started is one thread's own; the first start()
makes all of it every thread's (SPEC.md 5.3 T7): objects, containers, tuples, unions, function values with
what they hold, a generator, what a local still refers to, and what is stored later."""

from collections.abc import Callable, Iterator
from threading import Lock, Thread


class Node:
    count = 0

    def __init__(self, n: int, below: "Node | None" = None) -> None:
        self.n = n
        self.below = below
        self.more: dict[str, list[int]] = {"a": [n], "b": []}


def chain(n: int) -> Node | None:
    top: Node | None = None
    for i in range(n):
        top = Node(i, top)
    return top


def adder(start: Node) -> Callable[[int], int]:
    seen = [0]

    def add(n: int) -> int:
        seen[0] += n
        start.n += 1
        return seen[0] + start.n

    return add


def counting(node: Node) -> Iterator[int]:
    while True:
        node.n += 1
        yield node.n


LOCK = Lock()
TOP = chain(2000)
PAIR: tuple[int, Node] = (1, Node(10))
EITHER: Node | list[Node] | int = [Node(20), Node(21)]
TABLE: dict[tuple[int, str], set[int]] = {(i, str(i)): {i, i + 1} for i in range(300)}
ADD = adder(Node(30))
COUNT = counting(Node(40))
TEXT = "text " * 3
BIG = 1 << 200
LATER: list[Node] = []


def listed(value: Node | list[Node] | int) -> list[Node]:
    return value if isinstance(value, list) else []


def length() -> int:
    n = 0
    node = TOP
    while node is not None:
        n += 1
        node = node.below
    return n


def work(k: int) -> None:
    global EITHER, BIG
    for i in range(300):
        with LOCK:
            LATER.append(Node(i, TOP))
            TABLE[(i, str(i))].add(1000 + k)
            ADD(1)
            BIG += 1
            if i % 100 == 0:
                EITHER = [Node(k), *listed(EITHER)]
            PAIR[1].more["b"].append(i)
        if len(LATER) > 50:
            with LOCK:
                LATER.clear()


def garbage() -> int:
    """Enough of it for collections."""
    return sum(len([Node(i), Node(i + 1)]) for i in range(20000))


def run(threads: int) -> None:
    started = [Thread(target=work, args=(k,)) for k in range(threads)]
    for t in started:
        t.start()
    for t in started:
        t.join()


def main() -> None:
    global TOP
    kept = TOP
    held = PAIR[1].more["b"]
    print(length(), ADD(1), next(COUNT), len(TABLE), TEXT, BIG % 1000)
    run(4)
    print(garbage())
    print(
        length(),
        ADD(0),
        next(COUNT),
        sum(len(s) for s in TABLE.values()),
        BIG - (1 << 200),
    )
    print(len(held), sum(held), len(listed(EITHER)))
    # another start, after the variables were given other objects
    TOP = chain(500)
    run(2)
    print(garbage())
    print(
        length(),
        len(held),
        kept.n if kept is not None else -1,
    )


main()
