"""id() of values with an identity of their own (objects, lists, dicts, sets, bytearrays): the
same for one object, different for two that are alive together, as CPython's."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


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


main()
