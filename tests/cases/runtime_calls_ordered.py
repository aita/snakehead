# A comparison or a lookup that runs the program's __eq__ or __hash__ is ordered as a call is: what
# stands before it in the expression is read before (C++ compilers choose otherwise).
LOG = [1]


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        LOG[0] = LOG[0] * 3 + 1
        return isinstance(other, K) and self.x == other.x

    def __hash__(self) -> int:
        LOG[0] = LOG[0] * 5 + 2
        return self.x % 2


def both(a: int, b: bool) -> int:
    return a * 2 + int(b)


def main() -> None:
    d = {K(1): 1, K(3): 2}
    e = {K(1): 1, K(3): 2}
    print(LOG)
    LOG[0] += 1 if d == e else 0
    print("a", LOG)
    LOG[0] += int(d == e)
    print("b", LOG)
    print("c", both(LOG[0], d == e), LOG)
    print("d", LOG[0] + (1 if d == e else 0), LOG)
    LOG[0] += 1 if K(1) in d else 0
    print("e", LOG)
    LOG[0] += d.get(K(3), 0)
    print("f", LOG)
    print("g", LOG[0] + d[K(3)], LOG)
    LOG[0] += len({K(5), K(7)})
    print("h", LOG)
    LOG[0] += len({K(5): 1})
    print("i", LOG)
    LOG[0] += len(d.copy() | e)
    print("j", LOG)
    xs = [K(1), K(2)]
    LOG[0] += xs.count(K(2))
    print("k", LOG)
    LOG[0] += 1 if xs == [K(1), K(2)] else 0
    print("l", LOG)
    LOG[0] += 1 if (1, K(2)) == (1, K(2)) else 0
    print("m", LOG)
    LOG[0] += d.setdefault(K(9), 4) + d.pop(K(9))
    print("n", LOG)
    LOG[0] += 1 if set(d) == set(e) else 0
    print("o", LOG)


main()
