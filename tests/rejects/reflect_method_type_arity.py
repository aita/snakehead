# error: 6:10: reflect.Method1 takes the return type and one parameter type
"""reflect.Method1 takes the return type and one parameter type."""
from snakehead import reflect


def g(m: reflect.Method1[int]) -> None:
    pass
