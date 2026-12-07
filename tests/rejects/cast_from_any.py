# error: 6:22: cast() of an Any is not supported
from typing import Any, cast


def f(v: Any) -> int:
    return cast(int, v)
