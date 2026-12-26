# error: 6:5: Expression is of type "dict[str, int]", not "dict[str, float]"
from typing import Any, assert_type


def f(x: dict[str, int]) -> None:
    assert_type(x, dict[str, float])
