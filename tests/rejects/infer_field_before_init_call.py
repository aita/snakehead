# error: 11:12: the type of Ship.name is not known yet here (Ship.__init__'s parameter name has no hint and no call before this use fills it): annotate name in Ship.__init__
# The field exists, but nothing in the program makes a Ship, whose call would fill __init__'s
# parameters, and so the field's type (made later in the program: tests/infer/made_later.py).
class Ship:
    def __init__(self, name, speed):
        self.name = name
        self.speed = speed


def describe(s: Ship) -> str:
    return s.name


def main() -> None:
    ships: list[Ship] = []
    print([describe(s) for s in ships])


if __name__ == "__main__":
    main()
