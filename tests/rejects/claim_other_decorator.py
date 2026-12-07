# error: 6:2: function decorators are not supported yet
from snakehead import noalloc, narrow


@noalloc
@narrow
def f(x: int) -> int:
    return x
