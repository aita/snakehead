# expect: AttributeError: 'Derived' object has no attribute 'tag'
# expect-line: 26
# expect-cpython: AttributeError
""" item 6's decision t12a: two reads of fields that may not be set yet in
one expression are evaluated left to right, as CPython does, so the AttributeError names the
field CPython names (tag, not count). Base.__init__ calls the override before Derived's
__init__ has assigned either."""


class Base:
    def __init__(self) -> None:
        self.name = ""
        self.name = self.describe()

    def describe(self) -> str:
        return "base"


class Derived(Base):
    def __init__(self) -> None:
        super().__init__()
        self.tag = "d"
        self.count = 3

    def describe(self) -> str:
        return "derived [" + self.tag + "] " + str(self.count)


def main() -> None:
    print(Base().name)
    print(Derived().name)


if __name__ == "__main__":
    main()
