"""An uncaught exception whose class defines __str__ (inherited by a subclass): the report's last
line is its text (SPEC.md 4.2), as CPython writes it; a note follows it."""


class Bad(ValueError):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.n = n

    def __str__(self) -> str:
        return f"bad {self.n}"


class Worse(Bad):
    pass


def f(n: int) -> None:
    if n > 1:
        e = Worse(n)
        e.add_note("a note")
        raise e
    raise Bad(n)


def main() -> None:
    try:
        f(1)
    except Bad as e:
        print(str(e))
    f(2)


if __name__ == "__main__":
    main()
