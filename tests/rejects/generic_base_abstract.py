# error: 15:7: Can't instantiate abstract class Half without an implementation for abstract method 'get'
"""A class that leaves an abstract method of its generic base without an implementation."""
from abc import ABC, abstractmethod


class Source[T](ABC):
    @abstractmethod
    def get(self) -> T: ...


class Half(Source[int]):
    pass


print(Half() is None)
