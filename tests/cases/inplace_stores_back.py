# x.s op= t stores the set it changed back, where an __eq__ gave the field or the variable another.
from collections.abc import Callable


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return 1

    def __eq__(self, o: object) -> bool:
        if ACT:
            ACT.pop()()
        return isinstance(o, K) and self.x == o.x


class H:
    def __init__(self) -> None:
        self.s = {K(1), K(2)}
        self.d = {K(1): 1}


ACT: list[Callable[[], None]] = []
G = {K(1), K(2)}


def swap() -> None:
    global G
    G = {K(9)}


def main() -> None:
    global G
    h = H()

    def field() -> None:
        h.s = {K(9)}
        h.d = {K(8): 8}

    ACT.append(field)
    h.s |= {K(3)}
    print(len(h.s))
    ACT.append(field)
    h.s -= {K(3), K(1)}
    print(len(h.s))
    ACT.append(field)
    h.s &= {K(3), K(1)}
    print(len(h.s))
    h.s = {K(1), K(4)}
    ACT.append(field)
    h.s ^= {K(3), K(1)}
    print(len(h.s))
    ACT.append(field)
    h.d.update({K(3): 3})
    print(len(h.d))
    ACT.append(swap)
    G |= {K(3)}
    print(len(G))
    ACT.append(swap)
    G -= {K(3)}
    print(len(G))


main()
