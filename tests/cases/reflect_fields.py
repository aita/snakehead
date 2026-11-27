"""Reflection, step 1: fields by name. Computed getattr/hasattr/setattr through the
member tables, snakehead.reflect's typed functions, dataclasses.fields() with metadata, Annotated
constants as tags, and vars() iterated at once. Every answer here is CPython's."""
from dataclasses import dataclass, field, fields
from enum import Enum
from typing import Annotated, Any, ClassVar

from snakehead import i32, reflect


class Team(Enum):
    RED = 1
    BLUE = 2


@dataclass(frozen=True)
class Range:
    lo: float
    hi: float


@dataclass
class Drone:
    speed: Annotated[float, Range(0.0, 500.0), "fast"] = 100.0
    label: str = field(default="drone", metadata={"doc": "shown above the drone", "order": 2})
    hp: int = 3
    team: Annotated[Team, Team.BLUE] = Team.RED
    armour: i32 = i32(5)
    cargo: list[Any] = field(default_factory=list)
    LIMIT: ClassVar[int] = 9

    def describe(self) -> str:
        return f"{self.label} at {self.speed}"


@dataclass
class Scout(Drone):
    range_km: float = 2.5
    target: Drone | None = None


class Point:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y
        self.note = "p"


class Point3(Point):
    def __init__(self, x: int, y: int, z: int) -> None:
        self.z = z
        super().__init__(x, y)
        self.tag = "p3"


class Secret:
    def __init__(self) -> None:
        self.__pin = 7       # stored as _Secret__pin, as CPython mangles it
        self._hint = "h"

    def pin(self) -> int:
        return self.__pin


def inspect_rows(obj: Drone) -> None:
    for f in reflect.fields(obj):
        r = reflect.tag(f, Range)
        if f.kind is reflect.Kind.FLOAT and r is not None:
            print(f.name, reflect.get(obj, f.name, float), "in", r.lo, r.hi, reflect.tags(f, str))
        elif f.kind == reflect.Kind.ENUM:
            print(f.name, reflect.get(obj, f.name, Team).name, f.optional)
        else:
            v: Any = getattr(obj, f.name)
            if isinstance(v, bool):
                print(f.name, "bool", v)
            elif isinstance(v, int):
                print(f.name, "int", v)
            elif isinstance(v, str):
                print(f.name, "str", v)
            else:
                print(f.name, "other", f.kind.name, f.optional)


def load(obj: Drone, saved: dict[str, Any]) -> None:
    for k, v in saved.items():
        if hasattr(obj, k):            # Drone is closed: False is CPython's answer
            reflect.set(obj, k, v)     # converts 3 into 3.0 for speed, on both sides
        else:
            print("no field", k)


def names(p: Point) -> None:
    for k, v in vars(p).items():
        if isinstance(v, int):
            print(" ", k, "=", v)
        elif isinstance(v, str):
            print(" ", k, "=", repr(v))


def main() -> None:
    d = Drone()
    inspect_rows(d)
    load(d, {"speed": 3, "hp": 4, "colour": "red", "label": "x1"})
    print(d.speed, d.hp, d.label)

    # computed names: a field, a ClassVar, a method's presence, an absent name
    for n in ["hp", "LIMIT", "describe", "nothing"]:
        print(n, hasattr(d, n))
    lim: Any = getattr(d, ["LIMIT"][0])
    if isinstance(lim, int):
        print("LIMIT", lim)
    absent_name = "nothing"
    missing: Any = getattr(d, absent_name, "fallback")
    if isinstance(missing, str):
        print("default", missing)
    key = "hp"
    setattr(d, key, 7)
    print("hp", d.hp)
    hp_box: Any = getattr(d, key)
    if isinstance(hp_box, int):
        print("hp boxed", hp_box + 1)

    # dataclasses.fields(), with metadata, of a class and of an object of a subclass
    for f in fields(Drone):
        doc: Any = f.metadata.get("doc", "-")
        if isinstance(doc, str):
            print(f.name, f.init, f.repr, f.compare, f.kw_only, len(f.metadata), doc)
    s = Scout(target=d)
    print([f.name for f in fields(s)])
    print(len(reflect.fields(Scout)), reflect.get(s, "range_km", float))
    t = reflect.get_optional(s, "target", Drone)
    if t is not None:
        print("target", t.label)
    reflect.set(s, "target", None)
    print("target now", reflect.get_optional(s, "target", Drone) is None)
    print("armour", reflect.get(d, "armour", int), reflect.get(d, "armour", float))
    reflect.set(d, "armour", 70000)
    print("armour", d.armour)

    # an object whose class reached here as its base
    base: Drone = s
    print([hasattr(base, n) for n in ["range_km", "fuel"]])
    rk: Any = getattr(base, "range_" + "km")
    if isinstance(rk, float):
        print("range_km", rk)

    # vars(), iterated at once, in __init__'s order (a base's at its super().__init__())
    print("Point")
    names(Point(1, 2))
    print("Point3")
    names(Point3(1, 2, 3))
    # private names: the table holds the mangled one
    sc = Secret()
    print([hasattr(sc, n) for n in ["_Secret__pin", "__pin", "_hint", "pin"]], sc.pin())
    pin: Any = getattr(sc, "_Secret" + "__pin")
    if isinstance(pin, int):
        print("pin", pin)

    # a reflective write in a range() loop's body: xs[i] stays checked (no range proof across it)
    xs = [10, 20, 30]
    total = 0
    for i in range(len(xs)):
        setattr(d, key, xs[i])
        total += xs[i] + d.hp
    print("total", total)

    cargo: Any = getattr(d, "cargo")
    if isinstance(cargo, list):
        cargo.append(1)
    print("cargo", len(d.cargo))


if __name__ == "__main__":
    main()
