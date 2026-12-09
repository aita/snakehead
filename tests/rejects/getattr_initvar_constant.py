# error: 18:11: iv is an InitVar of P, not a field: it is answered by name only at run time
"""getattr() of an InitVar with a constant name (review): CPython finds the InitVar's class
default; the compiler answers an InitVar by name only with a computed name (SPEC.md 4.3 row 19)."""
from dataclasses import InitVar, dataclass


@dataclass
class P:
    x: int
    iv: InitVar[int] = 3

    def __post_init__(self, iv: int) -> None:
        pass


def main() -> None:
    p = P(1)
    print(getattr(p, "iv"))


if __name__ == "__main__":
    main()
