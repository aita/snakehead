# A dataclass key whose field's class has no __repr__: the KeyError needs no text of it.
from dataclasses import dataclass


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x

    def __eq__(self, o: object) -> bool:
        return isinstance(o, K) and self.x == o.x


@dataclass(frozen=True)
class P:
    k: K
    n: int


def main() -> None:
    d = {P(K(1), 1): 1}
    try:
        print(d[P(K(2), 1)])
    except KeyError as e:
        print("KeyError")
    print(d[P(K(1), 1)])


main()
