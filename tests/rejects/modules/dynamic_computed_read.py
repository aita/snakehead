# error: 13:13: A.run, which dynamic code of the program gives objects another value of, cannot be read from typed code yet: call it
from collections.abc import Callable

from lib.stores_computed import A, patch


def apply(f: Callable[[], str]) -> str:
    return f()


a = A()
patch(a, "ru")
print(apply(a.run))
