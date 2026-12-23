"""Sets of 50,000 objects known by identity, by their __hash__ and by their fields: a hash all of
them share would take minutes."""

import time
from dataclasses import dataclass


class Known:
    def __init__(self, n: int) -> None:
        self.n = n


@dataclass(frozen=True)
class Fields:
    n: int


class Hashed:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return hash(self.n)

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Hashed) and o.n == self.n


def main() -> None:
    n = 50000
    start = time.perf_counter()
    items = [Known(i) for i in range(n)]
    known = {k for k in items}
    fields = {Fields(i % 40000) for i in range(n)}
    hashed = {Hashed(i % 30000) for i in range(n)}
    keys = {k: k.n for k in items}
    print(len(known), len(fields), len(hashed), len(keys))
    print(Fields(3) in fields, Hashed(3) in hashed, Known(3) in known)
    print(all(k in known for k in keys), time.perf_counter() - start < 20)


main()
