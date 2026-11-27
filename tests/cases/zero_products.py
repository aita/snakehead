"""Products with the literal 0 (a null pointer constant in C++, which also converts to a str or a
list handle): of a list element, a local, a field, on either side."""


class Counter:
    def __init__(self, n: int) -> None:
        self.n = n


def total(xs: list[int]) -> int:
    t = xs[0] * 0
    for x in xs:
        t = t + x
    return t


def main() -> None:
    xs = [3, 4, 5]
    n = 7
    c = Counter(9)
    print(total(xs), xs[1] * 0, 0 * xs[2], n * 0, 0 * n, c.n * 0, 0 * c.n)
    print("ab" * 0 == "", len([1] * 0))


if __name__ == "__main__":
    main()
