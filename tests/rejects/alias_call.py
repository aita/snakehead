# error: 11:9: Target is a type alias: it can only be used in annotations (call Ship itself)
class Ship:
    def __init__(self) -> None:
        self.x = 1


Target = Ship


def main() -> None:
    t = Target()
    print(t.x)


if __name__ == "__main__":
    main()
