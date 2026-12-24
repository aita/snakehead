# error: 2:19: from types import EllipsisType is not supported yet: `...` is no value here; write None
from types import EllipsisType


def f(x: int | EllipsisType = ...) -> int:
    return 0 if isinstance(x, EllipsisType) else x


print(f())
