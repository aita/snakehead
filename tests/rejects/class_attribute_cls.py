# error: 10:9: assigning cls.made, an attribute of the class the method is called on, is not supported yet: name the class (Counter.made)
"""cls.made = v assigns the attribute of the class the method is called on, which may be one that derives from it."""


class Counter:
    made = 0

    @classmethod
    def make(cls) -> None:
        cls.made = 1


class Other(Counter):
    pass


Other.make()
