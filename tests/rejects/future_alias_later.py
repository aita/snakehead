# error: 5:14: Ship is defined below this alias: CPython raises NameError here (move the alias below it, or quote the type)
from __future__ import annotations

# the import postpones annotations, not a type alias's value: CPython runs it here
Later = list[Ship]


class Ship:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    xs: Later = [Ship()]
    print(xs[0].x)


if __name__ == "__main__":
    main()
