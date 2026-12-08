"""Sub | None is assignable to Base | None, as mypy has it."""


class Base:
    pass


class Sub(Base):
    pass


def to_base(s: Sub | None) -> Base | None:
    return s


def main() -> None:
    b = to_base(Sub())
    print(b is not None, to_base(None) is None)


main()
