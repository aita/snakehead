"""An __exit__ -> Literal[True] swallows every exception: the code after its with runs. One ->
Literal[False] swallows none."""
from typing import Literal


class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> Literal[True]:
        return True


class Loud:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> Literal[False]:
        print("out")
        return False


def after() -> int:
    y = 1
    with Quiet():
        y = int("a")
        return 5
    return y + 1


def narrowed() -> str:
    x: int | None = None
    with Quiet():
        print(int("b"))
        x = 1
    return "none" if x is None else str(x + 1)


def loud(text: str) -> int:
    with Loud():
        return int(text)


print(after(), narrowed(), loud("3"))
try:
    loud("c")
except ValueError as e:
    print(e)
