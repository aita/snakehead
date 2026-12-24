# d.pop(k, None) looks k up as d.pop(k) does: no __hash__ of an empty dict's, an __eq__ that changes the dict.
from collections.abc import Callable


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        print("hash", self.x, end="; ")
        return 1

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, K):
            return False
        print("eq", self.x, other.x, end="; ")
        if ACT:
            ACT.pop()()
        return self.x == other.x


ACT: list[Callable[[], None]] = []


def main() -> None:
    d: dict[K, int] = {}
    print(d.pop(K(1), None), d.pop(K(1), 5))
    d = {K(1): 1, K(2): 2, K(3): 3}
    print(d.pop(K(2), None), d.pop(K(2), None), len(d))

    def grow() -> None:
        for i in range(10, 20):
            d[K(i)] = i

    ACT.append(grow)
    print(d.pop(K(3), None), len(d))

    def empty() -> None:
        d.clear()

    ACT.append(empty)
    print(d.pop(K(15), None), len(d))


main()
