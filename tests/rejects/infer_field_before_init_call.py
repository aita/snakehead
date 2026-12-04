# error: 11:12: the type of Ship.name is not known yet here (Ship.__init__'s parameter name has no hint and no call before this use fills it): annotate name in Ship.__init__
# The field exists: its type is still a placeholder where describe reads it, since
# describe is checked before main, whose call of Ship() fills __init__'s parameters.
class Ship:
    def __init__(self, name, speed):
        self.name = name
        self.speed = speed


def describe(s: Ship) -> str:
    return s.name


def main() -> None:
    s = Ship("Ark", 3)
    print(describe(s), s.speed)


if __name__ == "__main__":
    main()
