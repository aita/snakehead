# snakehead: mode=python
# A list of n times one constant, written as a comprehension: one allocation (Lexpr.listed_range, list<T>::same)
from __future__ import annotations


class Node:
    def __init__(self, size: int) -> None:
        self.children: list[Node | None] = [None for _ in range(size)]


def typed(n: int) -> tuple[list[int], list[float], list[bool], list[int | None], list[Node | None]]:
    return ([7 for _ in range(n)], [0.5 for _ in range(n)], [True for _ in range(0, n)], [None for _ in range(n)], [None for _ in range(n)])


def loose(n):
    return [None for _ in range(n)], [2**70 for _ in range(n)], ["ab" for _ in range(n)], [-1 for _ in range(n)]


def others(n: int) -> list[list[int]]:
    rows = [[0 for _ in range(n)] for _ in range(2)]   # two lists, not one twice
    rows[0][1] = 5
    return rows + [[3 for _ in range(1, n)], [3 for _ in range(0, n, 2)], [3 for i in range(n) if i != 1]]


print(typed(3))
print(typed(0), typed(-4))
print(loose(3))
print(loose(-1))
print(others(4))

root = Node(3)
root.children[1] = Node(2)
print(len(root.children), [c is None for c in root.children])
root.children.append(None)
print(len(root.children))

a = [0 for _ in range(100)]
b = [0 for _ in range(100)]
a[99] = 1
a.append(2)
print(sum(a), len(a), sum(b), len(b))
print(len([None for _ in range(5)]), sum([4 for _ in range(6)]))

for bad in ("3", None, 2.0):
    try:
        loose(bad)
    except TypeError as e:
        print("TypeError:", e)
print(loose(True)[0])
