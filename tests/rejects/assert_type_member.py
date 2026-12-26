# error: 6:5: Expression is of type "int | str", not "int"
from typing import Any, assert_type


def f(x: int | str) -> None:
    assert_type(x, int)
