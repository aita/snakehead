# error: 9:16: operators on a value of a type parameter are not supported
"""A method's own constrained type parameter on a generic class with an unconstrained one:
C++ has no partial specialisation of a member function template, so this shape needs
the overload lowering for methods and is not supported yet."""


class Holder[A]:
    def twice[U: (int, float)](self, x: U) -> U:
        return x * 2


def main() -> None:
    h = Holder("x")
    print(h.twice(5))
