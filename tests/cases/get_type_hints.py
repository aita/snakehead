from dataclasses import dataclass, field, fields, InitVar
from enum import Enum
from typing import Any, ClassVar, Final, Literal, Optional, Union, get_type_hints, Annotated
from snakehead import reflect, i32


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass
class Shape:
    name: str
    sides: int = 0


@dataclass
class Point:
    x: float
    y: float
    label: str | None = None
    tags: list[str] = field(default_factory=list)
    counts: dict[str, int] = field(default_factory=dict)
    color: Color = Color.RED
    owner: Shape | None = None
    kind: type[Shape] = Shape
    mode: Literal["a", "b"] = "a"
    pair: tuple[int, str] = (0, "")
    small: i32 = i32(0)
    note: Annotated[int, "meta"] = 0
    opt: Optional[int] = None
    either: Union[int, str] = 0
    seq: "list[Point]" = field(default_factory=list)
    LIMIT: ClassVar[int] = 3
    anything: Any = None
    flag: bool = False


@dataclass
class Base:
    a: int
    b: str = ""


@dataclass
class Derived(Base):
    c: float = 0.0
    a: int = 1


def main() -> None:
    for k, v in get_type_hints(Point).items():
        print(k, v)
    print(get_type_hints(Derived))
    print(get_type_hints(Shape)["name"] is str)
    for f in reflect.fields(Point):
        print(f.name, f.cls)


if __name__ == "__main__":
    main()
