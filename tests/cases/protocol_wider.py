# SPDX-License-Identifier: MIT
# A class whose method takes more than a Protocol's gives it, or gives less than the Protocol's may, conforms, as mypy has it: a union
# with another member, a class above, a result of one member (int | None for int, str for str | None). A call through the Protocol converts
import traceback
from typing import Protocol


class Animal:
    def __init__(self, n: str) -> None:
        self.n = n


class Dog(Animal):
    def bark(self) -> str:
        return self.n + "!"


class Keeper(Protocol):
    def find(self, key: str | int) -> str | int | None: ...

    def keep(self, d: Dog, n: int | str) -> Animal | None: ...

    def note(self, s: str) -> None: ...

    def pick(self, k: int) -> str | None: ...


class All:
    def __init__(self) -> None:
        self.xs: dict[str, str] = {}

    def find(self, key: str | int | None) -> str | None:
        return self.xs.get(str(key))

    def keep(self, d: Animal, n: int | str | None) -> Dog:
        self.xs[str(n)] = d.n
        return Dog(d.n + str(n))

    def note(self, s: str | None) -> None:
        self.xs["note"] = s or "-"

    def pick(self, k: int | str) -> str:
        return f"p{k}"


class Same:
    def find(self, key: str | int) -> str | int | None:
        return 3 if isinstance(key, int) else None

    def keep(self, d: Dog, n: int | str) -> Animal | None:
        return None if n == 0 else d

    def note(self, s: str) -> None:
        print("same", s)

    def pick(self, k: int) -> str | None:
        return None


def use(k: Keeper) -> None:
    a = k.keep(Dog("rex"), 4)
    print(a.n if a is not None else "none", k.find(4), k.find("4"), k.find("q"))
    print(k.keep(Dog("rex"), 0) is None)
    k.note("n")
    print(k.find("note"), k.pick(4), k.pick(k=5) or "nothing")


class Deep(Protocol):
    def note(self, s: str) -> None: ...

    def pick(self, k: int) -> str | None: ...


def through(d: Deep) -> str:
    d.note("deep")
    return d.pick(9) or "no"


def bound[T: Keeper](k: T) -> str:
    return (k.pick(2) or "x") + str(k.find(1))


ks: list[Keeper] = [All(), Same()]
for k in ks:
    use(k)
    print(through(k))
print(through(All()), through(Same()), bound(All()), bound(Same()))
use(All())


class Reads(Protocol):
    def read(self, size: int = -1) -> str: ...


class Wide:
    def read(self, size: int | None = -1) -> str:
        if size == 3:
            raise ValueError("three")
        return "x" * (3 if size is None or size < 0 else size)


class Narrow:
    def read(self, size: int = -1) -> str:
        return "n" * (3 if size < 0 else size)


class Low(Wide):
    def read(self, size: int | None = -1) -> str:
        return "low" + super().read(size)


class Box[T]:
    def __init__(self, x: T) -> None:
        self.xs = [x]

    def read(self, size: int | str = -1) -> str:
        return f"{len(self.xs)}{size}"


class Buffered:
    """(it holds a Protocol's value, and is one)"""

    def __init__(self, r: Reads) -> None:
        self.r = r

    def read(self, size: int = -1) -> str:
        return "b" + self.r.read(size)


class Holder[T: Reads]:
    def __init__(self, r: T) -> None:
        self.r = r

    def go(self) -> str:
        return self.r.read(4)


def picked(r: Reads) -> Reads:
    print("picked")
    return r


def size(k: int) -> int:
    print("size", k)
    return k


def lines(r: Reads) -> list[int | None]:
    try:
        r.read(3)
    except ValueError as e:
        return [f.lineno for f in traceback.extract_tb(e.__traceback__)]
    return []


rs: list[Reads] = [Wide(), Narrow(), Low(), Box(1), Box("s"), Buffered(Wide())]
for r in rs:
    print(r.read(2), r.read(), picked(r).read(size(5)), lines(r))
print(Holder(Low()).go(), Holder(Box(0)).go(), Holder(rs[3]).go(), Wide().read(None))
