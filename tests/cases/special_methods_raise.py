# Every special method that raises, run by an operator, a conversion, a statement or the runtime's own code (a text, a
# comparison, a hash), on an ordinary class, a frozen dataclass, a NamedTuple, an Enum, and through what holds one: nothing
# after it runs.
from collections.abc import Iterator
from dataclasses import dataclass
from enum import Enum
from typing import NamedTuple


class Plain:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, o: object) -> bool:
        if self.x > 1:
            raise ValueError("__eq__")
        return isinstance(o, Plain) and self.x == o.x

    def __hash__(self) -> int:
        if self.x > 1:
            raise ValueError("__hash__")
        return self.x

    def __str__(self) -> str:
        if self.x > 1:
            raise ValueError("__str__")
        return "Plain"

    def __repr__(self) -> str:
        if self.x > 1:
            raise ValueError("__repr__")
        return "Plain()"

    def __lt__(self, o: "Plain") -> bool:
        if self.x > 1:
            raise ValueError("__lt__")
        return self.x < o.x

    def __neg__(self) -> int:
        if self.x > 1:
            raise ValueError("__neg__")
        return -self.x

    def __abs__(self) -> int:
        if self.x > 1:
            raise ValueError("__abs__")
        return self.x

    def __invert__(self) -> int:
        if self.x > 1:
            raise ValueError("__invert__")
        return ~self.x

    def __radd__(self, o: int) -> int:
        if self.x > 1:
            raise ValueError("__radd__")
        return o + self.x

    def __mul__(self, o: "Plain") -> "Plain":
        if self.x > 1:
            raise ValueError("__mul__")
        return o

    def __bool__(self) -> bool:
        if self.x > 1:
            raise ValueError("__bool__")
        return True

    def __len__(self) -> int:
        if self.x > 1:
            raise ValueError("__len__")
        return 1

    def __contains__(self, i: int) -> bool:
        if self.x > 1:
            raise ValueError("__contains__")
        return i == self.x

    def __getitem__(self, i: int) -> int:
        if self.x > 1:
            raise ValueError("__getitem__")
        return i

    def __iter__(self) -> Iterator[int]:
        if self.x > 1:
            raise ValueError("__iter__")
        return iter([self.x])

    def __int__(self) -> int:
        if self.x > 1:
            raise ValueError("__int__")
        return self.x

    def __float__(self) -> float:
        if self.x > 1:
            raise ValueError("__float__")
        return 1.0

    def __call__(self, i: int) -> int:
        if self.x > 1:
            raise ValueError("__call__")
        return i

    def __format__(self, spec: str) -> str:
        if self.x > 1:
            raise ValueError("__format__")
        return spec


@dataclass(frozen=True)
class Frozen:
    x: int

    def __eq__(self, o: object) -> bool:
        if self.x > 1:
            raise ValueError("__eq__")
        return isinstance(o, Frozen) and self.x == o.x

    def __hash__(self) -> int:
        if self.x > 1:
            raise ValueError("__hash__")
        return self.x

    def __str__(self) -> str:
        if self.x > 1:
            raise ValueError("__str__")
        return "Frozen"

    def __repr__(self) -> str:
        if self.x > 1:
            raise ValueError("__repr__")
        return "Frozen()"

    def __lt__(self, o: "Frozen") -> bool:
        if self.x > 1:
            raise ValueError("__lt__")
        return self.x < o.x

    def __neg__(self) -> int:
        if self.x > 1:
            raise ValueError("__neg__")
        return -self.x

    def __abs__(self) -> int:
        if self.x > 1:
            raise ValueError("__abs__")
        return self.x

    def __invert__(self) -> int:
        if self.x > 1:
            raise ValueError("__invert__")
        return ~self.x

    def __radd__(self, o: int) -> int:
        if self.x > 1:
            raise ValueError("__radd__")
        return o + self.x

    def __mul__(self, o: "Frozen") -> "Frozen":
        if self.x > 1:
            raise ValueError("__mul__")
        return o

    def __bool__(self) -> bool:
        if self.x > 1:
            raise ValueError("__bool__")
        return True

    def __len__(self) -> int:
        if self.x > 1:
            raise ValueError("__len__")
        return 1

    def __contains__(self, i: int) -> bool:
        if self.x > 1:
            raise ValueError("__contains__")
        return i == self.x

    def __getitem__(self, i: int) -> int:
        if self.x > 1:
            raise ValueError("__getitem__")
        return i

    def __iter__(self) -> Iterator[int]:
        if self.x > 1:
            raise ValueError("__iter__")
        return iter([self.x])

    def __int__(self) -> int:
        if self.x > 1:
            raise ValueError("__int__")
        return self.x

    def __float__(self) -> float:
        if self.x > 1:
            raise ValueError("__float__")
        return 1.0

    def __call__(self, i: int) -> int:
        if self.x > 1:
            raise ValueError("__call__")
        return i

    def __format__(self, spec: str) -> str:
        if self.x > 1:
            raise ValueError("__format__")
        return spec


class Named(NamedTuple):
    x: int

    def __eq__(self, o: object) -> bool:
        if self.x > 1:
            raise ValueError("__eq__")
        return isinstance(o, Named) and self.x == o.x

    def __hash__(self) -> int:
        if self.x > 1:
            raise ValueError("__hash__")
        return self.x

    def __str__(self) -> str:
        if self.x > 1:
            raise ValueError("__str__")
        return "Named"

    def __repr__(self) -> str:
        if self.x > 1:
            raise ValueError("__repr__")
        return "Named()"


class Color(Enum):
    RED = 1
    BLUE = 2

    def __str__(self) -> str:
        if self is Color.BLUE:
            raise ValueError("Color.__str__")
        return "red"

    def __repr__(self) -> str:
        if self is Color.BLUE:
            raise ValueError("Color.__repr__")
        return "Red"


@dataclass
class Holder:
    p: Plain
    c: Color = Color.RED


# (it inherits what @dataclass generates)
class Below(Holder):
    pass


# A value whose own __ne__ takes any object, and one that is entered
@dataclass(frozen=True)
class Differs:
    x: int

    def __ne__(self, o: object) -> bool:
        if self.x > 1:
            raise ValueError("__ne__")
        return False

    def __enter__(self) -> int:
        if self.x > 2:
            raise ValueError("__enter__")
        return self.x

    def __exit__(self, a: object, b: object, c: object) -> None:
        if self.x > 1:
            raise ValueError("__exit__")


def plain(v: Plain, w: Plain, seen: list[str]) -> None:
    try:
        v == w
        seen.append("after v == w")
    except ValueError as e:
        print(e)
    try:
        v != w
        seen.append("after v != w")
    except ValueError as e:
        print(e)
    try:
        w in [v]
        seen.append("after w in [v]")
    except ValueError as e:
        print(e)
    try:
        [v] == [w]
        seen.append("after [v] == [w]")
    except ValueError as e:
        print(e)
    try:
        {v: 1}
        seen.append("after {v: 1}")
    except ValueError as e:
        print(e)
    try:
        {v}
        seen.append("after {v}")
    except ValueError as e:
        print(e)
    try:
        hash(v)
        seen.append("after hash(v)")
    except ValueError as e:
        print(e)
    try:
        str(v)
        seen.append("after str(v)")
    except ValueError as e:
        print(e)
    try:
        repr(v)
        seen.append("after repr(v)")
    except ValueError as e:
        print(e)
    try:
        f"{v}"
        seen.append("after f'{v}'")
    except ValueError as e:
        print(e)
    try:
        f"{v!r}"
        seen.append("after f'{v!r}'")
    except ValueError as e:
        print(e)
    try:
        str([v])
        seen.append("after str([v])")
    except ValueError as e:
        print(e)
    try:
        str({1: v})
        seen.append("after str({1: v})")
    except ValueError as e:
        print(e)
    try:
        "%s" % (v,)
        seen.append("after '%s' % (v,)")
    except ValueError as e:
        print(e)
    try:
        "{}".format(v)
        seen.append("after '{}'.format(v)")
    except ValueError as e:
        print(e)
    try:
        print(v)
        seen.append("after print(v)")
    except ValueError as e:
        print(e)
    try:
        print([v])
        seen.append("after print([v])")
    except ValueError as e:
        print(e)
    try:
        v < w
        seen.append("after v < w")
    except ValueError as e:
        print(e)
    try:
        sorted([w, v])
        seen.append("after sorted([w, v])")
    except ValueError as e:
        print(e)
    try:
        -v
        seen.append("after -v")
    except ValueError as e:
        print(e)
    try:
        abs(v)
        seen.append("after abs(v)")
    except ValueError as e:
        print(e)
    try:
        ~v
        seen.append("after ~v")
    except ValueError as e:
        print(e)
    try:
        1 + v
        seen.append("after 1 + v")
    except ValueError as e:
        print(e)
    try:
        v * w
        seen.append("after v * w")
    except ValueError as e:
        print(e)
    try:
        not v
        seen.append("after not v")
    except ValueError as e:
        print(e)
    try:
        len(v)
        seen.append("after len(v)")
    except ValueError as e:
        print(e)
    try:
        1 in v
        seen.append("after 1 in v")
    except ValueError as e:
        print(e)
    try:
        v[0]
        seen.append("after v[0]")
    except ValueError as e:
        print(e)
    try:
        list(v)
        seen.append("after list(v)")
    except ValueError as e:
        print(e)
    try:
        int(v)
        seen.append("after int(v)")
    except ValueError as e:
        print(e)
    try:
        float(v)
        seen.append("after float(v)")
    except ValueError as e:
        print(e)
    try:
        v(1)
        seen.append("after v(1)")
    except ValueError as e:
        print(e)
    try:
        min(w, v)
        seen.append("after min(w, v)")
    except ValueError as e:
        print(e)
    try:
        if v:
            seen.append("in the if")
        seen.append("after if v")
    except ValueError as e:
        print(e)
    try:
        for _ in v:
            seen.append("a round")
        seen.append("after for _ in v")
    except ValueError as e:
        print(e)
    try:
        while v:
            seen.append("in the while")
            break
        seen.append("after while v")
    except ValueError as e:
        print(e)
    try:
        f"{v:3}"
        seen.append("after f'{v:3}'")
    except ValueError as e:
        print(e)


def frozen(v: Frozen, w: Frozen, seen: list[str]) -> None:
    try:
        v == w
        seen.append("after v == w")
    except ValueError as e:
        print(e)
    try:
        v != w
        seen.append("after v != w")
    except ValueError as e:
        print(e)
    try:
        w in [v]
        seen.append("after w in [v]")
    except ValueError as e:
        print(e)
    try:
        [v] == [w]
        seen.append("after [v] == [w]")
    except ValueError as e:
        print(e)
    try:
        {v: 1}
        seen.append("after {v: 1}")
    except ValueError as e:
        print(e)
    try:
        {v}
        seen.append("after {v}")
    except ValueError as e:
        print(e)
    try:
        hash(v)
        seen.append("after hash(v)")
    except ValueError as e:
        print(e)
    try:
        str(v)
        seen.append("after str(v)")
    except ValueError as e:
        print(e)
    try:
        repr(v)
        seen.append("after repr(v)")
    except ValueError as e:
        print(e)
    try:
        f"{v}"
        seen.append("after f'{v}'")
    except ValueError as e:
        print(e)
    try:
        f"{v!r}"
        seen.append("after f'{v!r}'")
    except ValueError as e:
        print(e)
    try:
        str([v])
        seen.append("after str([v])")
    except ValueError as e:
        print(e)
    try:
        str({1: v})
        seen.append("after str({1: v})")
    except ValueError as e:
        print(e)
    try:
        "%s" % (v,)
        seen.append("after '%s' % (v,)")
    except ValueError as e:
        print(e)
    try:
        "{}".format(v)
        seen.append("after '{}'.format(v)")
    except ValueError as e:
        print(e)
    try:
        print(v)
        seen.append("after print(v)")
    except ValueError as e:
        print(e)
    try:
        print([v])
        seen.append("after print([v])")
    except ValueError as e:
        print(e)
    try:
        v < w
        seen.append("after v < w")
    except ValueError as e:
        print(e)
    try:
        sorted([w, v])
        seen.append("after sorted([w, v])")
    except ValueError as e:
        print(e)
    try:
        -v
        seen.append("after -v")
    except ValueError as e:
        print(e)
    try:
        abs(v)
        seen.append("after abs(v)")
    except ValueError as e:
        print(e)
    try:
        ~v
        seen.append("after ~v")
    except ValueError as e:
        print(e)
    try:
        1 + v
        seen.append("after 1 + v")
    except ValueError as e:
        print(e)
    try:
        v * w
        seen.append("after v * w")
    except ValueError as e:
        print(e)
    try:
        not v
        seen.append("after not v")
    except ValueError as e:
        print(e)
    try:
        len(v)
        seen.append("after len(v)")
    except ValueError as e:
        print(e)
    try:
        1 in v
        seen.append("after 1 in v")
    except ValueError as e:
        print(e)
    try:
        v[0]
        seen.append("after v[0]")
    except ValueError as e:
        print(e)
    try:
        list(v)
        seen.append("after list(v)")
    except ValueError as e:
        print(e)
    try:
        int(v)
        seen.append("after int(v)")
    except ValueError as e:
        print(e)
    try:
        float(v)
        seen.append("after float(v)")
    except ValueError as e:
        print(e)
    try:
        v(1)
        seen.append("after v(1)")
    except ValueError as e:
        print(e)
    try:
        min(w, v)
        seen.append("after min(w, v)")
    except ValueError as e:
        print(e)
    try:
        if v:
            seen.append("in the if")
        seen.append("after if v")
    except ValueError as e:
        print(e)
    try:
        for _ in v:
            seen.append("a round")
        seen.append("after for _ in v")
    except ValueError as e:
        print(e)
    try:
        while v:
            seen.append("in the while")
            break
        seen.append("after while v")
    except ValueError as e:
        print(e)
    try:
        f"{v:3}"
        seen.append("after f'{v:3}'")
    except ValueError as e:
        print(e)


def named(v: Named, w: Named, seen: list[str]) -> None:
    try:
        v == w
        seen.append("after v == w")
    except ValueError as e:
        print(e)
    try:
        w in [v]
        seen.append("after w in [v]")
    except ValueError as e:
        print(e)
    try:
        [v] == [w]
        seen.append("after [v] == [w]")
    except ValueError as e:
        print(e)
    try:
        {v: 1}
        seen.append("after {v: 1}")
    except ValueError as e:
        print(e)
    try:
        {v}
        seen.append("after {v}")
    except ValueError as e:
        print(e)
    try:
        hash(v)
        seen.append("after hash(v)")
    except ValueError as e:
        print(e)
    try:
        str(v)
        seen.append("after str(v)")
    except ValueError as e:
        print(e)
    try:
        repr(v)
        seen.append("after repr(v)")
    except ValueError as e:
        print(e)
    try:
        f"{v}"
        seen.append("after f'{v}'")
    except ValueError as e:
        print(e)
    try:
        f"{v!r}"
        seen.append("after f'{v!r}'")
    except ValueError as e:
        print(e)
    try:
        str([v])
        seen.append("after str([v])")
    except ValueError as e:
        print(e)
    try:
        str({1: v})
        seen.append("after str({1: v})")
    except ValueError as e:
        print(e)
    try:
        "%s" % (v,)
        seen.append("after '%s' % (v,)")
    except ValueError as e:
        print(e)
    try:
        "{}".format(v)
        seen.append("after '{}'.format(v)")
    except ValueError as e:
        print(e)
    try:
        print(v)
        seen.append("after print(v)")
    except ValueError as e:
        print(e)
    try:
        print([v])
        seen.append("after print([v])")
    except ValueError as e:
        print(e)


def enum(v: Color, w: Color, seen: list[str]) -> None:
    try:
        str(v)
        seen.append("after str(v)")
    except ValueError as e:
        print(e)
    try:
        repr(v)
        seen.append("after repr(v)")
    except ValueError as e:
        print(e)
    try:
        f"{v}"
        seen.append("after f'{v}'")
    except ValueError as e:
        print(e)
    try:
        f"{v!r}"
        seen.append("after f'{v!r}'")
    except ValueError as e:
        print(e)
    try:
        str([v])
        seen.append("after str([v])")
    except ValueError as e:
        print(e)
    try:
        str({1: v})
        seen.append("after str({1: v})")
    except ValueError as e:
        print(e)
    try:
        "%s" % (v,)
        seen.append("after '%s' % (v,)")
    except ValueError as e:
        print(e)
    try:
        "{}".format(v)
        seen.append("after '{}'.format(v)")
    except ValueError as e:
        print(e)
    try:
        print(v)
        seen.append("after print(v)")
    except ValueError as e:
        print(e)
    try:
        print([v])
        seen.append("after print([v])")
    except ValueError as e:
        print(e)
    try:
        str([v, None])
        seen.append("after str([v, None])")
    except ValueError as e:
        print(e)
    try:
        str((1, v))
        seen.append("after str((1, v))")
    except ValueError as e:
        print(e)


def held(p: Plain, q: Plain, c: Color, seen: list[str]) -> None:
    try:
        Holder(p) == Holder(q)
        seen.append("after Holder(p) == Holder(q)")
    except ValueError as e:
        print(e)
    try:
        Holder(p) != Holder(q)
        seen.append("after Holder(p) != Holder(q)")
    except ValueError as e:
        print(e)
    try:
        Below(p) == Below(q)
        seen.append("after Below(p) == Below(q)")
    except ValueError as e:
        print(e)
    try:
        Holder(q) in [Holder(p)]
        seen.append("after Holder(q) in [Holder(p)]")
    except ValueError as e:
        print(e)
    try:
        str(Holder(p))
        seen.append("after str(Holder(p))")
    except ValueError as e:
        print(e)
    try:
        str(Below(p))
        seen.append("after str(Below(p))")
    except ValueError as e:
        print(e)
    try:
        str(Holder(q, c))
        seen.append("after str(Holder(q, c))")
    except ValueError as e:
        print(e)
    try:
        f"{Below(q, c)}"
        seen.append("after f'{Below(q, c)}'")
    except ValueError as e:
        print(e)
    try:
        str([Holder(q, c)])
        seen.append("after str([Holder(q, c)])")
    except ValueError as e:
        print(e)


def differs(v: Differs, seen: list[str]) -> None:
    try:
        v != v
        seen.append("after !=")
    except ValueError as e:
        print(e)
    try:
        with v as x:
            seen.append(f"in the with of {x}")
        seen.append("after the with")
    except ValueError as e:
        print(e)


def main() -> None:
    seen: list[str] = []
    plain(Plain(2), Plain(1), seen)
    frozen(Frozen(2), Frozen(1), seen)
    named(Named(2), Named(1), seen)
    enum(Color.BLUE, Color.RED, seen)
    held(Plain(2), Plain(1), Color.BLUE, seen)
    for i in range(1, 4):
        differs(Differs(i), seen)
    print(seen)


main()
