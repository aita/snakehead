# error: 12:1: helper() reads module variable LATE, which is assigned only later in the module's top
from collections.abc import Callable


def helper() -> int:
    return len(LATE)


CALLBACKS: list[Callable[[], int]] = [helper]
# CPython raises NameError here: the call of the function value runs helper(), which reads
# LATE (making the list only took helper's value)
S: int = CALLBACKS[0]()
LATE: list[int] = [3]


def main() -> None:
    print(S)


if __name__ == "__main__":
    main()
