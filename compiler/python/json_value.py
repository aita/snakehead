# SPDX-License-Identifier: MIT
"""A JSON document as values. The subset has no json module; a value that holds values is a union
of dataclasses that names itself (a type alias cannot)."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class JNull:
    pass


@dataclass(frozen=True)
class JBool:
    value: bool


@dataclass(frozen=True)
class JInt:
    value: int


@dataclass(frozen=True)
class JStr:
    value: str


@dataclass(eq=False)
class JList:
    items: list["Json"]


@dataclass(eq=False)
class JObj:
    values: dict[str, "Json"]

    def at(self, key: str) -> "Json":
        return self.values[key]

    def text(self, key: str) -> str:
        return as_text(self.values[key])

    def integer(self, key: str) -> int:
        return as_int(self.values[key])

    def flag(self, key: str) -> bool:
        return as_bool(self.values[key])

    def items(self, key: str) -> list["Json"]:
        return as_list(self.values[key])

    def obj(self, key: str) -> "JObj":
        return as_obj(self.values[key])


Json = JNull | JBool | JInt | JStr | JList | JObj


def as_text(v: Json) -> str:
    match v:
        case JStr(s):
            return s
        case JObj():
            return "<bytes>"  # {"hex": ...}: a str that is not UTF-8
        case _:
            raise ValueError("a string expected")


def as_int(v: Json) -> int:
    match v:
        case JInt(n):
            return n
        case _:
            raise ValueError("an integer expected")


def as_bool(v: Json) -> bool:
    match v:
        case JBool(b):
            return b
        case _:
            raise ValueError("a bool expected")


def as_list(v: Json) -> list[Json]:
    match v:
        case JList(xs):
            return xs
        case _:
            raise ValueError("a list expected")


def as_obj(v: Json) -> JObj:
    match v:
        case JObj():
            return v
        case _:
            raise ValueError("an object expected")


ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f"}


class Parser:
    """Reads bytes, as the scanners of the printer's port do."""

    def __init__(self, text: str) -> None:
        self.data = text.encode("utf-8")
        self.pos = 0

    def space(self) -> int:
        """The first byte that is no white space."""
        c = self.data[self.pos]
        while c == 0x20 or c == 0x0A:
            self.pos += 1
            c = self.data[self.pos]
        return c

    def value(self) -> Json:
        c = self.space()
        if c == 0x22:
            return JStr(self.string())
        if c == 0x7B:
            values: dict[str, Json] = {}
            self.pos += 1
            while self.space() != 0x7D:
                if self.data[self.pos] == 0x2C:
                    self.pos += 1
                    self.space()
                key = self.string()
                self.space()
                self.pos += 1
                values[key] = self.value()
            self.pos += 1
            return JObj(values)
        if c == 0x5B:
            items: list[Json] = []
            self.pos += 1
            while self.space() != 0x5D:
                if self.data[self.pos] == 0x2C:
                    self.pos += 1
                items.append(self.value())
            self.pos += 1
            return JList(items)
        if c == 0x74:
            self.pos += 4
            return JBool(True)
        if c == 0x66:
            self.pos += 5
            return JBool(False)
        if c == 0x6E:
            self.pos += 4
            return JNull()
        return JInt(self.integer())

    def integer(self) -> int:
        start = self.pos
        if self.data[self.pos] == 0x2D:
            self.pos += 1
        while 0x30 <= self.data[self.pos] <= 0x39:
            self.pos += 1
        if self.pos == start:
            raise ValueError(f"byte {start}: not a JSON value")
        return int(self.data[start : self.pos].decode("ascii"))

    def string(self) -> str:
        start = self.pos + 1
        end = self.data.find(b'"', start)
        text = self.data[start:end]
        if b"\\" not in text:
            self.pos = end + 1
            return text.decode("utf-8")
        parts: list[str] = []
        i = start
        while self.data[i] != 0x22:
            if self.data[i] != 0x5C:
                i += 1
                continue
            parts.append(self.data[start:i].decode("utf-8"))
            e = chr(self.data[i + 1])
            i += 2
            if e == "u":
                parts.append(chr(int(self.data[i : i + 4].decode("ascii"), 16)))
                i += 4
            else:
                parts.append(ESCAPES.get(e, e))
            start = i
        parts.append(self.data[start:i].decode("utf-8"))
        self.pos = i + 1
        return "".join(parts)


def parse(text: str) -> JObj:
    return as_obj(Parser(text).value())
