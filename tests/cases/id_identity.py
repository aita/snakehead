"""id() of values with an identity of their own (objects, lists, dicts, sets, bytearrays): the
same for one object, different for two that are alive together, as CPython's."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


def fill(into: list[Node], n: int) -> None:
    for j in range(n):
        into.append(Node(j))


def main() -> None:
    a = Node(1)
    b = a
    c = Node(1)
    print(id(a) == id(b), id(a) == id(c), id(a) != id(c))
    xs = [1]
    ys = xs
    zs = [1]
    print(id(xs) == id(ys), id(xs) == id(zs), xs == zs)
    d: dict[str, int] = {}
    s = {1, 2}
    ba = bytearray(b"x")
    print(id(d) == id(d), id(s) == id(s), id(ba) == id(ba))
    seen = {id(a): "a", id(c): "c"}
    print(seen[id(b)], len(seen))
    try:
        raise ValueError("v")
    except ValueError as e:
        err = e
    print(id(err) == id(err))
    # ids taken of objects only a list holds, then what lies below them dropped and much
    # allocated: each keeps its id (the mini collector's compaction would slide them down, but
    # leaves an object whose id was taken where it is)
    below: list[Node] = []
    fill(below, 300)
    keep: list[Node] = []
    fill(keep, 50)
    ids = [id(x) for x in keep]
    below.clear()
    total = 0
    for i in range(300):
        junk = [Node(j) for j in range(i % 40)]
        total += len(junk)
    same = True
    for k in range(len(keep)):
        if id(keep[k]) != ids[k]:
            same = False
    print(same, total, len(set(ids)), len(below))


main()
