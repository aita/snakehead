# SPDX-License-Identifier: MIT
"""snakehead.log: the standard library's objects that a record keeps as their str(), and those it keeps as their repr()."""
import sys
from decimal import Decimal
from enum import Enum
from fractions import Fraction
from pathlib import Path, PurePath, PurePosixPath, PureWindowsPath
from typing import Any

from snakehead import log


class Color(Enum):
    RED = 1


class Named:
    """With a str() that is not its repr()."""

    def __init__(self, name: str) -> None:
        self.name = name

    def __str__(self) -> str:
        return self.name

    def __repr__(self) -> str:
        return f"Named({self.name!r})"


class Heir(Named):
    """Whose texts are its base's."""


class Price(Decimal):
    def __str__(self) -> str:
        return "$" + super().__str__()


class Broken(Decimal):
    def __str__(self) -> str:
        raise ValueError("no text")


def show(r: log.Record) -> None:
    for k, v in r.values.items():
        print(r.msg, k, v if isinstance(v, str) else "(no str)")


class Line:
    """Where a line of JSON goes: shown without its time and place."""

    def write(self, s: str) -> int:
        print(s[s.index('"msg"'):s.index(',"file"')], s[s.index('"func"') :], end="")
        return len(s)


def typed() -> None:
    p = Path("a b/c.txt")
    d = Decimal("1.50")
    log.info("path", p=p, pure=PurePosixPath("/x/é"), windows=PureWindowsPath("C:\\x\\y"))
    log.info("number", d=d, tiny=Decimal("1E-10"), nan=Decimal("NaN"), f=Fraction(1, 3))
    log.info("own", c=Color.RED, n=Named("it"), price=Price("2.5"), broken=Broken(1))
    log.info("inside", xs=[p, p / "d"], pair=(d, 1), by={"p": p, "secret": p}, ds=[d, Decimal(2)])


def held(x: PurePath, maybe: Path | None, either: Path | Decimal | str) -> None:
    log.info("held", x=x, maybe=maybe, either=either)


def untyped(x: Any) -> None:
    log.info("any", x=x, xs=[x], by={"k": x})


def bound() -> None:
    x = log.bind(root=Path("/srv"), rate=Decimal("0.10"))
    x.info("bound")
    log.configure(values={"home": Path("/home")})
    log.info("configured")


def all_of_them() -> None:
    typed()
    held(PurePosixPath("q"), None, Decimal("7"))
    held(Path("q"), Path("r"), Path("s"))
    values: list[Any] = [Path("any"), Decimal("3.30"), Fraction(2, 4), Named("it"), Heir("heir"), Price(1), Broken(2)]
    for v in values:
        untyped(v)


def main() -> None:
    log.configure(sink=show)
    all_of_them()
    bound()
    log.configure(sink=log.Text(sys.stdout, time=False), values={})
    all_of_them()
    log.configure(sink=log.Json(Line()))
    all_of_them()


if __name__ == "__main__":
    main()
