# expect: TypeError: vars() argument must have __dict__ attribute
# expect-line: 21
"""SPEC.md 4.3 row 22: vars() of a slots=True instance, its class known only at run time:
CPython's answer leaves the slots out (or raises TypeError), so compiled code raises CPython's
TypeError."""
from dataclasses import dataclass


@dataclass
class Part:
    n: int = 1


@dataclass(slots=True)
class Packed(Part):
    m: int = 2


def show(p: Part) -> None:
    print(type(p).__name__)
    for k in vars(p):
        print(k)


def main() -> None:
    show(Part())
    show(Packed())


if __name__ == "__main__":
    main()
