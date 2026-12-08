# expect: TypeError: field 'speed' of 'Drone' takes float, not int
# expect-line: 15
"""SPEC.md 4.3 row 21 (R4): setattr() stores without converting. CPython would store the
int 3 into a float field, where it prints as 3, not 3.0, so compiled code raises TypeError;
reflect.set() converts on both sides."""


class Drone:
    def __init__(self) -> None:
        self.speed = 1.0


def main() -> None:
    d = Drone()
    setattr(d, "spe" + "ed", 3)
    print(d.speed)


if __name__ == "__main__":
    main()
