# error: 14:1: D.__post_init__() reads module variable LATE, which is assigned only later in the module's top
from dataclasses import dataclass


@dataclass
class D:
    a: int

    def __post_init__(self) -> None:
        self.a += len(LATE)


# CPython raises NameError here: the dataclass's __init__ runs __post_init__, which reads LATE
R: int = D(1).a
LATE: list[int] = [1]


def main() -> None:
    print(R)


if __name__ == "__main__":
    main()
