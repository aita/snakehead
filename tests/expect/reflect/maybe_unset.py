# expect: TypeError: field 'late' of 'Child' may not be set yet where reflection reads it
# expect-line: 26
"""4.4: a field an instance may lack when reflection reads it. Base.__init__ calls
announce() on self before Child's __init__ has assigned `late` (after super().__init__()), so
the override runs (the object has its own class's type while a base's __init__ runs) and
CPython's hasattr() would say False there; compiled code would read a zeroed field: it faults,
the same fault every run, whether or not the field happens to be set."""


class Base:
    def __init__(self) -> None:
        self.ready = True
        self.announce()

    def announce(self) -> None:
        print("ready", hasattr(self, ["ready"][0]))


class Child(Base):
    def __init__(self) -> None:
        super().__init__()
        self.late = 1

    def announce(self) -> None:
        print("a child")
        print("late", hasattr(self, ["late"][0]))


def main() -> None:
    Base()
    Child()


if __name__ == "__main__":
    main()
