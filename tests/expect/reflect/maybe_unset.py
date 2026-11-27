# expect: TypeError: vars() of a 'Child', some of whose fields may not be set yet where reflection reads it
# expect-line: 30
"""4.4: a field an instance may lack when reflection reads it. Base.__init__ calls
announce() on self before Child's __init__ has assigned `late` (after super().__init__()), so
the override runs (the object has its own class's type while a base's __init__ runs).
hasattr() and getattr() of the field answer from the object's own bit (item 6): False
here, as CPython says. vars() would need the order CPython's __dict__ has the set fields in,
which the compiled class does not know for an object of a class with a late field (an override
may set it before the base's fields): it faults, the same fault every run, whether or not the
fields happen to be set. (An object of a class whose construction may skip a base's __init__
lists its set fields instead: tests/cases/super_init_skipped_vars.py.)"""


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
        print("late", hasattr(self, ["late"][0]))
        for k, v in vars(self).items():
            print(k)


def main() -> None:
    Base()
    Child()


if __name__ == "__main__":
    main()
