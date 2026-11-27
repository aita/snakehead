# expect: TypeError: vars() of a 'Packed', a dataclass with slots=True or deriving from one
# expect-line: 20
"""section 6: vars() of a slots=True instance, its class known only at run time: CPython's
answer leaves the slots out (or raises TypeError), so compiled code faults."""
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
