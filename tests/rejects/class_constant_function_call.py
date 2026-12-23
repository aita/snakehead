# error: 10:7: A.key, a function, read through an object is not supported: CPython binds it to the object, as a method; read it on the class (A.key)
"""CPython binds a function of the class called through an object to it, as a method."""
from collections.abc import Callable


class A:
    key: Callable[[int], int] = lambda x: x + 1


print(A().key(3))
