# expect: IndexError
# expect-line: 28
# expect-cpython: IndexError
"""x in xs calls each element's __eq__: this one pops the list being indexed, so the
index after the test is out of range, as in CPython."""


class Item:
    def __init__(self, n: int, owner: list["Item"]) -> None:
        self.n = n
        self.owner = owner

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Item):
            return NotImplemented
        self.owner.pop()
        return False


def main() -> None:
    xs: list[Item] = []
    xs.append(Item(1, xs))
    xs.append(Item(2, xs))
    xs.append(Item(3, xs))
    probe = Item(9, xs)
    found = probe in xs
    print(found, len(xs))
    print(xs[2].n)


if __name__ == "__main__":
    main()
