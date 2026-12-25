# error: 9:16: the type of Ship.speed is not known yet here (Ship.__init__'s parameter speed has no hint and no call before this use fills it): annotate speed in Ship.__init__
# As infer_field_before_init_call.py, with the fields assigned by a tuple target.
class Ship:
    def __init__(self, name, speed):
        self.name, self.speed = name, speed


def describe(s: Ship) -> str:
    return str(s.speed)


def main() -> None:
    ships: list[Ship] = []
    print([describe(s) for s in ships])


if __name__ == "__main__":
    main()
