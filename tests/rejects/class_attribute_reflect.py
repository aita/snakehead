# error: 13:19: hasattr() with a computed name of a Bag is not supported yet: Bag has an attribute that objects are given over the class's
"""A computed name of an object that has an attribute over the class's."""


class Bag:
    size = 1

    def __init__(self) -> None:
        self.size = 2


for name in ["size"]:
    print(hasattr(Bag(), name))
