# SPDX-License-Identifier: MIT
# popitem() of a dict from the __eq__ of a key that is looked up in it: the search starts again, as
# CPython's, and does not read the entry that is gone.
D: dict["K", str] = {}
LOG: list[str] = []


class K:
    def __init__(self, n: int, h: int, pops: int) -> None:
        self.n = n
        self.h = h
        self.pops = pops

    def __hash__(self) -> int:
        LOG.append(f"hash {self.n}")
        return self.h

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, K):
            return False
        LOG.append(f"{self.n} == {other.n}")
        if self.pops > 0:
            self.pops -= 1
            key, value = D.popitem()
            LOG.append(f"popped {key.n} {value}")
        return self.n == other.n


def fill(n: int, pops: int) -> None:
    D.clear()
    for i in range(n):
        D[K(i, i // 3, 0)] = "v" * i
    for key in D:
        key.pops = pops
    LOG.clear()


def main() -> None:
    for pops in range(4):
        for wanted in (0, 2, 3, 5, 7):
            fill(6, pops)
            found = D.get(K(wanted, wanted // 3, 0), "none")
            print(pops, wanted, found, len(D), LOG)
            fill(6, pops)
            D[K(wanted, wanted // 3, 0)] = "new"
            print([k.n for k in D], list(D.values()), LOG)
    # an entry pushed at a position that popitem() gave back
    e: dict[tuple[str, int], int] = {}
    for step in range(200):
        e[(str(step % 17), step % 5)] = step
        if step % 3 == 0:
            print(e.popitem(), len(e), (str(step % 11), step % 5) in e)


main()
