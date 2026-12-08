# expect: TypeError: field 'v' of 'Box': expected int | str, got NoneType
"""SPEC.md 4.3 row 10: a union field narrowed to some of its members (`is not None`), set to None
by a call, then passed on as those members: a TypeError where it is read (snakehead::union_cast)."""


class Box:
    def __init__(self) -> None:
        self.v: int | str | None = 1

    def clear(self) -> None:
        self.v = None


def show(x: int | str) -> None:
    print(x)


def main() -> None:
    b = Box()
    if b.v is not None:
        b.clear()
        show(b.v)


if __name__ == "__main__":
    main()
