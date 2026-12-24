# SPDX-License-Identifier: MIT
# a < b where b's class derives from a's: CPython calls b's mirrored method first (b.__gt__(a)), even
# one its class only inherits. So do sort(), sorted(), min(), max(), bisect and heapq.
import bisect
import heapq


class Version:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "Version") -> bool:
        print("lt", self.n, other.n)
        return self.n < other.n

    def __gt__(self, other: "Version") -> bool:
        print("gt", self.n, other.n)
        return self.n > other.n

    def __le__(self, other: "Version") -> bool:
        return self.n <= other.n

    def __ge__(self, other: "Version") -> bool:
        return self.n > other.n   # (not the mirror of <=)


class Same(Version):
    pass


class Dev(Version):   # before every release
    def __lt__(self, other: Version) -> bool:
        return not isinstance(other, Dev) or self.n < other.n

    def __gt__(self, other: Version) -> bool:
        return isinstance(other, Dev) and self.n > other.n


class Nightly(Dev):
    pass


class Alone:   # nothing derives from it: its own method, and nothing asked
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "Alone") -> bool:
        return self.n < other.n

    def __gt__(self, other: "Alone") -> bool:
        return self.n > other.n


def made(n: int, dev: bool) -> Version:
    print("made", n)
    return Dev(n) if dev else Version(n)


def shown(vs: list[Version]) -> str:
    return " ".join(f"{type(v).__name__}{v.n}" for v in vs)


def main() -> None:
    v, d, s, n = Version(1), Dev(2), Same(3), Nightly(4)
    print(v < d, v > d, d < v, d > v)
    print(v < s, s < v, v > s, s > v)
    print(v <= Same(1), Same(1) <= v, v >= Same(1), Same(1) >= v)
    print(d < n, n < d, d > n, n > d, s < d, d < s)
    print(made(1, False) < made(2, True), made(3, True) < made(2, False))
    vs = [Version(3), Dev(5), Version(1), Dev(2), Nightly(4), Version(2)]
    print(shown(sorted(vs)))
    print(shown(sorted(vs, reverse=True)))
    print(min(vs).n, max(vs).n, min(vs[0], vs[1]).n, max(vs[0], vs[1]).n)
    heap: list[Version] = []
    for x in vs:
        heapq.heappush(heap, x)
    print(shown(heap))
    print(shown([heapq.heappop(heap) for _ in vs]))
    vs.sort()
    print(bisect.bisect_left(vs, Version(2)), bisect.bisect_right(vs, Dev(4)))
    print(Alone(1) < Alone(2), Alone(1) > Alone(2))


main()
