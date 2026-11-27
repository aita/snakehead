# expect: AttributeError: 'Child' object has no attribute 'late'
# expect-line: 25
# expect-cpython: AttributeError
"""follow-up (B1): Base.__init__ calls announce(), which Child overrides, before Child's
__init__ has assigned `late` (after super().__init__()). The override runs, as in CPython, and
its read of the field not set yet is CPython's AttributeError, not a zero."""


class Base:
    def __init__(self) -> None:
        self.ready = True
        self.announce()

    def announce(self) -> None:
        print("ready", self.ready)


class Child(Base):
    def __init__(self) -> None:
        super().__init__()
        self.late = 1

    def announce(self) -> None:
        print("child", self.ready)
        print("late", self.late)


def main() -> None:
    Base()
    Child()


if __name__ == "__main__":
    main()
