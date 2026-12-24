"""Names of typing and types: a result of Never or NoReturn, assert_type, NoneType, the old names of the built-in types,
isinstance() with a union, ReadOnly, a Generator with its defaults left out."""
from collections.abc import Generator
from types import NoneType
from typing import Dict, FrozenSet, List, LiteralString, Never, NoReturn, ReadOnly, Set, Text, Tuple, Type, TypedDict, assert_type


def stop(why: str) -> Never:
    raise ValueError(why)


def again(why: str) -> NoReturn:
    print("again")
    stop(why)


class Parser:
    def __init__(self, text: str) -> None:
        self.text = text

    def fail(self, why: str) -> NoReturn:
        raise SyntaxError(why)

    def number(self) -> int:
        if self.text.isdigit():
            return int(self.text)
        self.fail(f"no number: {self.text}")


def positive(x: int | None) -> int:
    if x is None:
        stop("none")
    if x > 0:
        return x
    else:
        again("negative")


def old(a: List[int], b: Dict[str, int], c: Tuple[int, ...], d: Set[int], e: Type[Parser], g: FrozenSet[int], h: Text) -> List[str]:
    return [str(len(a) + b["a"] + len(c) + len(d) + len(g)), e("1").text, h]


def literal(q: LiteralString) -> str:
    return q + "!"


def kind(x: int | str | None | float) -> str:
    if isinstance(x, int | str):
        return "int or str"
    if isinstance(x, NoneType):
        return "none"
    return "float"


def some(x: int | str | None) -> bool:
    return isinstance(x, int | None)


class Row(TypedDict):
    a: ReadOnly[int]
    b: str


def numbers() -> Generator[int]:
    yield 1
    yield 2


def main() -> None:
    print(positive(3), Parser("12").number())
    for x in (None, -1):
        try:
            print(positive(x))
        except ValueError as e:
            print("ValueError", e)
    try:
        Parser("x").number()
    except SyntaxError as e:
        print("SyntaxError", e)
    print(old([1], {"a": 2}, (1, 2), {1}, Parser, frozenset({1}), "t"), literal("lit"))
    print(kind(1), kind("a"), kind(None), kind(1.5), some(None), some("a"), some(1))
    n = assert_type(len("abc"), int)
    print(n, list(numbers()))
    row: Row = {"a": 1, "b": "x"}
    print(row["a"])


main()
