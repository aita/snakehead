"""SPEC.md 4.3, the reflective rows 14 to 23 at run time: each error of a computed getattr,
hasattr, setattr or vars() is an ordinary exception a program catches, with CPython's class and
text (a slots=True dataclass, a frozen dataclass, an InitVar's class default), and
snakehead.reflect.set raising under CPython what compiled code raises. The rows where CPython
would go on and compiled code raises are in tests/expect/reflect."""
from dataclasses import FrozenInstanceError, InitVar, dataclass
from typing import Any, ClassVar

from snakehead import f32, reflect


@dataclass(slots=True)
class Packed:
    n: int = 1
    scale: InitVar[float] = 2.0
    LIMIT: ClassVar[int] = 10

    def __post_init__(self, scale: float) -> None:
        self.n *= int(scale)

    def bump(self) -> None:
        self.n += 1


@dataclass(slots=True)
class Plain:
    n: int = 1
    tag: InitVar[str] = "t"
    count: InitVar[int | None] = None
    raw: InitVar[int] = 0

    def __post_init__(self, tag: str, count: int | None, raw: int) -> None:
        self.n += raw


@dataclass(frozen=True)
class Label:
    name: str = "a"
    size: int = 1

    def show(self) -> str:
        return self.name


@dataclass(slots=True)
class Drone:
    hp: int = 3
    speed: float = 1.0
    small: f32 = f32(0.5)
    owner: Packed | None = None


def report(what: str, e: Exception) -> None:
    print(what, type(e).__name__, isinstance(e, AttributeError), str(e))


def text(v: Any) -> str:
    if isinstance(v, bool):
        return "bool " + str(v)
    if isinstance(v, int):
        return "int " + str(v)
    if isinstance(v, float):
        return "float " + str(v)
    if isinstance(v, str):
        return "str " + v
    if v is None:
        return "None"
    return "other"


def main() -> None:
    p = Packed()
    d = Drone()
    lab = Label()
    pl = Plain()
    # rows 14, 15: a name the table does not list, a dunder name
    for n in ["n", "nope", "__dict__", "scale"]:
        try:
            v: Any = getattr(p, n)
            print("getattr", n, text(v))
        except AttributeError as e:
            report("getattr " + n, e)
    for n in ["n", "nope", "scale", "bump", "LIMIT"]:
        print("hasattr", n, hasattr(p, n))
    # row 19: InitVars by name, their class defaults
    for n in ["tag", "count", "raw"]:
        iv: Any = getattr(pl, n)
        print("initvar", n, text(iv), hasattr(pl, n))
    # row 20: a name that is no field, a ClassVar, a method, an InitVar's class default
    value: Any = 5
    for n in ["nope", "LIMIT", "bump", "scale"]:
        try:
            setattr(p, n, value)
            print("set", n)
        except AttributeError as e:
            report("setattr " + n, e)
    # row 20: a frozen dataclass refuses every name, before the value is looked at
    for n in ["name", "size", "nope", "show"]:
        try:
            setattr(lab, n, value)
        except FrozenInstanceError as e:
            report("frozen " + n, e)
    try:
        reflect.set(lab, "size", 2)
    except FrozenInstanceError as e:
        report("reflect.set frozen", e)
    # row 21 through snakehead.reflect, which raises the same under CPython
    try:
        reflect.set(d, "small", 1e300)
    except OverflowError as e:
        print("reflect.set", type(e).__name__, str(e))
    try:
        reflect.set(d, "hp", "x")
    except TypeError as e:
        print("reflect.set", type(e).__name__, str(e))
    try:
        reflect.set(d, "owner", lab)
    except TypeError as e:
        print("reflect.set", type(e).__name__, str(e))
    print(d.hp, d.speed, d.small, p.n)


if __name__ == "__main__":
    main()
