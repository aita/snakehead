# error: 6:11: unsupported operand types tuple[int, ...] and tuple[str]
"""tuple[int, ...] + a tuple of strs: a tuple of a union, which Snakehead does not make yet."""


def main(t: tuple[int, ...]) -> None:
    print(t + ("a",))


main((1,))
