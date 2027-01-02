# snakehead: mode=python
"""Methods that say nothing of what a call gives: abstract ones without a body, and ones that only raise."""
from abc import abstractmethod


class Benchmark:
    @abstractmethod
    def benchmark(self):
        pass

    @abstractmethod
    def verify(self, result):
        """Whether the result is right."""

    def loop(self, n):
        for _ in range(n):
            if not self.verify(self.benchmark()):
                return False
        return True


class Shape:
    def area(self):
        raise NotImplementedError(type(self).__name__)

    def name(self):
        return "shape"

    def told(self):
        return self.name() + ": " + str(self.area() + 1)
