# error: 23:11: Can't instantiate abstract class Half without an implementation for abstract methods 'b', 'c'
"""A subclass implementing only some abstract methods is abstract too (CPython sorts the names)."""
import abc


class Base(abc.ABC):
    @abc.abstractmethod
    def c(self) -> int: ...

    @abc.abstractmethod
    def a(self) -> int: ...

    @abc.abstractmethod
    def b(self) -> int: ...


class Half(Base):
    def a(self) -> int:
        return 1


def main() -> None:
    print(Half().a())


if __name__ == "__main__":
    main()
