# SPDX-License-Identifier: MIT
from __future__ import annotations
from typing import Any, overload
class Owner:
    def __init__(self) -> None:
        self.raw = 1
class Int:
    def __init__(self, low: int) -> None:
        self.low = low
    @overload
    def __get__(self, obj: None, owner: type[Any]) -> Int: ...
    @overload
    def __get__(self, obj: Owner, owner: type[Any]) -> int: ...
    def __get__(self, obj: Owner | None, owner: type[Any]) -> Int | int:
        return self if obj is None else obj.raw + self.low
    def __set__(self, obj: Owner, value: int) -> None:
        obj.raw = value
