# error: 8:28: module variable PAIR read where the def or class statement runs (a default value): not supported yet; PAIR is Final, but only a Final of an int, float, bool or str is a constant yet, so a tuple is a variable here: write the tuple itself in the default
"""A Final tuple as a default (review): the error says only scalar Finals are constants yet."""

from typing import Final

PAIR: Final = (1, 2)

def f(p: tuple[int, int] = PAIR) -> int:
    return p[0] + p[1]


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
