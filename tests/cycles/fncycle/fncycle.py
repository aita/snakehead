"""A cycle closed only by an import inside a function: game imports rules at its top,
rules imports game in clamp(), which runs it (already initialised) at the first call."""
import game


def main() -> None:
    print(game.score(1))
    print(game.score(7))


if __name__ == "__main__":
    main()
