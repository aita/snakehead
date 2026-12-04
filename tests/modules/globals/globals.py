"""`global` in functions, methods, a generator and a nested function; `from m import x` of a
variable m rebinds copies its value at import time, as CPython does (tests/modules/globals)."""
import score
from score import HISTORY, NAME, SCORE, add, ticker

LOCAL = 1


def double() -> None:
    global LOCAL
    LOCAL = LOCAL * 2


def main() -> None:
    add(3)
    add(4)
    score.rename("hero")
    print(score.SCORE, SCORE, score.HISTORY, HISTORY, score.NAME, NAME)
    score.Board().reset()
    print(score.SCORE, score.HISTORY, HISTORY)
    print(list(ticker(3)), score.TICKS, score.counter(), score.TICKS)
    double()
    double()
    print(LOCAL)


if __name__ == "__main__":
    main()
