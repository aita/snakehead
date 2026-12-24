"""A module that names slice in annotations only; `range(*t)` of a tuple of ints."""


class Row:
    def __init__(self, d: list[int]) -> None:
        self.d = d

    def __getitem__(self, k: slice) -> list[int]:
        return self.d[k]


def pick(k: "slice", xs: str) -> str:
    return xs[k]


def main() -> None:
    r = Row([1, 2, 3])
    print(r[1:], r[::-1], r[5:])
    pair = (2, 5)
    for i in range(*pair):
        print(i, end=" ")
    print([j for j in range(*(6, 0, -2))])


main()
