# error: 15:14: sorted() of a set[K] is not supported yet
"""sorted() of a set of objects: as of a list of them, not by their addresses."""


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, o: "K") -> bool:
        return self.n < o.n


def main() -> None:
    s = {K(3), K(1)}
    for k in sorted(s):
        print(k.n)


if __name__ == "__main__":
    main()
