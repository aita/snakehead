# error: 16:7: Bag.has with an Any for its T is not supported: its body compares values of T, and an Any must be narrowed before it is compared (give it values of one type)
# A method of a generic class that compares, called: one that nothing calls is no error
from typing import Any


class Bag[T]:
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def has(self, x: T) -> bool:
        return x in self.xs


xs: list[Any] = [1, "a"]
print(len(Bag(xs).xs))
print(Bag(xs).has("a"))
