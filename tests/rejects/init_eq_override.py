# error: 15:5: __eq__ overrides A.__eq__ with a different signature
# __eq__'s `other` is checked as its own class, so a subclass cannot override a base's __eq__
# yet, and a base's __init__ cannot reach an override through `self == ...`; == on a
# class without __eq__ is not supported either. When it is, this belongs in init_dispatch_more.
class A:
    def __init__(self) -> None:
        self.same = False
        self.same = self == self

    def __eq__(self, other: object) -> bool:
        return isinstance(other, A)


class B(A):
    def __eq__(self, other: object) -> bool:
        return False


def main() -> None:
    print(A().same, B().same)


if __name__ == "__main__":
    main()
