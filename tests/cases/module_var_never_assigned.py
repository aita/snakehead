# Module variables whose assignment is in code that never runs: a function's read raises NameError, and
# one that assigns the variable first makes it one.
from collections.abc import Callable

number: int
if False:
    number = 3

names: list[str]
while False:
    names = []

either: int | str
if True:
    pass
else:
    either = 1

item: int
if False:
    for item in range(3):
        pass

after: int
while True:
    break
    after = 3

chosen: int
if False:
    chosen = 1
else:
    chosen = 2


def read_number() -> int:
    return number


def read_names() -> int:
    return len(names)


def read_either() -> int:
    return either if isinstance(either, int) else 0


def read_item() -> int:
    return item


def read_after() -> int:
    return after


def read_chosen() -> int:
    return chosen


def add() -> int:
    global number
    number += 1
    return number


def put() -> None:
    global number
    number = 4


def attempt(f: Callable[[], int]) -> None:
    try:
        print(f())
    except NameError as e:
        print(e)


for f in [
    read_number,
    read_names,
    read_either,
    read_item,
    read_after,
    read_chosen,
    add,
]:
    attempt(f)
put()
attempt(add)
attempt(read_number)
