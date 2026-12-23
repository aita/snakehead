"""A list of tuples that is a dict's value is the list itself, whatever the dict's keys."""


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return self.n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, K) and o.n == self.n


def main() -> None:
    xs = [(0, 0), (1, 5)]
    a: dict[tuple[int, int], list[tuple[int, int]]] = {(1, 2): xs}
    a[(1, 2)].append((2, 7))
    xs[0] = (9, 9)
    print(a, xs, len(xs))
    b: dict[K, list[tuple[int, str]]] = {}
    b[K(1)] = [(1, "x")]
    b.setdefault(K(1), []).append((2, "y"))
    b.setdefault(K(2), []).append((3, "z"))
    for v in b.values():
        v.append((4, "w"))
        print(v, len(v), v[-1][0])
    c: dict[float, list[tuple[float, bool]]] = {0.5: [(1.5, True)]}
    c[0.5] += [(2.5, False)]
    print(c, c.get(0.5), c.pop(0.5)[1][0])


main()
