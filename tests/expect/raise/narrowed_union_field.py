# expect: ValueError: caught TypeError: field 'v' of 'Box': expected int, got str
"""SPEC.md 4.3 row 10: a union field narrowed by isinstance(), changed by a call before it is read
again (Python's typing does not see the call; CPython would go on with the str): a catchable
TypeError where it is read (snakehead::narrowed_member)."""


class Box:
    def __init__(self) -> None:
        self.v: int | str = 1

    def change(self) -> int:
        self.v = "text"
        return 0


def main() -> None:
    b = Box()
    if isinstance(b.v, int):
        n = b.change()
        try:
            print(b.v + n)
        except TypeError as e:
            raise ValueError("caught TypeError: " + str(e))


if __name__ == "__main__":
    main()
