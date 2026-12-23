"""Classes deriving from generic classes of another module."""
from collections.abc import Iterator
from typing import Protocol

from repo import Event, Repo


class User:
    def __init__(self, name: str, age: int) -> None:
        self.name = name
        self.age = age


class Users(Repo[str, User]):
    title = "users"

    def key(self, value: User) -> str:
        return value.name

    def oldest(self) -> int:
        return max([u.age for u in self.each()])


class Squares(Repo[int, int]):
    def key(self, value: int) -> int:
        return value * value

    def each(self) -> Iterator[int]:
        yield -1
        yield from super().each()


class Tick(Event[int]):
    def later(self, n: int) -> "Tick":
        self.at += n
        self.payload += 1
        return self


class HasAbout(Protocol):
    def about(self) -> str: ...


def tell(x: HasAbout) -> str:
    return x.about()


def main() -> None:
    users = Users()
    print(users.add(User("ann", 30)), users.add(User("bob", 41)))
    u = users.find("bob")
    print(u.age if u is not None else -1, users.find("zed") is None, users.oldest(), users.about())
    s = Squares()
    print([s.add(n) for n in [1, 2, 3]], [v for v in s.each()], s.find(9), tell(s), tell(users))
    repos: list[Repo[int, int]] = [s]
    for r in repos:
        print(r.about(), [v for v in r.each()], r.add(5))
    t = Tick(3, at=2)
    print(t.later(4).described(), t.payload, t, Tick(1).at)


if __name__ == "__main__":
    main()
