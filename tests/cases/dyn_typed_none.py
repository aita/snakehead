# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""None where a hint allows it and where it does not, stored by dynamic code into the dicts, sets, lists and tuples of typed code: typed
code would call a method of it (docs/differences.md)"""
from __future__ import annotations

from enum import IntEnum


class Animal:
    def __init__(self, n: str) -> None:
        self.n = n

    def speak(self) -> str:
        return self.n


class Level(IntEnum):
    HIGH = 3


class Zoo:
    def __init__(self) -> None:
        self.o: dict[str, Animal | None] = {"k": None}
        self.d: dict[str, Animal] = {"k": Animal("d")}
        self.ol: list[Animal | None] = [None]
        self.l: list[Animal] = [Animal("l")]
        self.t: dict[str, tuple[Animal | None, int]] = {"k": (None, 1)}
        self.oo: dict[str, dict[str, Animal | None]] = {"k": {"k": None}}
        self.i: dict[str, int | None] = {"k": None}
        self.s: dict[str, str | None] = {"k": None}
        self.keys: dict[Animal, int] = {Animal("a"): 1}
        self.dl: dict[str, list[Animal]] = {"k": [Animal("dl")]}
        self.dt: dict[str, tuple[Animal, int]] = {"k": (Animal("dt"), 1)}
        self.dd: dict[str, dict[str, Animal]] = {"k": {"k": Animal("dd")}}
        self.a: Animal = Animal("a")
        self.tu: tuple[Animal, int] = (Animal("tu"), 1)
        self.many: dict[str, tuple[int, ...]] = {}
        self.manys: list[tuple[int, ...]] = [(0,)]
        self.ints: dict[str, int] = {}
        self.li: list[int] = [0]
        self.di: dict[str, dict[str, int]] = {"k": {"k": 1}}

    def ro(self) -> str:
        a = self.o["k"]
        return "none" if a is None else a.speak()

    def rt(self) -> str:
        a = self.t["k"][0]
        return "none" if a is None else a.speak()

    def roo(self) -> str:
        a = self.oo["k"]["k"]
        return "none" if a is None else a.speak()

    def ri(self) -> int:
        a = self.i["k"]
        return -1 if a is None else a + 1

    def rs(self) -> int:
        a = self.s["k"]
        return -1 if a is None else len(a)

    def read(self) -> str:
        return self.d["k"].speak() + self.l[0].speak() + self.dl["k"][0].speak() + self.dt["k"][0].speak() + self.dd["k"]["k"].speak() + self.a.speak() + self.tu[0].speak()

    def rdi(self) -> int:
        return self.di["k"]["k"] + 1


def take(d: dict[str, Animal]) -> str:
    return d["k"].speak()


def keep(z: Zoo, d: dict[str, Animal]) -> str:
    z.d = d
    return d["k"].speak()


def take_o(d: dict[str, Animal | None]) -> int:
    return len(d)


def keep_o(z: Zoo, d: dict[str, Animal | None]) -> None:
    z.o = d
    z.o["k"] = None


def take_l(d: list[Animal]) -> str:
    return d[0].speak()


def keep_l(z: Zoo, d: list[Animal]) -> str:
    z.l = d
    return z.l[0].speak()


def put(d, k, v):
    d[k] = v
    return d[k]


def nothing():
    return None


def anys(x):
    return [x][0]


def ior(d, x):
    d |= x


CASES = {
    "many": lambda z: (put(z.many, "k", (1, 2)), z.many),
    "many of a list": lambda z: put(z.many, "k", [1]),
    "many of another": lambda z: put(z.many, "k", ("s",)),
    "many in a list, of a list": lambda z: put(z.manys, 0, [1]),
    "member of an IntEnum": lambda z: put(z.ints, "k", Level.HIGH),
    "member in a list": lambda z: put(z.li, 0, Level.HIGH),
    "given with a bool": lambda z: put(z.di, "k", {"a": True}),
    "d": lambda z: (put(z.d, "k", nothing()), z.read()),
    "d update": lambda z: (z.d.update({"k": None}), z.read()),
    "d update kw": lambda z: (z.d.update(k=None), z.read()),
    "d ior": lambda z: (ior(z.d, {"k": None}), z.read()),
    "d setdefault": lambda z: (z.d.clear(), z.d.setdefault("k", None), z.read()),
    "d setdefault alone": lambda z: (z.d.clear(), z.d.setdefault("k"), z.read()),
    "d setitem": lambda z: (z.d.__setitem__("k", None), z.read()),
    "key": lambda z: (put(z.keys, nothing(), 1), len(z.keys)),
    "list item": lambda z: (put(z.l, 0, nothing()), z.read()),
    "list append": lambda z: (z.l.append(None), len(z.l)),
    "list in dict": lambda z: (put(z.dl["k"], 0, nothing()), z.read()),
    "list to dict": lambda z: (put(z.dl, "k", [nothing()]), z.read()),
    "none for list": lambda z: (put(z.dl, "k", nothing()), z.read()),
    "tuple to dict": lambda z: (put(z.dt, "k", (nothing(), 1)), z.read()),
    "none for tuple": lambda z: (put(z.dt, "k", nothing()), z.read()),
    "dict in dict": lambda z: (put(z.dd["k"], "k", nothing()), z.read()),
    "dict to dict": lambda z: (put(z.dd, "k", {"k": nothing()}), z.read()),
    "none for dict": lambda z: (put(z.dd, "k", nothing()), z.read()),
    "field": lambda z: (setattr(z, "a", nothing()), z.read()),
    "field dict": lambda z: (setattr(z, "d", {"k": nothing()}), z.read()),
    "field list": lambda z: (setattr(z, "l", [nothing()]), z.read()),
    "field tuple": lambda z: (setattr(z, "tu", (nothing(), 1)), z.read()),
    "none for field dict": lambda z: (setattr(z, "d", nothing()), z.read()),
    "o none": lambda z: (put(z.o, "k", nothing()), z.ro(), "k" in z.o, z.o.get("k")),
    "o animal": lambda z: (put(z.o, "k", Animal("x")).n, z.ro(), z.o.pop("k").n, len(z.o)),
    "o wrong": lambda z: put(z.o, "k", 1),
    "o update": lambda z: (z.o.update({"k": Animal("u"), "n": None}), z.ro(), z.o["n"]),
    "o setdefault": lambda z: (z.o.setdefault("q"), z.o.setdefault("w", None), len(z.o)),
    "t": lambda z: (put(z.t, "k", (None, 2)), z.rt(), z.t["k"]),
    "t animal": lambda z: (put(z.t, "k", (Animal("t"), 2))[1], z.rt()),
    "oo": lambda z: (put(z.oo["k"], "k", Animal("oo")).n, z.roo(), put(z.oo, "k", {"k": None}), z.roo()),
    "oo wrong": lambda z: put(z.oo, "k", {"k": "s"}),
    "i": lambda z: (put(z.i, "k", 3), z.ri(), put(z.i, "k", None), z.ri()),
    "i bool": lambda z: (put(z.i, "k", True) == 1, z.ri()),
    "i wrong": lambda z: put(z.i, "k", "x"),
    "i wrong update": lambda z: z.i.update({"k": "x"}),
    "i wrong update kw": lambda z: z.i.update(k="x"),
    "i wrong ior": lambda z: ior(z.i, {"k": "x"}),
    "i wrong setdefault": lambda z: z.i.setdefault("n", "x"),
    "i float": lambda z: put(z.i, "k", 1.5),
    "s": lambda z: (put(z.s, "k", "abc"), z.rs(), put(z.s, "k", None), z.rs()),
    "s wrong": lambda z: put(z.s, "k", 1),
    "di wrong": lambda z: put(z.di, "k", 5),
    "di wrong str": lambda z: put(z.di, "k", "s"),
    "di wrong none": lambda z: put(z.di, "k", None),
    "di wrong list": lambda z: put(z.di, "k", [1]),
    "di": lambda z: (put(z.di, "k", {"k": 6}), z.rdi()),
    "given o as d": lambda z: take(anys(z.o)),
    "kept o as d": lambda z: keep(z, anys(z.o)),
    "given d as o": lambda z: take_o(anys(z.d)),
    "kept d as o": lambda z: (keep_o(z, anys(z.d)), z.d["k"]),
    "kept d as o, read": lambda z: (keep_o(z, anys(z.d)), take(z.d)),
    "given ol as l": lambda z: take_l(anys(z.ol)),
    "kept ol as l": lambda z: keep_l(z, anys(z.ol)),
    "kept plain": lambda z: (keep_o(z, {"k": Animal("p")}), z.ro()),
    "kept same": lambda z: (keep_o(z, anys(z.o)), z.ro()),
    "text": lambda z: (repr(z.o), repr(z.t), z.o == {"k": None}),
}


def main() -> None:
    for name, f in CASES.items():
        try:
            print(name, f(Zoo()))
        except (TypeError, AttributeError):   # (the words are in dyn_typed_dict_refused)
            print(name, "refused")


if __name__ == "__main__":
    main()
