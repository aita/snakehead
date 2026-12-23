# SPDX-License-Identifier: MIT
# An __eq__ that clears, extends or replaces the list (or dict) being searched or compared.
class World:
    def __init__(self) -> None:
        self.xs: list[Item] = []
        self.d: dict[int, Item] = {}
        self.how = 0
        self.calls = 0


W = World()


class Item:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        W.calls += 1
        if W.calls == 2:
            if W.how == 1:
                W.xs.clear()
                W.d.clear()
            elif W.how == 2:
                W.xs.extend([Item(50 + i) for i in range(100)])
                for i in range(100):
                    W.d[100 + i] = Item(i)
            elif W.how == 3:
                W.xs[:] = [Item(9)]
            elif W.how == 4:
                raise ValueError("eq")
            junk = [Item(i) for i in range(200)]
            assert len(junk) == 200
        return isinstance(other, Item) and self.n == other.n

    def __hash__(self) -> int:
        return self.n

    def __repr__(self) -> str:
        return f"I{self.n}"


def attempt(k: int) -> str:
    xs = W.xs
    ys = [Item(i) for i in range(5)]
    if k == 0:
        return str(Item(4) in xs)
    if k == 1:
        return str(xs.index(Item(4)))
    if k == 2:
        return str(xs.count(Item(4)))
    if k == 3:
        xs.remove(Item(4))
        return "removed"
    if k == 4:
        return str(xs == ys)
    if k == 5:
        return str(ys != xs)
    if k == 6:
        e = {i: Item(i) for i in range(5)}
        return str(W.d == e)
    if k == 7:
        return str([xs, xs] == [ys, ys])
    if k == 8:
        return str((1, xs) == (1, ys))
    if k == 9:
        return str(W.d == W.d) + str(xs == xs)
    return "?"


def main() -> None:
    for how in range(5):
        for k in range(10):
            W.xs = [Item(i) for i in range(5)]
            W.d = {i: Item(i) for i in range(5)}
            W.how = how
            W.calls = 0
            try:
                r = attempt(k)
            except ValueError as e:
                r = f"error {e}"
            print(how, k, r, len(W.xs), W.xs[:6], len(W.d), W.calls)


main()
