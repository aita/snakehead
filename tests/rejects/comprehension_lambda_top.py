# error: 5:32: k is a comprehension's variable: a closure sharing it is not supported yet
from typing import Callable

# CPython's lambdas all read the comprehension's one k (2, 2, 2)
fs: list[Callable[[], int]] = [lambda: k for k in range(3)]
print([f() for f in fs])
