# error: 17:11: printing a Holder is not supported yet
from dataclasses import dataclass


class Plain:
    def __init__(self) -> None:
        self.n = 1


@dataclass
class Holder:
    p: Plain
    k: int


def main() -> None:
    print(Holder(Plain(), 3))


if __name__ == "__main__":
    main()
