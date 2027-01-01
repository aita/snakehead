# SPDX-License-Identifier: MIT
from __future__ import annotations
from typing import Any, overload

class Point:
    def __init__(self, x: int) -> None:
        self.x = x

class Keyed:
    def __init__(self) -> None:
        self.key = 1

class Int:
    def __init__(self, low: int = 0) -> None:
        self.low = low
        self.held: dict[int, int] = {}
    @overload
    def __get__(self, obj: None, owner: type[Any]) -> Int: ...
    @overload
    def __get__(self, obj: Keyed, owner: type[Any]) -> int: ...
    def __get__(self, obj: Keyed | None, owner: type[Any]) -> Int | int:
        return self if obj is None else self.held.get(obj.key, self.low)
    def __set__(self, obj: Keyed, value: int) -> None:
        self.held[obj.key] = value

class Typed[T]:
    def __init__(self, kind: type[T], first: T) -> None:
        self.kind = kind
        self.first = first
    def __get__(self, obj: object, owner: type[Any]) -> T:
        return self.first
    def __set__(self, obj: object, value: T) -> None:
        self.first = value
