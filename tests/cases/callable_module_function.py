"""A module-level function stored where a callable is kept: an attribute, a list, a dict value,
a dataclass field default, a bound method in an attribute, a generic function."""
from dataclasses import dataclass
from typing import Callable


def yes() -> bool:
    return True


def no() -> bool:
    return False


def ident[T](x: T) -> T:
    return x


class Cell:
    def __init__(self) -> None:
        self.f: Callable[[], bool] = no

    def flip(self) -> bool:
        return not self.f()


@dataclass
class Opts:
    check: Callable[[], bool]
    name: str = "o"


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def bump(self) -> bool:
        self.n += 1
        return self.n % 2 == 1


c = Cell()
print(c.f())
c.f = yes
print(c.f(), c.flip())

fs: list[Callable[[], bool]] = [yes, no]
fs.append(yes)
print([f() for f in fs])

table: dict[str, Callable[[], bool]] = {"y": yes, "n": no}
table["z"] = yes
print(sorted((k, v()) for k, v in table.items()))

o = Opts(yes)
print(o.check(), Opts(no).check())

k = Counter()
c.f = k.bump
print(c.f(), c.f(), k.n)

g: Callable[[int], int] = ident
print(g(4))
h: list[Callable[[str], str]] = [ident, ident]
print(h[1]("s"))
