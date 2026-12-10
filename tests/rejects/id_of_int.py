# error: 6:11: id() of int is not supported yet
"""id() of a value with no heap object of its own (an int): not supported yet (SPEC.md 3.6 N9)."""


def main(n: int) -> None:
    print(id(n))


main(3)
