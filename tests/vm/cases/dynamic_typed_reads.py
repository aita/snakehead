# snakehead: mode=python
"""Typed fields and results read by dynamic code: each value as CPython
shows it."""


class Box:
    def __init__(self) -> None:
        self.ints: list[int] = [1, 2]
        self.floats: list[float] = [1.5]
        self.flags: list[bool] = [True]
        self.names: list[str] = ["a"]
        self.pair: tuple[int, str] = (1, "b")
        self.table: dict[str, object] = {"k": 1}

    def items(self) -> list[int]:
        return self.ints


def show(b):
    print(b.ints, b.floats, b.flags, b.names, b.pair, b.table)
    print(b.items(), len(b.ints), b.ints[0] + b.items()[1], b.floats[0] * 2)
    for x in b.names:
        print(x, b.flags[0])


show(Box())
