# A module variable a generator narrowed: the module's top may assign it between two steps, so a read
# after a yield tests it again, and raises where CPython's operation on the other type does.
from collections.abc import Callable, Iterator


class Node:
    def __init__(self, number: int) -> None:
        self.number = number


value: int | str = 1
current: Node | None = Node(5)


def steps() -> Iterator[int]:
    if isinstance(value, int):
        yield value + 1
        yield value + 1


def forever() -> Iterator[int]:
    if isinstance(value, int):
        while True:
            yield value + 10


def numbers() -> Iterator[int]:
    if current is not None:
        yield current.number
        yield current.number


class Reader:
    def steps(self) -> Iterator[int]:
        if isinstance(value, int):
            yield value + 2
            yield value + 2


def put() -> int:
    global value
    value = "put"
    return 1


def resumed() -> int:
    # the call between the test and the read assigns it
    if isinstance(value, int):
        first = next(steps())
        return first + put() + value
    return 0


class Putting:
    def __enter__(self) -> None:
        pass

    def __exit__(self, kind: object, error: object, trace: object) -> None:
        put()


def after_with() -> int:
    if isinstance(value, int):
        with Putting():
            print("inside", value + 1)
        return value + 1
    return 0


def attempt(f: Callable[[], int]) -> None:
    try:
        print(f())
    except TypeError:
        print("TypeError")


def advance(g: Iterator[int]) -> None:
    attempt(lambda: next(g))


one = steps()
two = forever()
three = Reader().steps()
for g in [one, two, three]:
    advance(g)
value = 7
advance(two)
value = "text"
for g in [one, two, three]:
    advance(g)

four = numbers()
print(next(four))
current = None
try:
    print(next(four))
except AttributeError as e:
    print(e)

value = 1
attempt(resumed)
value = 1
attempt(after_with)
