# SPDX-License-Identifier: MIT
# A frozen dataclass of an object with its own __hash__ and __eq__, in sets and dicts: the methods run
# as in CPython, in a set too; its class needs no __repr__.
from dataclasses import dataclass

LOG: list[str] = []


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        LOG.append(f"eq{self.n}")
        return isinstance(other, K) and self.n == other.n

    def __hash__(self) -> int:
        LOG.append(f"hash{self.n}")
        return 1


@dataclass(frozen=True)
class F:
    k: K


@dataclass(frozen=True)
class G:
    n: int
    f: F


def main() -> None:
    a = K(1)
    b = K(2)
    s = {F(a), F(b)}
    print(len(s), LOG)
    LOG.clear()
    d = {F(a): 1, F(b): 2}
    print(len(d), LOG)
    LOG.clear()
    print(s == {F(b)}, LOG)
    LOG.clear()
    print(len({F(a), F(b)}), LOG)
    LOG.clear()
    print({F(a), F(b)} == {F(b)}, LOG)
    LOG.clear()
    print(F(a) in s, F(b) in {F(a)}, LOG)
    many = {G(i, F(a)) for i in range(2000)}   # (each hash is its own: no walk over the others)
    print(len(many), G(3, F(a)) in many, G(-1, F(a)) in many)


main()
