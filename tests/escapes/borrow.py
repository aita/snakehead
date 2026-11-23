"""Escapes across modules: what a function of another module keeps escapes, what it
borrows does not (keeper.py)."""
from keeper import Box, Shelf, peek


def main() -> None:
    shelf = Shelf()
    a = Box(1)
    print(peek(a))
    b = Box(2)
    shelf.keep(b)
    print(len(shelf.boxes))


if __name__ == "__main__":
    main()
