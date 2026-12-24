# error: 6:19: narrow() takes one class by its name
from snakehead.types import narrow


def f(v: int | str | None) -> int | str:
    return narrow(int | str, v)
