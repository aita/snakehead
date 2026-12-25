"""e.__notes__ is the exception's list itself: what is appended to it is among its notes."""


def main() -> None:
    e = ValueError("a")
    e.add_note("n")
    e.__notes__.append("z")
    held = e.__notes__
    e.add_note("m")
    print(e.__notes__, held, held is e.__notes__)
    held.clear()
    print(e.__notes__)


if __name__ == "__main__":
    main()
