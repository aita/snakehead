"""Makes a world of units: world imports units, which imports world back."""
from cyclepkg.world import World


def main() -> None:
    w = World()
    w.spawn("ant")
    w.spawn("bee")
    print(w.names())


if __name__ == "__main__":
    main()
