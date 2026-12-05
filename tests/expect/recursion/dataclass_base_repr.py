# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""The repr a dataclass subclass generates, nested through a field of its base's type (
review, item 1): the base's generated repr is overridden by the subclass's, which counts its
depth."""
from dataclasses import dataclass


@dataclass
class Base:
    v: int


@dataclass
class Node(Base):
    child: list[Base]


def chain(depth: int) -> Node:
    n = Node(0, [])
    for i in range(depth):
        n = Node(i, [n])
    return n


def main() -> None:
    a = chain(1000000)
    print(repr(a))


if __name__ == "__main__":
    main()
