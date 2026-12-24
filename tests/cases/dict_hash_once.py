# SPDX-License-Identifier: MIT
"""How often a dict runs a key's __hash__ and __eq__: once a lookup, not when its table grows, and __eq__ for
an equal hash alone."""
from __future__ import annotations


class Key:
    def __init__(self, n: int, log: list[str]) -> None:
        self.n = n
        self.log = log

    def __hash__(self) -> int:
        self.log.append(f"h{self.n}")
        return self.n % 100

    def __eq__(self, other: object) -> bool:
        self.log.append(f"e{self.n}")
        return isinstance(other, Key) and self.n == other.n


class Sum:
    def __init__(self) -> None:
        self.total = 0


def shown(log: list[str]) -> str:
    out = " ".join(log)
    log.clear()
    return out


def main() -> None:
    log: list[str] = []
    d: dict[Key, int] = {}
    k = Key(3, log)
    d[k] = 1
    print("store", shown(log))
    s = Sum()
    s.total += d[k]
    print("read", s.total, shown(log))
    d[k] += 1
    print("in place", d[k], shown(log))
    print("equal key", d[Key(3, log)], shown(log))
    print("same hash", Key(103, log) in d, shown(log))
    print("other hash", Key(11, log) in d, shown(log))
    for i in range(20, 60):
        d[Key(i, log)] = i
    print("grown", len(d), shown(log))
    print(d.setdefault(Key(3, log), 9), d.setdefault(Key(4, log), 9), shown(log))
    print(d.get(Key(5, log), -1), d.pop(k), shown(log))
    del d[Key(20, log)]
    print(len(d), shown(log))
    pairs: dict[tuple[int, str], int] = {(i, str(i)): i for i in range(30)}
    print(pairs[(7, "7")], (7, "8") in pairs, pairs.pop((3, "3")), len(pairs))
    none: dict[Key, int] = {}
    print("empty", k in none, shown(log))


if __name__ == "__main__":
    main()
