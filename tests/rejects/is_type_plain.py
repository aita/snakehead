# error: 4:23: is_type() takes a container's type
from snakehead.types import is_type
def f(x: object) -> bool:
    return is_type(x, int)
