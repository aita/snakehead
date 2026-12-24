# error: 4:5: Sequence is supported as the type of a parameter of a module's function or a method, alone or with None, or as its type parameter's bound: write list[T] or tuple[T, ...] here
from collections.abc import Sequence

xs: Sequence[int] = [1]
print(xs)
