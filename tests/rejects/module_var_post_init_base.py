# error: 19:1: B.__post_init__() reads module variable LATE, which is assigned only later in the module's top
from dataclasses import dataclass


@dataclass
class B:
    a: int

    def __post_init__(self) -> None:
        self.a += len(LATE)


@dataclass
class D(B):
    b: int = 0


# CPython raises NameError here: D's __init__ runs the __post_init__ it inherits, which reads LATE
R: int = D(1).a
LATE: list[int] = [1]


def main() -> None:
    print(R)


if __name__ == "__main__":
    main()
