# error: 5:34: a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs and every call shares
"""A set default of a method."""

class Bag:
    def size(self, s: set[int] = {1}) -> int:
        return len(s)


def main() -> None:
    print(Bag().size())


if __name__ == "__main__":
    main()
