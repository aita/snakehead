# error: 9:9: an augmented assignment to xs, a list[int] of the class that an object is given one of too, is not supported yet: write o.xs = o.xs + ... for a new one
"""`self.xs += v` extends the class's list and gives it to the object."""


class Bag:
    xs: list[int] = [1]

    def add(self) -> None:
        self.xs += [2]


Bag().add()
print(Bag.xs)
