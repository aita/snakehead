# snakehead: mode=python
"""What a method gives, by the methods of its family that give something; a class that a function gives, imported in it."""


def suite(name):
    from sums import Sums

    return Sums


def dot():
    from sums import Dot

    return Dot


class Run:
    def __init__(self, name):
        self.name = name
        self.suite = suite(name)
        self.count = 0

    def go(self, n):
        self.count += 1
        return self.measure(self.suite(), n)

    def measure(self, bench, n):
        return bench.loop(n)


def shapes():
    from base import Shape
    from sums import Own, Square

    print(Own().loop(1), Own().loop(0))
    for s in [Square(3), dot()(), Shape()]:
        try:
            print(s.told())
        except NotImplementedError as e:
            print("no area:", e)


print(Run("sums").go(3))
shapes()
