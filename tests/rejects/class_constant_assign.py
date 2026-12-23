# error: 9:9: made is a constant of the class Counter: assigning it is not supported
"""A constant of a class is not assigned, through an object or the class."""


class Counter:
    made = 0

    def __init__(self) -> None:
        Counter.made += 1


Counter()
