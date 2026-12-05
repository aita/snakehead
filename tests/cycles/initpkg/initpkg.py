"""A package whose __init__.py is in an import cycle: game's __init__.py imports helpers,
which imports the package back and reads game.VERSION when its function runs."""
import game
import helpers


def main() -> None:
    print(game.title())
    print(helpers.banner())


if __name__ == "__main__":
    main()
