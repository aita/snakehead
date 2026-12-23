"""Objects of classes without a __hash__ or an __eq__: dict keys, set elements and self of cached
methods by their identity."""

from functools import cache


class Repo:
    def __init__(self, name: str) -> None:
        self.name = name
        self.loads = 0

    @cache
    def load(self, k: int) -> str:
        self.loads += 1
        return self.name + str(k)

    @cache
    def note(self) -> "None":
        print("note", self.name)

    def forget(self) -> int:
        self.note()
        self.note()
        self.note.cache_clear()
        self.note()
        return self.note.cache_info().misses


class Sub(Repo):
    pass


class Node:
    pass


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


def main() -> None:
    a, b, c = Repo("a"), Repo("a"), Sub("s")
    print(
        a.load(1), a.load(1), b.load(1), a.loads, b.loads, c.load(1), c.load(1), c.loads
    )
    print(Repo.load.cache_info(), a.load.cache_info().hits, a.forget())
    seen: dict[Node, int] = {}
    nodes = [Node() for _ in range(1000)]
    for i, n in enumerate(nodes):
        seen[n] = i
    print(all(seen[n] == i for i, n in enumerate(nodes)), Node() in seen, len(seen))
    s = {nodes[0], nodes[1], nodes[0]}
    s.discard(nodes[1])
    print(len(s), nodes[0] in s, nodes[1] in s)
    t: dict[tuple[int, str], int] = {(1, "a"): 2}
    pairs: set[Repo] = {a, b, c}
    print(len(pairs), a in pairs, Repo("a") in pairs, t[(1, "a")])
    boxes: dict[Box[int], str] = {}
    x, y = Box(1), Box(1)
    boxes[x] = "x"
    print(x in boxes, y in boxes, boxes.get(y, "none"))
    try:
        del seen[Node()]
    except KeyError:
        print("KeyError")


main()
