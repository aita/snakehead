"""An object whose __init__ runs a base's, in which a collection may run (docs/memory.md, "The shadow
stack"): `super().__init__()` is a statement of its own, which counts as a call there. Until the constructor
returns, its caller's frame alone holds the new object. The bases collect though they allocate nothing
themselves: a with statement, or a call in what they raise."""
from dataclasses import dataclass
from types import TracebackType


class Quiet:
    def __enter__(self) -> None:
        pass

    def __exit__(self, kind: type[BaseException] | None, value: BaseException | None, tb: TracebackType | None) -> None:
        pass


quiet = Quiet()


class Base:
    def __init__(self, k: int) -> None:
        self.k = k
        with quiet:
            pass
        print("base", k)


class Derived(Base):
    def __init__(self, k: int) -> None:
        super().__init__(k)


class Between(Base):
    pass


class Below(Between):
    def __init__(self, k: int) -> None:
        super().__init__(k + 1)
        self.twice = k * 2


@dataclass
class Point:
    x: int
    y: int

    def __post_init__(self) -> None:
        with quiet:
            pass
        print("point", self.x)


@dataclass
class Named(Point):
    name: str


class Placed(Point):
    def __init__(self, x: int) -> None:
        super().__init__(x, x + 1)


def text(k: int) -> str:
    return ", ".join([str(k)] * 20)


class Checked:
    def __init__(self, k: int) -> None:
        self.k = k
        if k < 0:
            raise ValueError(text(k))


class Strict(Checked):
    def __init__(self, k: int) -> None:
        self.tag = k * 3
        super().__init__(k)


def main() -> None:
    made: list[Derived] = []
    below: list[Below] = []
    points: list[Point] = []
    for i in range(5):
        made.append(Derived(i + 100))
        below.append(Below(i + 200))
        points.append(Named(i, i * i, "n" + str(i)))
        points.append(Placed(i + 50))
    print([d.k for d in made])
    print([(b.k, b.twice) for b in below])
    print([(p.x, p.y) for p in points])
    kept: list[Strict] = []
    for i in range(4):
        try:
            kept.append(Strict(1 - i))
        except ValueError as e:
            print("ValueError", str(e)[:8])
    print([(s.k, s.tag) for s in kept])


if __name__ == "__main__":
    main()
