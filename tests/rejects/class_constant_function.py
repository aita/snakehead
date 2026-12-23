# error: 10:13: A.key, a function, read through an object is not supported: CPython binds it to the object, as a method; read it on the class (A.key)
"""CPython binds a function of the class read through an object to it, as a method."""
from collections.abc import Callable


class A:
    key: Callable[[int], int] = lambda x: x + 1

    def f(self) -> int:
        k = self.key
        return k(3)


print(A().f())
