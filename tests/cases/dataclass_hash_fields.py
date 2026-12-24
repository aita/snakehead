# Keys and elements hashed by a generated __hash__, of fields of several types.
from dataclasses import dataclass
from enum import Enum


class C(Enum):
    A = 1
    B = 2


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        LOG.append(1000 + self.x)
        return self.x % 2

    def __eq__(self, o: object) -> bool:
        if isinstance(o, K):
            LOG.append(self.x * 100 + o.x)
            return self.x == o.x
        return False


LOG: list[int] = []


@dataclass(frozen=True)
class P:
    k: K
    n: int
    s: str
    t: tuple[int, str]
    b: bool


@dataclass(frozen=True)
class T:
    x: int
    k: K


@dataclass(frozen=True)
class N:
    p: T


@dataclass(frozen=True)
class S:
    p: P


def main() -> None:
    d = {P(K(i), i, str(i), (i, "a"), i > 2): i for i in range(10)}
    print(LOG)
    LOG.clear()
    print(d[P(K(3), 3, "3", (3, "a"), True)], LOG)
    LOG.clear()
    t = {T(i, K(i % 3)): i for i in range(12)}
    print(len(t), LOG)
    LOG.clear()
    n = {N(T(i, K(i % 3))): i for i in range(9)}
    print(len(n), LOG)
    LOG.clear()
    s = {S(p) for p in d}
    print(len(s), LOG)
    LOG.clear()


main()
