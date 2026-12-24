"""typing.NewType: types of their own over int, float, str and bytes, which are their base when the program runs."""
from collections.abc import Callable
from dataclasses import dataclass
from typing import NewType

UserId = NewType("UserId", int)
OrderId = NewType("OrderId", int)
Name = NewType("Name", str)
Metres = NewType("Metres", float)
Key = NewType("Key", bytes)


@dataclass(frozen=True)
class User:
    id: UserId
    name: Name


def next_id(u: UserId) -> UserId:
    return UserId(u + 1)


def label(o: OrderId | None) -> str:
    return "none" if o is None else f"#{o}"


def first[T](xs: list[T]) -> T:
    return xs[0]


def far(m: Metres) -> Metres:
    return Metres(m * 2)


def find(us: dict[UserId, User], u: UserId) -> Name:
    return us[u].name if u in us else Name("?")


def apply(f: Callable[[UserId], UserId], u: UserId) -> UserId:
    return f(u)


def main() -> None:
    a = UserId(4)
    b = next_id(a)
    print(a, b, a + b, a == 4, a == b, a < b, type(a), repr(b), str(a), f"{b:03d}")
    if a == 4:
        print(a)
    us = {a: User(a, Name("ann")), b: User(b, Name("bob"))}
    print(find(us, a), find(us, UserId(9)), us[b], sorted(us))
    ids: list[UserId] = [b, a, UserId(1)]
    ids.sort()
    print(ids, first(ids), max(ids), sum(ids), {UserId(3)}, UserId(3) in {a, b})
    print(label(None), label(OrderId(3)), far(Metres(1.5)), Name("x").upper(), Name("x") + "y", Key(b"k") + b"z")
    print(apply(next_id, a), isinstance(a, int), hash(a) == hash(4), [UserId(i) for i in range(3)], int(a) * 2)
    big = UserId(10**20)
    print(big + 1, UserId(len("abc")), -a, bool(UserId(0)))
    n: int = a
    print(n)


main()
