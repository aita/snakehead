"""A set hashes an element once an operation and compares it with those of its hash only, never
with itself; a __hash__ or an __eq__ that raises leaves the set as it was."""


class K:
    """a key whose __hash__ and __eq__ show, and may raise"""

    def __init__(self, n: int, h: int) -> None:
        self.n = n
        self.h = h

    def __hash__(self) -> int:
        print("hash", self.n)
        if self.h == 99:
            raise ValueError("no hash")
        return self.h

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, K):
            return False
        print("eq", self.n, other.n)
        if self.n + other.n == 100:
            raise KeyError("no eq")
        return self.n == other.n


def main() -> None:
    s: set[K] = set()
    a, b, c = K(1, 5), K(2, 5), K(3, 13)
    for k in [a, b, c, a, K(1, 5)]:
        s.add(k)
        print(len(s))
    print(a in s, K(2, 5) in s, K(7, 7) in s)
    s.discard(b)
    s.discard(K(3, 13))
    print(len(s))
    try:
        s.add(K(4, 99))
    except ValueError as e:
        print("VE", e)
    print(len(s))
    try:
        s.add(K(99, 5))
    except KeyError as e:
        print("KE", e)
    print(len(s))
    try:
        s.remove(K(5, 5))
    except KeyError as e:
        print("gone", type(e).__name__)
    try:
        print(K(99, 5) in s)
    except KeyError as e:
        print("KE", e)
    t = {a, K(8, 6)}
    u = s | t
    print(len(u), len(s & t), len(t - s), len(s ^ t))


main()
