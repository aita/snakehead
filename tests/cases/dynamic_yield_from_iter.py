# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""yield from an object whose class has a typed __iter__(): of a class below it, one that raises, one closed and thrown into
half way, sent values, and None in its place."""

from collections.abc import Generator, Iterator


class Tree:
    def __init__(self, left: "Tree | None", value: int, right: "Tree | None") -> None:
        self.left = left
        self.value = value
        self.right = right

    def __iter__(self) -> Iterator[int]:
        try:
            if self.left:
                yield from self.left
            yield self.value
            if self.right is not None:
                yield from self.right
        except KeyError as e:
            print("caught", self.value, e)
            yield -self.value
        finally:
            if self.value < 0:
                print("left", self.value)


class Loud(Tree):
    def __iter__(self) -> Iterator[int]:
        print("loud")
        yield from super().__iter__()
        if self.value == 9:
            raise ValueError("nine")


def sent(t: Tree) -> Generator[int, int, int]:
    yield from t
    return 5


def always(t: "Tree | None") -> Iterator[int]:
    yield from t


def make(lo, hi, cls=Tree):
    if lo >= hi:
        return None
    mid = (lo + hi) // 2
    return cls(make(lo, mid, cls), mid, make(mid + 1, hi, cls))


print(list(make(0, 20)), sum(make(-3, 4)))
print(list(make(0, 5, Loud)))
try:
    for x in make(7, 12, Loud):
        print(x, end=" ")
except ValueError as e:
    print(e)
it = iter(make(-4, 5))
print(next(it), next(it), it.throw(KeyError("k")), next(it), next(it))
it.close()
print(next(it, "ended"))
g = sent(make(1, 4))
print(next(g), next(g), [x for x in g])
try:
    print(list(always(None)))
except TypeError as e:
    print(e)
print(list(always(make(3, 5))))
deep = None
for i in range(150):
    deep = Tree(deep, i, None)
print(sum(deep), len(list(deep)))
