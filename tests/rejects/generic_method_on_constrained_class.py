# error: 13:18: operators on a value of a type parameter are not supported
"""A generic method with its own unconstrained type parameter on a class whose type parameters
are all constrained: the method needs the class parameter concrete but its own U
generic, and C++ has no partial specialisation of a member template, so it needs overloads for
methods too and is not supported yet."""


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x = x * 2

    def bump[U](self, u: U) -> T:
        self.x = self.x + 1
        return self.x * 2


def main() -> None:
    b = Box(3)
    print(b.bump("a"))


if __name__ == "__main__":
    main()
