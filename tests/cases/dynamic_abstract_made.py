# snakehead: mode=python
# An object of an abstract class: a TypeError as the program runs.
import abc
class Shape(abc.ABC):
    @abc.abstractmethod
    def area(self): ...
    @property
    @abc.abstractmethod
    def name(self): ...
    def describe(self): return f"{self.name} of area {self.area():.2f}"
class Circle(Shape):
    def __init__(self, r): self.r = r
    def area(self): return 3.14159 * self.r ** 2
    @property
    def name(self): return "circle"
class Bad(Shape): pass
print(Circle(2).describe())
try: Shape()
except TypeError as e: print(e)
try: Bad()
except TypeError as e: print(e)
