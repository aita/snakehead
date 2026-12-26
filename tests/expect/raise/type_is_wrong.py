# expect: TypeError: is_short() gave False for a value of its TypeIs[str]
# expect-line: 13
"""A function whose result is a TypeIs[T] is not believed alone: a call that narrows is followed by the test, and where the two
differ it raises TypeError. CPython runs no test, and goes on."""
from typing import TypeIs


def is_short(x: object) -> TypeIs[str]:
    return isinstance(x, str) and len(x) < 4


def f(x: int | str) -> str:
    if is_short(x):
        return x + "!"
    return str(x + 1)


def main() -> None:
    print(f(1), f("abc"))
    print(is_short("long text"))
    print(f("long text"))


main()
