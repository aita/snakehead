# error: 6:1: this overload gives a tuple[int, int], which an Any the implementation returns cannot be read back as
from typing import Any, overload


@overload
def pick(n: int) -> tuple[int, int]: ...
@overload
def pick(n: str) -> str: ...
def pick(n: int | str) -> Any:
    if isinstance(n, int):
        return n
    return n


def main() -> None:
    print(pick("a"))


if __name__ == "__main__":
    main()
