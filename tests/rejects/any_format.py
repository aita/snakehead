# error: 6:16: narrowed before formatting it
from typing import Any


def f(x: Any) -> str:
    return f'<{x}>'


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
