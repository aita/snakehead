# error: 5:10: Callable needs its type arguments
from collections.abc import Callable


def f(g: Callable) -> int:
    return 1


def main() -> None:
    print(f(main))


if __name__ == "__main__":
    main()
