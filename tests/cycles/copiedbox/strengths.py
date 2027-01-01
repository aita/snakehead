# snakehead: mode=python
"""Its class is public, so a copy of Shelf.put can name it (_Strength had none)."""
from shelf import Shelf


class Strength:
    def __init__(self, n):
        self.n = n

    def weaker(self, other):
        return self.n > other.n


numbers = Shelf()
numbers.put(0, 3)
numbers.put(1, 5)
strengths = Shelf()
strengths.put(0, Strength(numbers.at(0)))
strengths.put(1, Strength(numbers.at(1)))
print(strengths.at(1).weaker(strengths.at(0)))
