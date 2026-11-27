# expect: TypeError: field 'late' of 'Child' may not be set yet where reflection reads it
# expect-line: 25
"""4.4: a field an instance may lack when reflection reads it. Base.__init__ passes self on
before Child's __init__ has assigned `late` (after super().__init__()), so CPython's hasattr()
would say False there and compiled code would read a zeroed field: it faults, the same fault
every run, whether or not the field happens to be set."""


class Base:
    def __init__(self) -> None:
        self.ready = True
        announce(self)


class Child(Base):
    def __init__(self) -> None:
        super().__init__()
        self.late = 1


def announce(b: Base) -> None:
    if isinstance(b, Child):
        print("a child")
    print("ready", hasattr(b, ["ready"][0]))
    print("late", hasattr(b, ["late"][0]))


def main() -> None:
    Base()
    Child()


if __name__ == "__main__":
    main()
