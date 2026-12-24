"""A generator that yields None: where it yields objects too, and where it yields nothing else (its
loops and comprehensions have a variable of None)."""
from collections.abc import Generator, Iterator


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"Node({self.n})"


def nodes() -> Iterator[Node | None]:
    yield None
    yield Node(1)
    last: Node | None = None
    yield last


def sent() -> Generator[Node | None, Node | None, Node | None]:
    got = yield None
    print("got", got)
    got = yield Node(2)
    print("got", got)
    return None


def beats() -> Iterator[None]:
    print("first")
    yield
    print("second")
    yield None


print(list(nodes()), [n for n in nodes() if n is not None], next(nodes()) is None)
g = sent()
print(next(g), g.send(Node(5)))
count = 0
for _ in beats():
    count += 1
print(count, [1 for _ in beats()], sum(2 for _ in beats()), any(True for _ in beats()))
h = beats()
next(h, None)


def returned(n: int) -> Generator[int, int | None, int]:
    """(a generator named as a member of the runtime's base class)"""
    got = yield n
    return n if got is None else got


def outer() -> Iterator[int]:
    r = yield from returned(3)
    yield r + 1


print(list(outer()))
