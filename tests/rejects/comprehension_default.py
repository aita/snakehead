# error: 4:27: a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs and every call shares
"""A list comprehension as a default."""

def total(xs: list[int] = [i for i in range(3)]) -> int:
    return sum(xs)


def main() -> None:
    print(total())


if __name__ == "__main__":
    main()
