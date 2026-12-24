# SPDX-License-Identifier: MIT
# An __eq__ that changes the set its element is looked up in, added to or taken from.
class K:
    def __init__(self, n: int, act: int) -> None:
        self.n = n
        self.act = act

    def __hash__(self) -> int:
        return 7

    def __eq__(self, o: object) -> bool:
        LOG.append(self.n)
        if not isinstance(o, K):
            return False
        if self.act == 1:
            self.act = 0
            S.clear()
            S.add(K(9, 0))
            return True
        if self.act == 2:
            self.act = 0
            S.discard(self)
            S.add(K(8, 0))
            return True
        return self.n == o.n


S: set[K] = set()
LOG: list[int] = []


def main() -> None:
    for act in range(3):
        for wanted in (9, 8, 1, 5):
            for how in range(3):
                S.clear()
                S.add(K(1, act))
                LOG.clear()
                r = "-"
                if how == 0:
                    r = str(K(wanted, 0) in S)
                elif how == 1:
                    S.add(K(wanted, 0))
                else:
                    S.discard(K(wanted, 0))
                print(act, wanted, how, r, len(S), LOG)


main()
