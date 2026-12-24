"""A method that iterates another class's generator method: the generator's struct comes after every
class in the C++, so the method's body does too, in a generic class and in a release build's header."""
from collections.abc import Iterator


class Bag:
    def __init__(self, n: int) -> None:
        self.n = n

    def each(self) -> Iterator[int]:
        for i in range(self.n):
            yield i

    @staticmethod
    def pair() -> Iterator[str]:
        yield "a"
        yield "b"


class User:
    def __init__(self, bag: Bag) -> None:
        self.bag = bag

    def total(self) -> int:
        t = 0
        for i in self.bag.each():
            t += i
        return t

    def squares(self) -> list[int]:
        return [i * i for i in self.bag.each() if i % 2 == 1]

    def names(self) -> str:
        return "".join(s for s in Bag.pair())


class Tagged[T]:
    def __init__(self, bag: Bag, tag: T) -> None:
        self.bag = bag
        self.tag = tag

    def tags(self) -> list[T]:
        out: list[T] = []
        for _ in self.bag.each():
            out.append(self.tag)
        return out

    def highest(self) -> int:
        return max(i for i in self.bag.each())


def main() -> None:
    user = User(Bag(6))
    print(user.total(), user.squares(), user.names())
    print(Tagged(Bag(3), "x").tags(), Tagged(Bag(4), 1.5).highest())


main()
