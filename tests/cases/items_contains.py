# (k, v) in d.items() looks k up and compares the value.
class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        print("hash", self.x, end="; ")
        return self.x % 3

    def __eq__(self, other: object) -> bool:
        print("eq", self.x, end="; ")
        return isinstance(other, K) and self.x == other.x


def main() -> None:
    d = {K(i): i for i in range(5)}
    print()
    print((K(4), 4) in d.items(), (K(4), 5) in d.items(), (K(9), 1) in d.items(), (K(1), 1) not in d.items())
    print(K(4) in d.keys(), 3 in d.values())
    e = {1: 2, 3: 4}
    print((1, 2) in e.items(), (3, 5) in e.items())
    f = {(1, "a"): [1]}
    print(((1, "a"), [1]) in f.items())


main()
