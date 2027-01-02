# snakehead: mode=python
import abc
class Shape(abc.ABC):
    @abc.abstractmethod
    def area(self): ...
class Base(abc.ABC):
    @property
    @abc.abstractmethod
    def name(self): ...
    def __init__(self, n): self.n = n
