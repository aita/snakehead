"""snakehead.types.Closable and Seekable: as a bound, a parameter's type, a list's element and a field; files, the
memory files and a class of the program; a default value in a Protocol's method."""
import io
from typing import Protocol

from snakehead.types import Closable, Seekable


class Door:
    def __init__(self, name: str) -> None:
        self.name = name
        self.shut = False

    def close(self) -> None:
        print("close", self.name)
        self.shut = True


class Tape:
    def __init__(self) -> None:
        self.at = 0

    def seek(self, pos: int, whence: int = 0, /) -> int:
        self.at = pos if whence == 0 else self.at + pos
        return self.at

    def tell(self) -> int:
        return self.at

    def close(self) -> None:
        print("tape", self.at)


class Both(Seekable, Closable, Protocol):
    pass


class Greeter(Protocol):
    def greet(self, name: str = "you", times: int = 1) -> str: ...


class Loud:
    def greet(self, name: str = "you", times: int = 1) -> str:
        return ("HI " + name.upper() + " ") * times


class Owner:
    def __init__(self, held: Closable) -> None:
        self.held = held


def size(f: Seekable) -> int:
    here = f.tell()
    end = f.seek(0, 2)
    f.seek(here)
    return end


def rewound[T: Seekable](f: T) -> T:
    f.seek(0)
    return f


def close_all(xs: list[Closable]) -> None:
    for x in xs:
        x.close()


def finish(b: Both) -> None:
    b.seek(5)
    b.seek(2, 1)
    b.close()


def main() -> None:
    s = io.StringIO("some text")
    b = io.BytesIO(b"bytes")
    print(size(s), size(b), s.tell())
    print(s.read(4), rewound(s).read(6), rewound(b).read())
    t = Tape()
    finish(t)
    print(rewound(t).tell())
    d = Door("a")
    close_all([d, s, b, t, Door("b")])
    print(d.shut, s.closed, b.closed)
    Owner(d).held.close()
    g: Greeter = Loud()
    print(g.greet(), g.greet("me"), g.greet(times=2))


main()
