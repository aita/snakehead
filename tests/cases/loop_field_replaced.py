"""A loop over a field of self whose body calls a method that stores another container there: the loop goes on over the
one it began with, which nothing else holds while a collection runs."""
import gc


class Cell:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = "c" + str(n)


def collect() -> None:
    made = [[i, i + 1] for i in range(50)]
    assert len(made) == 50
    gc.collect()


class Holder:
    def __init__(self) -> None:
        self.data: list[Cell] = []
        self.pair: tuple[Cell, ...] = ()
        self.table: dict[str, Cell] = {}
        self.fill()

    def fill(self) -> None:
        self.data = [Cell(i) for i in range(12)]
        self.pair = tuple([Cell(i) for i in range(12)])
        self.table = {"k" + str(i): Cell(i) for i in range(12)}

    def drop(self, c: Cell) -> int:
        self.data = []
        self.pair = ()
        self.table = {}
        if c.n < 3:
            collect()
        return c.n + len(c.name)

    def whole(self) -> list[int]:
        out: list[int] = []
        for c in self.data:
            out.append(self.drop(c))
        return out

    def here(self) -> int:
        t = 0
        for c in self.data:
            self.data = []
            collect()
            t += c.n + len(c.name)
        return t

    def of_tuple(self) -> list[int]:
        out: list[int] = []
        for c in self.pair:
            out.append(self.drop(c))
        return out

    def counted(self) -> list[int]:
        out: list[int] = []
        for i, c in enumerate(self.data):
            out.append(self.drop(c) * 100 + i)
        return out

    def turned(self) -> list[int]:
        out: list[int] = []
        for c in reversed(self.data):
            out.append(self.drop(c))
        return out

    def both(self) -> list[int]:
        out: list[int] = []
        for a, b in zip(self.data, self.pair):
            out.append(self.drop(a) * 100 + b.n)
        return out

    def values(self) -> list[int]:
        out: list[int] = []
        for c in self.table.values():
            out.append(self.drop(c))
        return out

    def items(self) -> list[str]:
        out: list[str] = []
        for k, c in self.table.items():
            out.append(k + str(self.drop(c)))
        return out

    def listed(self) -> list[int]:
        return [self.drop(c) for c in self.data]

    def asked(self) -> list[int]:
        return [c.n for c in self.data if self.drop(c) != 4]

    def tupled(self) -> list[int]:
        return [self.drop(c) for c in self.pair]

    def numbered(self) -> list[int]:
        return [self.drop(c) * 100 + i for i, c in enumerate(self.data)]

    def twice(self) -> list[int]:
        return [self.drop(c) + i for i in range(2) for c in self.data]

    def keyed(self) -> dict[int, int]:
        return {c.n: self.drop(c) for c in self.data}

    def distinct(self) -> list[int]:
        return sorted({self.drop(c) for c in self.data})

    def total(self) -> int:
        return sum(self.drop(c) for c in self.data)

    def some(self) -> bool:
        return any(self.drop(c) > 12 for c in self.data)

    def every(self) -> bool:
        return all(self.drop(c) < 12 for c in self.data)

    def length(self) -> int:
        return len([self.drop(c) for c in self.data])

    def mapped(self) -> list[int]:
        return list(map(self.drop, self.data))

    def ordered(self) -> list[int]:
        return [c.n for c in sorted(self.data, key=self.drop, reverse=True)]

    def greatest(self) -> int:
        return max(self.data, key=self.drop).n

    def least(self) -> int:
        return min(self.data, key=lambda c: -self.drop(c)).n

    def greatest_or(self, c: Cell) -> int:
        return max(self.data, key=self.drop, default=c).n

    def least_or(self, c: Cell) -> int:
        return min(self.data, key=lambda c: -self.drop(c), default=c).n


def of_another(h: Holder) -> list[int]:
    out: list[int] = []
    for c in h.data:
        out.append(h.drop(c))
    return out


def main() -> None:
    h = Holder()
    print(h.whole())
    h.fill()
    print(h.here())
    h.fill()
    print(h.of_tuple())
    h.fill()
    print(h.counted())
    h.fill()
    print(h.turned())
    h.fill()
    print(h.both())
    h.fill()
    print(h.values())
    h.fill()
    print(h.items())
    h.fill()
    print(h.listed())
    h.fill()
    print(h.asked())
    h.fill()
    print(h.tupled())
    h.fill()
    print(h.numbered())
    h.fill()
    print(h.twice())
    h.fill()
    print(h.keyed())
    h.fill()
    print(h.distinct())
    h.fill()
    print(h.total())
    h.fill()
    print(h.some())
    h.fill()
    print(h.every())
    h.fill()
    print(h.length())
    h.fill()
    print(h.mapped())
    h.fill()
    print(h.ordered())
    h.fill()
    print(h.greatest())
    h.fill()
    print(h.least())
    h.fill()
    print(h.greatest_or(Cell(99)))
    h.fill()
    print(h.least_or(Cell(99)))
    h.fill()
    print(of_another(h))


main()
