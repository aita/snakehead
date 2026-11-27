"""super().__init__ of a base class in another module, called under an `if` or not at all
(item 6): the base's fields are default-initialised and checked where they are read, in
both modules (parts.show reads them through the base type), and the override of the method the
base's __init__ calls runs when it does. The last line reads a field the base's
__init__ never set (AttributeError)."""
from parts import Part, show


class Maybe(Part):
    def __init__(self, n: int, ready: bool) -> None:
        self.ready = ready
        if ready:
            super().__init__(n)

    def describe(self) -> str:
        return "maybe " + str(self.n)


class Own(Part):
    def __init__(self) -> None:
        self.n = 3


def main() -> None:
    print(show(Maybe(2, True)), show(Part(1)))
    m = Maybe(5, False)
    print(m.ready)
    m.label = "set later"
    m.n = 6
    print(show(m))
    o = Own()
    print(o.n)
    print(show(o))


if __name__ == "__main__":
    main()
