"""id() of objects on the heap and in their function's frame, of lists, dicts and sets: different
for values alive together, the same each time it is asked, as CPython's."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


def main() -> None:
    xs: list[Node] = []
    for i in range(100):
        xs.append(Node(i))
    local = Node(-1)
    ids = [id(x) for x in xs]
    d: dict[int, int] = {}
    s: set[int] = set()
    others = [id(local), id(xs), id(d), id(s), id(ids)]
    print(len(set(ids)), len(set(others)), len(set(ids + others)))
    print(all(id(x) == n for x, n in zip(xs, ids)), id(local) == others[0])
    for _ in range(1000):
        xs.append(Node(0))
    print(id(xs[0]) == ids[0], id(xs[99]) == ids[99], id(xs) == others[1])


main()
