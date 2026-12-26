"""Generators whose result is written Iterable[T], of collections.abc or typing: what loops over them, spreads them or
takes an Iterable runs them as it does an Iterator's."""

from collections.abc import Iterable


class Tree:
    def __init__(self, value: int, kids: "list[Tree]") -> None:
        self.value = value
        self.kids = kids

    def walk(self) -> Iterable[int]:
        yield self.value
        for kid in self.kids:
            yield from kid.walk()


class Odd(Tree):
    def walk(self) -> Iterable[int]:
        for n in super().walk():
            if n % 2:
                yield n


def lines(text: str) -> Iterable[tuple[int, str]]:
    for i, line in enumerate(text.split("\n")):
        if line:
            yield i, line


def pairs[T](xs: list[T]) -> Iterable[tuple[T, T]]:
    for i in range(0, len(xs) - 1, 2):
        yield xs[i], xs[i + 1]


def total(xs: Iterable[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def none() -> Iterable[str]:
    return
    yield ""


tree = Tree(1, [Tree(2, []), Odd(3, [Tree(4, []), Tree(5, [])])])
print(list(tree.walk()), sum(tree.walk()), total(tree.walk()), max(tree.walk()))
for i, line in lines("a\n\nb"):
    print(i, line)
print(dict(lines("x\ny")), [a + b for a, b in pairs([1, 2, 3, 4, 5])], list(none()), sorted(tree.walk(), reverse=True))
held = tree.walk()
print([n * 2 for n in held], ",".join(line for _, line in lines("p\nq")))
