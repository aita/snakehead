# error: 23:12: has is claimed @noraise (line 21), but this may raise ValueError
from snakehead.pragma import noraise


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, K) and other.n == self.n

    def __hash__(self) -> int:
        return self.n


class K2(K):
    def __hash__(self) -> int:
        raise ValueError("no hash")


@noraise
def has(d: dict[K, int], b: K) -> bool:
    return b in d
