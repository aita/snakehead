# error: 12:19: a class pattern on size, an attribute of the class Bag that objects are given too, is not supported yet: test it in a guard
"""A class pattern on an attribute the class has where the object has none."""


class Bag:
    size = 1


b = Bag()
b.size = 2
match b:
    case Bag(size=2):
        print("two")
