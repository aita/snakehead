"""A loop that unpacks its elements (`for k, v in d.items()`): the names keep the element's parts
while the body runs, also after the body, or what it calls, has put another value in its place
and a collection has run. So does an unpacked tuple of many parts, and a loop over a generator
call entered again after its variable's last value was freed."""

from collections.abc import Iterator


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.twice = 2 * v
        self.name = f"n{v}"


def waste(n: int) -> int:
    junk = [[j, j + 1] for j in range(n)]
    more = [Node(-j) for j in range(n)]
    return len(junk) + len(more)


def whole(n: Node, v: int) -> bool:
    return n.v == v and n.twice == 2 * v and n.name == f"n{v}"


def items(rounds: int) -> tuple[int, int]:
    d = {f"k{i}": Node(i) for i in range(30)}
    bad = 0
    for _ in range(rounds):
        for k, v in d.items():
            was = v.v
            d[k] = Node(was + 1)
            waste(20)
            if not whole(v, was):
                bad += 1
    return bad, sum([n.v for n in d.values()])


def pairs(rounds: int) -> int:
    xs = [(Node(i), [i]) for i in range(30)]
    bad = 0
    for r in range(rounds):
        i = 0
        for a, b in xs:
            was = a.v
            xs[i] = (Node(was + 1), [was + 1])
            i += 1
            waste(20)
            if not whole(a, was) or b != [was]:
                bad += 1
            a = Node(r)
            waste(20)
            if not whole(a, r):
                bad += 1
    return bad


def enumerated(rounds: int) -> int:
    xs = [Node(i) for i in range(30)]
    ys = [[i] for i in range(30)]
    bad = 0
    for _ in range(rounds):
        for i, x in enumerate(xs):
            was = x.v
            xs[i] = Node(was + 1)
            waste(20)
            if not whole(x, was):
                bad += 1
        for x, y in zip(xs, ys):
            was = x.v
            xs[was % 30] = Node(was)
            ys[y[0]] = [y[0]]
            waste(20)
            if not whole(x, was) or len(y) != 1:
                bad += 1
    return bad


def replaced(d: dict[int, Node], k: int, n: Node) -> int:
    d[k] = Node(n.v + 1)
    return waste(20)


def comprehended(rounds: int) -> int:
    d = {i: Node(i) for i in range(30)}
    bad = 0
    for r in range(rounds):
        got = [(replaced(d, k, n), n.v, n.name) for k, n in d.items()]
        bad += len([1 for _, v, s in got if s != f"n{v}"])
    return bad


def many() -> tuple[str, str, str, str, str, str, str, str, str, str]:
    a = str(waste(3))
    return a, a + "b" * 9, a + "c" * 9, a + "d" * 9, a + "e" * 9, a + "f" * 9, a + "g", a + "h", a + "i", a + "j"


def wide(rounds: int) -> int:
    n = 0
    for _ in range(rounds):
        a, b, c, d, e, f, a2, b2, c2, d2 = many()
        waste(20)
        n += len(a + b + c + d + e + f + a2 + b2 + c2 + d2)
        xs = [many() for _ in range(3)]
        for g, h, i, j, k, m, g2, h2, i2, j2 in xs:
            xs[0] = many()
            xs[1] = many()
            waste(20)
            n += len(g + h + i + j + k + m + g2 + h2 + i2 + j2)
    return n


def nodes(xs: list[Node]) -> Iterator[Node]:
    waste(10)
    for i in range(len(xs)):
        yield xs[i]


def generated(rounds: int) -> int:
    xs = [Node(i) for i in range(8)]
    bad = 0
    for r in range(rounds):
        for x in nodes(xs):
            if x.name != f"n{x.v}":
                bad += 1
        for i in range(8):
            xs[i] = Node(r * 8 + i)
        waste(20)
    return bad


def main() -> None:
    print(items(60))
    print(pairs(30))
    print(enumerated(30))
    print(comprehended(60))
    print(wide(200))
    print(generated(1000))


if __name__ == "__main__":
    main()
