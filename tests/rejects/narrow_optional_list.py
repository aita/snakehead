# error: 6:29: narrow() of a list[int] | None with list is not supported yet
from snakehead.types import narrow


def f(x: list[int] | None) -> int:
    return len(narrow(list, x))
