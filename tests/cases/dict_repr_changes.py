"""A __repr__ that changes the dict being shown: its entries are walked one after another, as in CPython."""

from __future__ import annotations


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        if self.n == 1:
            ds["b"] = K(5)
            di[7] = K(6)
        if self.n == 2:
            ds.pop("a", None)
            di.clear()
            di[9] = K(8)
        return f"K{self.n}"


ds: dict[str, K] = {"a": K(1)}
di: dict[int, K] = {1: K(1), 2: K(2), 3: K(3)}
print(ds)
print(di)
print(f"{ds} {di!r}")
ds = {"a": K(2), "c": K(4)}
print(str(ds), [ds])
