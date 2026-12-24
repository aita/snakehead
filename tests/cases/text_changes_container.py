# SPDX-License-Identifier: MIT
# A __repr__ or a key function that changes the list being printed, sorted, mapped or walked.
class World:
    def __init__(self) -> None:
        self.xs: list[Item] = []
        self.d: dict[int, Item] = {}
        self.k: dict[Item, int] = {}
        self.how = 0
        self.calls = 0

    def act(self) -> None:
        self.calls += 1
        if self.calls != 2:
            return
        if self.how == 1:
            self.xs.clear()
        elif self.how == 2:
            self.xs.extend([Item(50 + i) for i in range(40)])
        elif self.how == 3:
            del self.xs[2:]
        elif self.how == 4:
            raise ValueError("text")
        elif self.how == 5:
            self.d[77] = Item(1)
        elif self.how == 6:
            self.k.clear()
        junk = [Item(i) for i in range(300)]
        assert len(junk) == 300


W = World()


class Item:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        W.act()
        return f"<{self.n}>"

    def __hash__(self) -> int:
        return self.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Item) and self.n == other.n

    def key(self) -> int:
        W.act()
        return -self.n


def attempt(k: int) -> str:
    xs = W.xs
    if k == 0:
        return str(xs)
    if k == 1:
        return f"{xs}"
    if k == 2:
        return str(W.d)
    if k == 3:
        return repr([xs, xs])
    if k == 4:
        return str((1, xs, "a"))
    if k == 5:
        print(xs, W.d, xs)
        return "printed"
    if k == 6:
        return str([x.n for x in sorted(xs, key=lambda x: x.key())])
    if k == 7:
        return str(max(xs, key=lambda x: x.key()).n)
    if k == 8:
        return str([y for y in map(lambda x: x.key(), xs)])
    if k == 9:
        return str([x.n for x in filter(lambda x: x.key() < 0, xs)])
    if k == 10:
        return ",".join([str(x) for x in xs])
    if k == 11:
        xs.sort(key=lambda x: x.key())
        return str(len(xs))
    if k == 12:
        return str({x.key(): x.n for x in xs})
    if k == 13:
        return str(any(x.key() == -3 for x in xs))
    if k == 14:
        return "%s %r" % (xs, xs)
    if k == 15:
        return str(W.k)
    if k == 16:
        return str(sum([x.key() for x in xs]))
    if k == 17:
        return str([(i, x.key()) for i, x in enumerate(xs)]) + str([(a.key(), b.n) for a, b in zip(xs, xs)])
    if k == 18:
        ys = [x.n for x in xs if x.key()] + [x.n for x in reversed(xs) if x.key()]
        return str(ys)
    return "?"


def main() -> None:
    for how in range(7):
        for k in range(19):
            if (how == 5 and k == 2) or (how == 6 and k == 15):
                continue   # (a dict's repr: "changed size during iteration" here, CPython goes on)
            W.xs = [Item(i + 1) for i in range(5)]
            W.d = {i: Item(i) for i in range(5)}
            W.k = {Item(i): i for i in range(4)} if k == 15 else {}
            W.how = how
            W.calls = 0
            try:
                r = attempt(k)
            except (ValueError, RuntimeError) as e:
                r = f"{type(e).__name__} {e}"
            W.calls = 99
            print(how, k, r[:300], len(W.xs), len(W.d))


main()
