# error: 21:14: __iter__ of Bag must give an iterator: an Iterator[T] (a generator, or iter() of something), or an object of a class with __next__
"""An __iter__ that gives an object of a class without a __next__."""


class Items:
    def __init__(self) -> None:
        self.n = 0

    def after(self) -> int:
        self.n += 1
        return self.n


class Bag:
    def __iter__(self) -> Items:
        return Items()


def main() -> None:
    # (CPython: TypeError: iter() returned non-iterator of type 'Items')
    for x in Bag():
        print(x)


main()
