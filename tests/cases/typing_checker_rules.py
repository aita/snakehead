"""What a type checker asks of names, keys and results, met: assert_type() of the type a value has, a ReadOnly key read, a
function of NoReturn that ends nowhere, Final names assigned once, TypedDicts that agree on a key."""

import sys
from typing import Any, Final, Generic, Literal, NoReturn, ReadOnly, TypedDict, TypeVar, assert_type, overload

T = TypeVar("T")
K_co = TypeVar("K_co", covariant=True, contravariant=False)
Text = TypeVar("Text", str, bytes)

RATE: Final = 3000
NAMES: Final[list[str]] = ["a"]


class Band(TypedDict):
    name: str
    members: ReadOnly[list[str]]


class Tour(Band):
    name: str
    shows: int


class Box(Generic[T]):
    def __init__(self, item: T) -> None:
        self.item = item


class Holder(Generic[K_co]):
    pass


def stop(code: int) -> NoReturn:
    if code == 0:
        raise ValueError("zero")
    while True:
        sys.exit(code)


def twice(x: Text) -> Text:
    return x + x


@overload
def size(x: int) -> int: ...
@overload
def size(x: str) -> str: ...
def size(x: int | str) -> int | str:
    return x


def local() -> int:
    RATE = 5  # another name than the module's
    RATE += 1
    return RATE


def types(a: int | str, b: list[str] | None, c: dict[str, tuple[int, ...]], mode: Literal["r", "w"], d: Any) -> None:
    assert_type(a, int | str)
    if isinstance(a, int):
        assert_type(a, int)
    else:
        assert_type(a, str)
    assert_type(b, list[str] | None)
    if b is not None:
        assert_type(b, list[str])
    assert_type(c, dict[str, tuple[int, ...]])
    assert_type(c["k"], tuple[int, ...])
    assert_type(mode, Literal["r", "w"])
    assert_type(d, Any)
    assert_type(Box(1), Box[int])
    assert_type(Box("s").item, str)
    assert_type(size(1), int)
    assert_type(size("a"), str)
    assert_type((1, "a"), tuple[int, str])
    assert_type([len(k) for k in c], list[int])


tour: Tour = {"name": "x", "members": ["a"], "shows": 2}
tour["name"] = "y"
tour["shows"] = tour["shows"] + 1
NAMES.append("b")
print(tour, RATE, NAMES, local(), twice("a"), twice(b"b"))
types(1, None, {"k": (1, 2)}, "r", None)
types("s", ["t"], {"k": ()}, "w", 1)
try:
    stop(0)
except ValueError as e:
    print(e)
