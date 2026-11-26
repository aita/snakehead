# error: 6:17: an Any value must be narrowed before passing it to round()
from typing import Any


def g(x: Any) -> None:
    print(round(x))
