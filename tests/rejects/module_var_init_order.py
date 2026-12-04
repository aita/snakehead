# error: 9:1: Player.__init__() reads module variable REGISTRY, which is assigned only later
class Player:
    def __init__(self, name: str) -> None:
        self.name = name
        REGISTRY.append(self)


# CPython raises NameError here: Player.__init__ reads REGISTRY, assigned below
HERO = Player("hero")
REGISTRY: list[Player] = []


def main() -> None:
    print(len(REGISTRY), HERO.name)


if __name__ == "__main__":
    main()
