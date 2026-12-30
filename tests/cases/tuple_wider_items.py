"""A tuple given where one of wider items is expected, tuple[int, int] for a tuple[object, ...]: a tuple never
changes, so mypy takes it, and the items are what they were."""

from collections.abc import Iterator
from dataclasses import dataclass
from typing import Any


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def sound(self) -> str:
        return "..."


class Dog(Animal):
    def sound(self) -> str:
        return "woof"


@dataclass
class Record:
    key: tuple[object, ...]
    note: tuple[int | None, str] = (0, "")


def shown(t: tuple[object, ...]) -> str:
    out = str(len(t))
    for x in t:
        if isinstance(x, bool):
            out += f" bool {x}"
        elif isinstance(x, int):
            out += f" int {x + 1}"
        elif isinstance(x, str):
            out += f" str {x!r}"
        elif isinstance(x, Animal):
            out += f" {x.sound()}"
    return out


def total(t: tuple[Any, ...]) -> int:
    n = 0
    for x in t:
        if isinstance(x, int):
            n += x
    return n


def sounds(pack: tuple[Animal, ...]) -> list[str]:
    return [a.sound() for a in pack]


def first(pair: tuple[Animal, object]) -> str:
    return pair[0].name


def ints(t: tuple[int | str, ...]) -> int:
    return sum(1 for x in t if isinstance(x, int))


def some(t: tuple[int | None, ...] | None) -> int:
    return -1 if t is None else sum(1 for x in t if x is not None)


def keys(n: int) -> Iterator[tuple[object, ...]]:
    pair = (n, n + 1)
    yield pair


def wide(n: int) -> tuple[object, ...]:
    pair = (n, "n")
    return pair


def made() -> tuple[int, int]:
    print("made")
    return 5, 6


ii = (1, 2)
mixed = (1, "a", True)
rex = Dog("rex")
dogs = (rex, Dog("fido"))
many: tuple[Dog, ...] = (rex, rex, rex)
run: tuple[int, ...] = (4, 5, 6)
print(shown(ii), "|", shown(mixed), "|", shown(dogs), "|", shown(run), "|", shown(many), "|", shown(()))
print(total(ii), total((1, "a")), total(run), total(made()), shown(made()))
print(sounds(dogs), sounds(many), first((rex, 3)), first(dogs))
print(ints(ii), ints(run), ints((1, "a")), some(ii), some(run), some(None))
record = Record(ii, (3, "x"))
key: tuple[object, ...] = mixed
print(len(record.key), record.note, len(key), [len(k) for k in keys(3)], shown(wide(7)))
held: list[tuple[object, ...]] = []
held.append(ii)
held.append(run)
print([shown(t) for t in held], ii, mixed)
