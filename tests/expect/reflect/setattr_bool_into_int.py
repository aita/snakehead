# expect: TypeError: field 'hp' of 'Drone' takes int, not bool
# expect-line: 14
"""SPEC.md 4.3 row 21 (R4): a bool into an int field (isinstance(True, int) holds, but it
would print as True where compiled code would hold 1): TypeError, where CPython stores it."""


class Drone:
    def __init__(self) -> None:
        self.hp = 3


def main() -> None:
    d = Drone()
    setattr(d, "h" + "p", True)
    print(d.hp)


if __name__ == "__main__":
    main()
