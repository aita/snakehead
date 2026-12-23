# A key's __eq__ that takes items out of the dict, or adds to it, while it is looked up.
from collections.abc import Callable

D: list["dict[K, int]"] = []
DO: list[Callable[[], None]] = []


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __repr__(self) -> str:
        return f"K{self.x}"

    def __eq__(self, other: object) -> bool:
        print("eq", self.x, end="; ")
        if DO:
            DO.pop()()
        return isinstance(other, K) and self.x == other.x

    def __hash__(self) -> int:
        return 1


def pop() -> None:
    print("pop", D[0].popitem(), end="; ")


def pop_all() -> None:
    while D[0]:
        pop()


def add() -> None:
    D[0][K(50 + len(D[0]))] = 0


def pop_add() -> None:
    pop()
    add()


def pops_adds() -> None:
    pop_all()
    add()
    add()


def drop_first() -> None:
    for k in D[0]:
        del D[0][k]
        break


def garbage() -> None:
    xs = [[str(i)] for i in range(20000)]
    print(len(xs), end="; ")


def main() -> None:
    for act in [pop, pop_all, add, pop_add, pops_adds, drop_first, garbage]:
        for x in [1, 3, 9]:
            d = {K(1): 1, K(2): 2, K(3): 3}
            print()
            D[:] = [d]
            DO[:] = [act]
            print(d.get(K(x)), d)
            DO[:] = [act]
            d[K(x)] = 7
            print(d)


main()
