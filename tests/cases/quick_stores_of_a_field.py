"""A store into an object that a field holds: its holder is read of that field (the store of a release build: quick_store)."""
from __future__ import annotations

from dataclasses import dataclass


class Ref[T]:
    __slots__ = ("v",)

    def __init__(self, v: T) -> None:
        self.v = v


@dataclass(slots=True, frozen=True)
class Some[T]:
    v: T


class Name:
    __slots__ = ("text", "last")

    def __init__(self, text: str) -> None:
        self.text = text
        self.last: Name | None = None


class State:
    __slots__ = ("names", "result")

    def __init__(self, result: Ref[Some[Name] | None]) -> None:
        self.names: list[Name] = []
        self.result = result


def same(x: Some[Name] | None) -> Some[Name] | None:
    return x


def result_of(s: State, text: str) -> Name:
    t = s.result.v
    if t is not None:
        r = t.v
        name = r
    else:
        r = Name(text)
        s.result.v = same(Some(r))
        name = r
    s.names.append(name)
    return name


def main() -> None:
    s = State(Ref[Some[Name] | None](None))
    for i in range(5):
        print(result_of(s, str(i)).text)
    s.result.v = None
    print(result_of(s, "last").text, len(s.names))


main()
