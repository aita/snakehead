# SPDX-License-Identifier: MIT
"""list[int](xs) and the like in typed code: a new container of the type written, whose items are converted to it."""
Ints = list[int]
Prices = dict[str, float]


def ints() -> list[int]:
    return [1, 2]


def shown(xs: list[float]) -> str:
    return " ".join(f"{x:.1f}" for x in xs)


def main() -> None:
    a = list[int]()
    a.append(1)
    b = list[float]([0, 1])
    c = list[float](ints())
    c.append(2.5)
    print(a, shown(b), shown(c))
    print(list[int](range(3)), list[str]("ab"), list[int]((4, 5)), list[int | None](ints()), list[int](x + 1 for x in ints()))
    same = ints()
    other = list[int](same)
    other.append(3)
    print(same, other)
    d = dict[str, float](a=1)
    e = dict[str, float]({"a": 1, "b": 2})
    f = dict[int, str]([(1, "a"), (2, "b")])
    small = {"z": 3}
    g = dict[str, float](small)
    g["y"] = 0.5
    print(f"{d['a']:.1f} {e['b']:.1f} {f} {g['z']:.1f} {g['y']} {small}")
    s = set[int]([1, 2, 2])
    t = set[float](ints())
    t.add(0.5)
    print(s, len(t), set[int](), frozenset[int]([3]), tuple[int, ...]([1, 2]), shown(list(tuple[float, ...](ints()))))
    nested = list[list[float]]([[0, 1], [2]])
    print([shown(x) for x in nested], [len(tuple[float, ...](ints())) for _ in range(2)])
    h = Ints()
    h.append(7)
    print(h, Ints((1, 2)), f"{Prices(a=1)['a']:.1f}")


main()
