"""None and an object compared inside a container (a list's in, index(), count(), remove() and
==, a dataclass's Optional field): CPython calls the object's __eq__ with None, on either side
(None's own __eq__ answers NotImplemented), and so does Snakehead where its other is Any.
"""
from dataclasses import dataclass
from typing import Any, Optional


class K:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: Any) -> bool:
        print("  K.__eq__ of", self.v, "with None:", other is None)
        return other is None or (isinstance(other, K) and self.v == other.v)


@dataclass
class H:
    k: Optional[K]


def main() -> None:
    k = K(1)
    xs: list[Optional[K]] = [k, None]
    print(None in xs, xs.count(None), xs.index(None))
    ys: list[Optional[K]] = [None]
    ks: list[Optional[K]] = [k]
    print(k in ys, ys == ks, ks == ys)
    print(H(k) == H(None), H(None) == H(k), H(None) == H(None))
    zs: list[Optional[K]] = [K(2), None]
    zs.remove(None)
    print(len(zs), zs[0] is None)


main()
