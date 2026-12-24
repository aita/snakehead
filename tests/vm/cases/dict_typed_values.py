# A dict whose keys are not ints or strs holds typed values: read, printed and compared by their type.
from enum import Enum


class E(Enum):
    A = 1
    B = 2


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x

    def __eq__(self, other: object) -> bool:
        return isinstance(other, K) and self.x == other.x

    def __repr__(self) -> str:
        return f"K{self.x}"


def main() -> None:
    a: dict[tuple[int, str], dict[int, int]] = {(1, "a"): {1: 2}}
    print(a, a[(1, "a")][1], a == {(1, "a"): {1: 2}})
    a[(1, "a")][3] = 4
    a[(2, "b")] = {5: 6}
    print(a, a.get((2, "b")), a.pop((1, "a")), len(a))
    b: dict[K, list[tuple[int, str]]] = {K(1): [(1, "x")]}
    b[K(1)].append((2, "y"))
    print(b, b[K(1)][1][1], b == {K(1): [(1, "x"), (2, "y")]})
    c: dict[float, list[E]] = {1.5: [E.A]}
    c[1.5] += [E.B]
    print(c, c[1.5][0] is E.A, c == {1.5: [E.A, E.B]})
    d: dict[tuple[int, int], dict[str, list[int]]] = {}
    d[(1, 2)] = {"q": [1]}
    d[(1, 2)]["q"].append(5)
    for k, v in d.items():
        print(k, v, v["q"][1])
    e: dict[K, dict[E, bool]] = {K(3): {E.A: True}}
    print(e, e[K(3)][E.A], [x for y in e.values() for x in y])
    f: dict[tuple[int, str], tuple[E, dict[int, str]]] = {(0, ""): (E.B, {1: "z"})}
    print(f, f[(0, "")][1][1], f[(0, "")][0].name)
    g: dict[tuple[int, str], E] = {(0, ""): E.B}
    print(g, g[(0, "")] is E.B, g.setdefault((1, ""), E.A), g)
    h: dict[K, list[list[tuple[int, float]]]] = {K(1): [[(1, 0.5)]]}
    print(h, h[K(1)][0][0][1] + 1.0)
    i: dict[tuple[int, str], dict[int, int] | None] = {(1, "a"): {1: 2}, (2, "a"): None}
    print(i, [v is None for v in i.values()])
    j: dict[tuple[int, str], dict[int, tuple[int, E]]] = {(1, "a"): {1: (2, E.A)}}
    print(j, j.copy() == j, sorted(j))
    m = {k: {k[0]: v} for k, v in {(1, "q"): 2.5}.items()}
    print(m, m[(1, "q")][1])


main()
