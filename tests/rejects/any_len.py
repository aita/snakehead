# error: 6:16: narrowed before passing it to len()
from typing import Any


def f(x: Any) -> int:
    return len(x)


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
