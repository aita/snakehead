"""A method's cpython-may-diff warnings are given once, under the method's own name: a
generator method (which is the generator function Tree_walk) on a cycle warns as Tree.walk only,
and one that yields inside try/finally as Guard.items. The standard modules (stdlib/) give
none: itertools.compress, written in Python there, has no warning of its own here."""

import itertools
from collections.abc import Iterator


class Tree:
    def __init__(self, value: int, kids: list["Tree"]) -> None:
        self.value = value
        self.kids = kids

    def walk(self) -> Iterator[int]:
        yield self.value
        for k in self.kids:
            yield from k.walk()


class Guard:
    def items(self) -> Iterator[int]:
        try:
            yield 1
        finally:
            print("closed")


def main() -> None:
    t = Tree(1, [Tree(2, []), Tree(3, [Tree(4, [])])])
    print([v for v in t.walk()])
    for v in Guard().items():
        print(v)
    print(list(itertools.compress([1, 2, 3], [True, False, True])))


if __name__ == "__main__":
    main()
