# expect: AttributeError: 'Lazy' object has no attribute 'label'
# expect-line: 23
# expect-cpython: AttributeError
"""item 6, decision t12a: a method's receiver and its argument, each reading a field
that may not be set, are evaluated in CPython's order, the receiver first (label, not tag); so
the operands of the call after it."""


class Base:
    def __init__(self) -> None:
        self.label = "x-x"
        self.tag = "x"
        self.n = 0


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        if ready:
            super().__init__()


def use(o: Base) -> None:
    print(o.label.count(o.tag), max(o.n, len(o.label)))


def main() -> None:
    use(Lazy(True))
    use(Lazy(False))


if __name__ == "__main__":
    main()
