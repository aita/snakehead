# error: 6:11: comparing list[int] and list[str] is not supported
"""< between lists of different item types: CPython's TypeError at the first items, mypy rejects it."""


def main(a: list[int], b: list[str]) -> None:
    print(a < b)


main([1], ["a"])
