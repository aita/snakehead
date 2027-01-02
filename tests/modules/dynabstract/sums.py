# snakehead: mode=python
from base import Benchmark, Shape

LIMIT = [100, 3]


class Sums(Benchmark):
    def benchmark(self):
        total = 0
        for i in range(LIMIT[0]):
            total += i * LIMIT[1]
        return total

    def verify(self, result):
        return result == 14850


class Own(Sums):
    """Its own loop: the methods the base's calls only raise."""

    def loop(self, n):
        return n > 0

    def benchmark(self):
        raise Exception("never reached")

    def verify(self, result):
        raise Exception("never reached")


class Square(Shape):
    def __init__(self, n):
        self.n = n

    def area(self):
        return self.n * self.n


class Dot(Shape):
    def area(self):
        return 0

    def name(self):
        return "dot"
