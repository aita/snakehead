# SPDX-License-Identifier: MIT
"""A typed list, dict or tuple that an object inside it prints again: CPython's [...], {...} and (...)."""


class InList:
    def __init__(self, n: int) -> None:
        self.n = n
        self.items: list[InList] = []

    def __repr__(self) -> str:
        return f"L{self.n}({self.items!r})"


class InDict:
    def __init__(self) -> None:
        self.by_name: dict[str, InDict] = {}

    def __repr__(self) -> str:
        return "D(" + repr(self.by_name) + ")"


class Nested:
    def __init__(self) -> None:
        self.rows: list[list[Nested]] = [[]]

    def __repr__(self) -> str:
        return f"N({self.rows})"


class InTuple:
    def __init__(self) -> None:
        self.args: tuple[InTuple, ...] = ()

    def __repr__(self) -> str:
        return f"T({self.args})"


def main() -> None:
    a, b = InList(1), InList(2)
    a.items.append(a)
    a.items.append(b)
    b.items.append(a)
    print(a, a.items)
    print(b)
    print([a.items, a.items], InList(3))
    d = InDict()
    d.by_name["self"] = d
    d.by_name["other"] = InDict()
    print(d, d.by_name)
    n = Nested()
    n.rows[0].append(n)
    n.rows.append(n.rows[0])
    print(n, n.rows)
    t = InTuple()
    t.args = (t, InTuple())
    print(t, t.args)


main()
