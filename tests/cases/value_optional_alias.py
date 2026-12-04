"""A field and a parameter typed by an alias of `T | None`, T a value struct: the alias
was resolved before the value structs were known, as a null pointer."""

from dataclasses import dataclass
from typing import TypeAlias


@dataclass(frozen=True)
class Reg:
    num: int


OptReg: TypeAlias = Reg | None


@dataclass(frozen=True)
class Mem:
    base: OptReg
    disp: int


def describe(r: OptReg = None) -> str:
    return "none" if r is None else f"r{r.num}"


def run() -> None:
    m = Mem(None, 4)
    n = Mem(Reg(3), 8)
    print(m, n, m.base is None, n.base is not None)
    print(describe(), describe(Reg(5)), describe(n.base), m == Mem(None, 4))


if __name__ == "__main__":
    run()
