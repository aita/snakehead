# error: 6:5: Expression is of type "int", not "Any"
from typing import Any, assert_type


def f(x: int) -> None:
    assert_type(x, Any)
