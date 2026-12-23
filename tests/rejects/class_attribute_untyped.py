# error: 6:5: an object is given a xs of its own over the class's: annotate it here (xs: T = ...)
"""The type of an attribute objects are given too is written where it is no plain literal."""


class Bag:
    xs = [1]

    def clear(self) -> None:
        self.xs = [0]


Bag().clear()
