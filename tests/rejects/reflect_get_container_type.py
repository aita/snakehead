# error: 13:33: get() takes a type as type[T]
"""4.2 (B1): reflect.get() takes type[T] forms only; a container's element type is
step 2's (get_list, get_dict)."""
from snakehead import reflect


class P:
    def __init__(self) -> None:
        self.xs = [1]


def f(p: P) -> list[int]:
    return reflect.get(p, "xs", list)
