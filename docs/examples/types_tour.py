from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2


@dataclass
class Circle:
    radius: float


@dataclass
class Square:
    side: float


type Shape = Circle | Square


def area(shape: Shape) -> float:
    match shape:
        case Circle(radius=r):
            return 3.0 * r * r
        case Square(side=s):
            return s * s


def last[T](items: list[T]) -> T | None:
    return items[-1] if items else None


def main() -> None:
    shapes: list[Shape] = [Circle(1.0), Square(2.0)]
    areas = [area(s) for s in shapes]
    print(areas)
    end = last(areas)
    if end is not None:
        print(f"last {end:.1f}")
    print(Color.GREEN.name, Color(1) == Color.RED)


if __name__ == "__main__":
    main()
