# error: 7:1: the class statement of Ship uses Body, which is defined only later in the module's top (line 11)
from __future__ import annotations

# the import postpones annotations, not bases: CPython raises NameError at the class statement


class Ship(Body):
    pass


class Body:
    pass


def main() -> None:
    print(isinstance(Ship(), Body))


if __name__ == "__main__":
    main()
