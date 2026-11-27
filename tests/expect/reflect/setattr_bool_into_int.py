# expect: TypeError: field 'hp' of 'Drone' does not take a value of type bool
# expect-line: 14
"""R4, section 6: a bool into an int field (isinstance(True, int) holds, but it would print
as True where compiled code would hold 1): a TypeError fault."""


class Drone:
    def __init__(self) -> None:
        self.hp = 3


def main() -> None:
    d = Drone()
    setattr(d, "h" + "p", True)
    print(d.hp)


if __name__ == "__main__":
    main()
