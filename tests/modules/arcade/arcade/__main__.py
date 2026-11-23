"""The package's entry point. The last line reads past the board's end: an IndexError
fault in board.py."""
from arcade.rules import Move

from . import rules
from .board import Board


def main() -> None:
    b = Board()
    print(rules.walk(b, [Move.RIGHT, Move.DOWN, Move.DOWN, rules.Move.RIGHT]))
    print(b.get(0, 1), b.get(2, 2), b.score())
    print(b.get(4, 0))


if __name__ == "__main__":
    main()
