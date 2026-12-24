# SPDX-License-Identifier: MIT
"""Each special method an operator, a built-in function or a statement calls takes room in a loop, so that a
collection may run in it: what its caller holds then is kept (the shadow stack, docs/memory.md)."""
from collections.abc import Iterator
from dataclasses import dataclass, field
from typing import Any

from snakehead.types import Ordered


def churn(n: int) -> int:
    """Room taken and let go."""
    total = 0
    for i in range(4):
        total += len([str(j + i) for j in range(n % 7 + 1)])
    return total


class Num:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = f"num {n}"

    def __eq__(self, other: object) -> bool:
        churn(self.n)
        return isinstance(other, Num) and self.n == other.n

    def __ne__(self, other: object) -> bool:
        churn(self.n)
        return not isinstance(other, Num) or self.n != other.n

    def __hash__(self) -> int:
        churn(self.n)
        return hash(self.n)

    def __lt__(self, other: "Num") -> bool:
        churn(self.n)
        return self.n < other.n

    def __le__(self, other: "Num") -> bool:
        churn(self.n)
        return self.n <= other.n

    def __gt__(self, other: "Num") -> bool:
        churn(self.n)
        return self.n > other.n

    def __ge__(self, other: "Num") -> bool:
        churn(self.n)
        return self.n >= other.n

    def __add__(self, other: "Num") -> "Num":
        churn(self.n)
        return Num(self.n + other.n)

    def __sub__(self, other: "Num") -> "Num":
        churn(self.n)
        return Num(self.n - other.n)

    def __mul__(self, other: "Num") -> "Num":
        churn(self.n)
        return Num(self.n * other.n)

    def __floordiv__(self, other: "Num") -> "Num":
        churn(self.n)
        return Num(self.n // other.n)

    def __mod__(self, other: "Num") -> "Num":
        churn(self.n)
        return Num(self.n % other.n)

    def __neg__(self) -> "Num":
        churn(self.n)
        return Num(-self.n)

    def __iadd__(self, other: "Num") -> "Num":
        churn(self.n)
        self.n += other.n
        return self

    def __bool__(self) -> bool:
        churn(self.n)
        return self.n != 0

    def __repr__(self) -> str:
        churn(self.n)
        return f"Num({self.n})"

    def __str__(self) -> str:
        churn(self.n)
        return self.name

    def __format__(self, spec: str) -> str:
        churn(self.n)
        return f"<{self.n}{spec}>"

    def __call__(self, k: int) -> int:
        churn(self.n)
        return self.n * k


class Box:
    def __init__(self, xs: list[Num]) -> None:
        self.xs = xs

    def __len__(self) -> int:
        churn(3)
        return len(self.xs)

    def __getitem__(self, i: int) -> Num:
        churn(i)
        return self.xs[i]

    def __setitem__(self, i: int, x: Num) -> None:
        churn(i)
        self.xs[i] = x

    def __contains__(self, x: Num) -> bool:
        churn(x.n)
        return x in self.xs

    def __iter__(self) -> Iterator[Num]:
        churn(2)
        return iter(self.xs)

    def __enter__(self) -> "Box":
        churn(1)
        return self

    def __exit__(self, *args: object) -> None:
        churn(1)


@dataclass
class Row:
    a: Num
    b: list[Num] = field(default_factory=list)

    def __post_init__(self) -> None:
        churn(self.a.n)
        self.b.append(Num(self.a.n + 1))


@dataclass
class Wide(Row):
    c: str = "c"


@dataclass
class Seen:
    a: str

    def __post_init__(self) -> None:
        churn(len(self.a))


# (one operator each, and nothing else that takes room)
def first(a: Num, b: Num) -> bool:
    return a > b


def differ(a: Num, b: Num) -> bool:
    return a != b


def same(a: Num, b: Num) -> bool:
    return a == b


def upper[T: Ordered](a: T, b: T) -> bool:
    return a > b


def lower[T: Ordered](a: T, b: T) -> bool:
    return a < b


def upper_same[T: Ordered](a: T, b: T) -> bool:
    return a >= b


def lower_same[T: Ordered](a: T, b: T) -> bool:
    return a <= b


def equal[T: Ordered](a: T, b: T) -> bool:
    return a == b


def unequal[T: Ordered](a: T, b: T) -> bool:
    return a != b


def true(a: Num) -> bool:
    return bool(a)


def negated(a: Num) -> bool:
    return not a


def one(a: Num, b: Num) -> Num:
    return a or b


def size(b: "Box") -> int:
    return len(b)


def holds(b: "Box", x: Num) -> bool:
    return x in b


def seen() -> Seen:
    return Seen("abc")


def hashed(a: Num) -> int:
    return hash(a)


def key_of(d: dict[Num, int], a: Num) -> bool:
    return a in d


def listed(xs: list[Num], a: Num) -> bool:
    return a in xs


def equal_lists(xs: list[Num], ys: list[Num]) -> bool:
    return xs != ys


def text(a: Num) -> str:
    return str(a)


def called(a: Num) -> int:
    return a(2)


def largest(xs: list[Num]) -> Num:
    best = xs[0]
    for x in xs:
        if x > best:
            best = x
    return best


def made(n: int) -> Row:
    return Row(Num(n))


def chosen[T: (Num, int)](a: T, b: T) -> T:
    return a if a > b else b


def compares(a: Num, b: Num) -> list[bool]:
    return [a == b, a != b, a < b, a <= b, a > b, a >= b, first(a, b), Num(1) > Num(2), Num(3) != Num(3), Num(4) <= Num(4), Num(4) >= Num(5)]


class Loud:
    """Its methods only print: in a program with threads a thread may wait for the output there, and others
    collect meanwhile."""

    def __init__(self, n: int) -> None:
        self.n = n

    def said(self, what: str, r: bool) -> bool:
        print(what, end=" ")
        return r

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        return isinstance(other, Loud) and self.n == other.n

    def __ne__(self, other: object) -> bool:
        print("ne", end=" ")
        return not isinstance(other, Loud) or self.n != other.n

    def __hash__(self) -> int:
        print("hash", end=" ")
        return self.n

    def __lt__(self, other: "Loud") -> bool:
        print("lt", end=" ")
        return self.n < other.n

    def __le__(self, other: "Loud") -> bool:
        print("le", end=" ")
        return self.n <= other.n

    def __gt__(self, other: "Loud") -> bool:
        print("gt", end=" ")
        return self.n > other.n

    def __ge__(self, other: "Loud") -> bool:
        print("ge", end=" ")
        return self.n >= other.n

    def __bool__(self) -> bool:
        print("bool", end=" ")
        return self.n != 0

    def __len__(self) -> int:
        print("len", end=" ")
        return self.n

    def __contains__(self, k: int) -> bool:
        print("contains", end=" ")
        return k == self.n

    def __str__(self) -> str:
        print("str", end=" ")
        return "loud"

    def __format__(self, spec: str) -> str:
        print("format", end=" ")
        return "formatted"

    def __call__(self) -> int:
        print("call", end=" ")
        return self.n

    def __getitem__(self, i: int) -> int:
        print("getitem", end=" ")
        return self.n + i

    def __setitem__(self, i: int, x: int) -> None:
        print("setitem", end=" ")
        self.n = x

    def __iadd__(self, other: int) -> "Loud":
        print("iadd", end=" ")
        self.n += other
        return self

    def __neg__(self) -> int:
        print("neg", end=" ")
        return -self.n

    def __enter__(self) -> int:
        print("enter", end=" ")
        return self.n

    def __exit__(self, *args: object) -> None:
        print("exit", end=" ")


class Vague:
    """Its other is Any."""

    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "Vague") -> bool:
        return self.n < other.n

    def __le__(self, other: "Vague") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "Vague") -> bool:
        return self.n > other.n

    def __ge__(self, other: "Vague") -> bool:
        return self.n >= other.n

    def __eq__(self, other: Any) -> bool:
        print("Vague.eq", end=" ")
        return isinstance(other, Vague) and self.n == other.n

    def __ne__(self, other: Any) -> bool:
        print("Vague.ne", end=" ")
        return not isinstance(other, Vague) or self.n != other.n

    def __hash__(self) -> int:
        return 1


@dataclass
class Told:
    a: int

    def __post_init__(self) -> None:
        print("post_init", end=" ")


@dataclass
class ToldMore(Told):
    b: Loud


def loud_gt(a: Loud, b: Loud) -> bool:
    return a > b


def loud_ne(a: Loud, b: Loud) -> bool:
    return a != b


def loud_eq(a: Loud, b: Loud) -> bool:
    return a == b


def loud_true(a: Loud) -> int:
    return 1 if a else 0


def loud_not(a: Loud) -> bool:
    return not a


def loud_len(a: Loud) -> int:
    return len(a)


def loud_in(a: Loud, k: int) -> bool:
    return k in a


def loud_hash(a: Loud) -> int:
    return hash(a)


def loud_key(d: dict[Loud, int], a: Loud) -> int:
    return d[a]


def loud_get(d: dict[Loud, int], a: Loud) -> int:
    return d.get(a, 0)


def loud_put(d: dict[Loud, int], a: Loud) -> None:
    d[a] = 1


def loud_member(s: set[Loud], a: Loud) -> bool:
    return a in s


def loud_listed(xs: list[Loud], a: Loud) -> bool:
    return a in xs


def loud_lists(xs: list[Loud], ys: list[Loud]) -> bool:
    return xs == ys


def loud_str(a: Loud) -> str:
    return str(a)


def loud_text(a: Loud) -> str:
    return f"{a}"


def loud_call(a: Loud) -> int:
    return a()


def loud_item(a: Loud) -> int:
    return a[1]


def loud_set(a: Loud) -> None:
    a[0] = 3


def loud_iadd(a: Loud) -> None:
    a += 1


def loud_neg(a: Loud) -> int:
    return -a


def loud_with(a: Loud) -> int:
    with a as n:
        return n


def loud_made() -> Told:
    return Told(1)


def loud_kept(a: Loud) -> ToldMore:
    return ToldMore(2, a)


def loud() -> None:
    a, b = Loud(1), Loud(2)
    print(loud_gt(a, b), loud_ne(a, b), loud_eq(a, b), upper(a, b), lower(a, b), upper_same(a, b), lower_same(a, b), equal(a, b), unequal(a, b))
    print(equal(Vague(1), Vague(1)), unequal(Vague(1), Vague(1)))
    print(loud_true(a), loud_not(a), loud_len(a), loud_in(a, 1), loud_hash(a), loud_str(a), loud_text(a), loud_call(a), loud_item(a))
    d = {a: 5}
    print(loud_key(d, a), loud_get(d, b), loud_member({a}, b), loud_listed([a], b), loud_lists([a, b], [a, Loud(2)]))
    loud_put(d, b)
    loud_set(b)
    loud_iadd(b)
    print(len(d), b.n, loud_neg(a), loud_with(a), loud_made().a, loud_kept(a).b.n, max([a, b]).n, min(a, b).n, [x.n for x in sorted([b, a])])


def main() -> None:
    a, b = Num(3), Num(4)
    print(compares(a, b))
    print(a + b, a - b, a * b, b // a, b % a, -a, a(5), repr(Num(1) + Num(2) * Num(3)))
    a += Num(1)
    print("yes" if a else "no", not Num(0), a and b, bool(Num(2)))
    print(f"{Num(5)} {Num(6):x} {Num(7)!r}", str(Num(9)), [Num(1), Num(2)])
    xs = [Num(k * 7 % 5) for k in range(8)]
    print(sorted(xs), max(xs), min(xs), largest(xs), xs.index(Num(2)), Num(3) in xs, xs.count(Num(1)))
    print({Num(1): Num(2), Num(3): Num(4)}, len({Num(1), Num(1), Num(2)}), [Num(1), Num(2)] == [Num(1), Num(2)], (Num(1), 2) == (Num(1), 2),
          (Num(2), Num(1)) != (Num(2), Num(1)))
    box = Box([Num(1), Num(2)])
    box[0] = Num(9)
    print(len(box), box[0], Num(2) in box, [x.n for x in box], bool(box))
    with Box([Num(1)]) as inner:
        print(inner[0], sum(x.n for x in inner))
    print(made(2), Row(Num(5), [Num(6)]), Wide(Num(7)), Wide(Num(8), [Num(9)], "d"))
    print(first(Num(1), Num(2)), differ(Num(1), Num(2)), same(Num(1), Num(1)), upper(Num(2), Num(1)), lower(Num(2), Num(1)), upper_same(Num(2), Num(2)),
          lower_same(Num(1), Num(2)), equal(Num(1), Num(1)), unequal(Num(1), Num(1)), true(Num(1)), negated(Num(1)), one(Num(0), Num(1)))
    print(size(box), holds(box, Num(2)), seen(), hashed(Num(4)), key_of({Num(1): 1}, Num(1)), listed([Num(1)], Num(1)), equal_lists([Num(1)], [Num(2)]), text(Num(5)), called(Num(6)))
    print(chosen(Num(3), Num(2)), chosen(3, 4), Row(Num(1)) == Row(Num(1)))

    loud()


if __name__ == "__main__":
    main()
