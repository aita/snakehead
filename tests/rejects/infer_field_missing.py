# error: 9:12: Ship has no attribute speed
# A field the class does not have keeps its message where its __init__ is inferred.
class Ship:
    def __init__(self, name):
        self.name = name


def describe(s: Ship) -> int:
    return s.speed


def main() -> None:
    print(describe(Ship("Ark")))


if __name__ == "__main__":
    main()
