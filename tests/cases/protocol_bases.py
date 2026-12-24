# SPDX-License-Identifier: MIT
# Protocols with several bases: the members of all of them, as a bound, a parameter's type and a stored value's
from typing import Protocol


class Closable(Protocol):
    def close(self) -> None: ...


class Reader(Protocol):
    name: str

    def read(self, n: int) -> str: ...


class Seekable(Protocol):
    def seek(self, pos: int) -> int: ...

    def tell(self) -> int: ...


class ReadSeeker(Reader, Seekable, Protocol):
    pass


class File(ReadSeeker, Closable, Protocol):
    size: int

    def read(self, n: int) -> str: ...

    def flush(self) -> None: ...


class Text:
    def __init__(self, text: str) -> None:
        self.name = "text"
        self.text = text
        self.pos = 0
        self.size = len(text)

    def read(self, n: int) -> str:
        out = self.text[self.pos : self.pos + n]
        self.pos += len(out)
        return out

    def seek(self, pos: int) -> int:
        self.pos = pos
        return pos

    def tell(self) -> int:
        return self.pos

    def close(self) -> None:
        print("close", self.name)

    def flush(self) -> None:
        print("flush")


class Loud(Text):
    def read(self, n: int) -> str:
        print("read", n)
        return super().read(n)


def head(f: Reader) -> str:
    return f.read(2)


def twice(f: ReadSeeker) -> str:
    at = f.tell()
    a = head(f)
    f.seek(at)
    return a + f.read(3) + f.name


def same[T: ReadSeeker](f: T) -> T:
    f.seek(1)
    return f


def finish(f: File) -> int:
    f.flush()
    shut(f)
    return f.size


def shut(c: Closable) -> None:
    c.close()


t = Text("abcdef")
print(twice(t), same(t).size, same(t).tell(), finish(t))
print(twice(Loud("xyzw")))
files: list[File] = [Text("12345"), Loud("6789")]
for f in files:
    print(twice(f), head(f), finish(f))
kept: ReadSeeker = files[1]
kept.name = "kept"
kept.seek(0)
closers: list[Closable] = [t, files[0], files[1]]
for c in closers:
    c.close()
