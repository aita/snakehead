# SPDX-License-Identifier: MIT
# A class that names Protocols among its bases: it is checked to have what they ask for, and derives from its other base alone
from dataclasses import dataclass
from typing import Protocol


class Reader(Protocol):
    name: str

    def read(self) -> str: ...


class Source[T](Protocol):
    def get(self) -> T: ...


class Base:
    def __init__(self) -> None:
        self.name = "base"

    def shown(self) -> str:
        return "<" + self.name + ">"


class File(Base, Reader, Source[int]):
    def read(self) -> str:
        return "text"

    def get(self) -> int:
        return 7


class Only(Reader):
    def __init__(self, name: str) -> None:
        self.name = name

    def read(self) -> str:
        return self.name * 2


class Below(Only):
    def read(self) -> str:
        return super().read() + "."


@dataclass
class Data(Source[str], Reader):
    name: str

    def get(self) -> str:
        return self.name

    def read(self) -> str:
        return "d"


class Late(Source["Late"]):
    def get(self) -> "Late":
        return self


def read(r: Reader) -> str:
    return r.name + r.read()


def number(s: Source[int]) -> int:
    return s.get()


def word(s: Source[str]) -> str:
    return s.get()


def main() -> None:
    f = File()
    print(read(f), number(f), f.shown(), read(Only("o")), read(Below("b")), word(Data("q")), read(Data("r")), Data("s"))
    rs: list[Reader] = [f, Only("x"), Below("y")]
    print([r.read() for r in rs], isinstance(f, Base), isinstance(Late().get(), Late))


main()
