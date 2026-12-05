# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""The repr a dataclass generates, nested through its own fields (item 1): CPython raises
RecursionError; the generated method counts its depth."""
from dataclasses import dataclass


@dataclass
class Node:
    v: int
    child: list["Node"]


def chain(depth: int) -> Node:
    n = Node(0, [])
    for i in range(depth):
        n = Node(i, [n])
    return n


def main() -> None:
    a = chain(1000000)
    b = chain(1000000)
    print(repr(a))


if __name__ == "__main__":
    main()
