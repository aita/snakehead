# error: 9:9: count is a constant of the class Counter: assigning it through an object is not supported yet (name the class, Counter.count)
"""A field of the name of a constant of the class is not supported."""


class Counter:
    count = 0

    def __init__(self) -> None:
        self.count = 1


Counter()
