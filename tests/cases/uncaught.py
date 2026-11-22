"""A subclass's __init__ setting a field of its base after super().__init__(); an uncaught
user exception, re-raised by a bare raise through a finally: reported at its first raise."""


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name
        self.sides = 0


class Square(Shape):
    def __init__(self, size: int) -> None:
        super().__init__("rect")
        self.name = "square"
        self.sides = 4
        self.size = size


class Boom(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def inner(n: int) -> int:
    if n > 2:
        raise Boom(n)
    return n


def middle(n: int) -> int:
    try:
        return inner(n)
    except Boom as b:
        print("seen", b.code)
        raise


def main() -> None:
    s = Square(3)
    print(s.name, s.sides, s.size)
    try:
        print(middle(1))
        print(middle(5))
    finally:
        print("cleanup")


if __name__ == "__main__":
    main()
