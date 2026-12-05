"""Fields that hold pairs and tuples of value structs (a frozen dataclass of ints: no base
class in snakehead's namespace) inside a union or another tuple (tuple[Reg, Reg] | None,
tuple[tuple[Reg, Reg], int], tuple[tuple[Reg, Reg], int, int]): the collector's trace of the variant and of the outer tuple
must find the pair's and the tuple's overloads, declared after them."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Reg:
    kind: int
    index: int


class Move:
    def __init__(self) -> None:
        self.pair: tuple[Reg, Reg] | None = None
        self.nested: tuple[tuple[Reg, Reg], int] = ((Reg(0, 0), Reg(1, 1)), 0)
        self.triple: tuple[Reg, Reg, Reg] | None = None
        # a pair inside a tuple of three (the tuple's trace finds the pair's)
        self.wide: tuple[tuple[Reg, Reg], int, int] = ((Reg(0, 0), Reg(0, 1)), 0, 0)

    def assign(self, src: Reg, dst: Reg) -> None:
        self.pair = (src, dst)
        self.nested = ((dst, src), self.nested[1] + 1)
        self.triple = (src, dst, src)
        self.wide = ((src, dst), self.wide[1] + 1, src.index)


def main() -> None:
    moves: list[Move] = []
    for i in range(50):
        m = Move()
        if i % 2 == 0:
            m.assign(Reg(1, i), Reg(2, i + 1))
        moves.append(m)
    total = 0
    for m in moves:
        p = m.pair
        if p is not None:
            total += p[0].index + p[1].index
        total += m.nested[0][1].index + m.nested[1]
        total += m.wide[0][0].kind + m.wide[1] + m.wide[2]
        t = m.triple
        if t is not None:
            total += t[2].kind
    print(total)
    first = moves[0].pair
    if first is not None:
        print(first[0], first[1])


if __name__ == "__main__":
    main()
