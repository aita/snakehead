# error: 6:5: Actor.act is never called in the program, and modules in [exports] of snakehead.toml lists it for a host: its callers are not here, so it needs written hints
class Actor:
    def __init__(self) -> None:
        self.n = 1

    def act(self, by):
        self.n += by


def main() -> None:
    print(Actor().n)


if __name__ == "__main__":
    main()
