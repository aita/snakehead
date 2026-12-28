"""A field assigned after a super().__init__() that stands under an `if`, in a `try` or in a loop,
whose construction calls an override that reads the field: AttributeError, as where the call is at
the top level. And nothing after the call runs where a dataclass's __post_init__ raised in it."""
from dataclasses import dataclass


class Base:
    def __init__(self) -> None:
        self.a = 1
        self.show()

    def show(self) -> None:
        print("Base", self.a)


class Under(Base):
    def __init__(self, k: int) -> None:
        if k > 0:
            super().__init__()
        self.c = [5]

    def show(self) -> None:
        print("Under", len(self.c))


class Tried(Base):
    def __init__(self) -> None:
        try:
            super().__init__()
        except AttributeError as e:
            print("caught", e)
        self.c = "x" * 40

    def show(self) -> None:
        print("Tried", self.c)


@dataclass
class Point:
    x: int

    def __post_init__(self) -> None:
        self.show()

    def show(self) -> None:
        print("Point", self.x)


class Named(Point):
    def __init__(self) -> None:
        for i in range(2):
            if i == 1:
                super().__init__(3)
        self.name = "named"

    def show(self) -> None:
        print("Named", self.name)


class Tested(Point):
    def __init__(self) -> None:
        super().__init__(4)
        print("not here")
        self.name = "tested"

    def show(self) -> None:
        print("Tested", self.name)


def main() -> None:
    for k in range(2):
        try:
            u = Under(k)
            u.show()
        except AttributeError as e:
            print(k, e)
    t = Tried()
    t.show()
    try:
        Named()
    except AttributeError as e:
        print(e)
    try:
        Tested()
    except AttributeError as e:
        print(e)


if __name__ == "__main__":
    main()
