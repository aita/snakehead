"""4.4: a field an instance may lack when reflection reads it. Base.__init__ calls
announce() on self before Child's __init__ has assigned `late` (after super().__init__()), so
the override runs (the object has its own class's type while a base's __init__ runs).
hasattr() and getattr() of the field answer from the object's own bit (item 6): False
there, as CPython says. vars() lists the fields set on the object, in the order they were first
assigned, there and once
the object is made."""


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
    c = Child()
    for k, v in vars(c).items():
        print(k)


if __name__ == "__main__":
    main()
