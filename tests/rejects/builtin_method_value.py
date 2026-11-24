# error: 5:15: the built-in str as a value (or its methods, str.name) is not supported here
from collections.abc import Callable

def f(hs: list[Callable[[str], str]]) -> None:
    hs.append(str.title)
