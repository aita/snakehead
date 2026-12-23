# An object's __hash__ is taken as it is in 64 bits, reduced above them.
class U:
    def __init__(self, a: int, b: int) -> None:
        self.a = a
        self.b = b

    def __hash__(self) -> int:
        return hash((self.a, self.b))

    def __eq__(self, o: object) -> bool:
        return isinstance(o, U) and self.a == o.a and self.b == o.b


class W:
    def __init__(self, h: int) -> None:
        self.h = h

    def __hash__(self) -> int:
        return self.h

    def __eq__(self, o: object) -> bool:
        return isinstance(o, W) and self.h == o.h


def main() -> None:
    print(hash(U(1, 2)))
    for h in [2**61, 2**61 - 1, 2**63 - 1, -(2**63), 2**63, 2**70 + 5, -(2**65), -1, -2]:
        print(hash(W(h)))

    d = {W(2**i): i for i in range(50, 80)}
    print(d[W(2**70)], d[W(2**63)], W(2**62) in d, len({W(-1), W(2**64)}), len({U(1, 2), U(1, 2)}))


main()
