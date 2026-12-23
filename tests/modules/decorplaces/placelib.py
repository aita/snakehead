"""A plain function on the line of a decorator of the module that imports it."""

#
#
#
#
#
#
#
#
def f(x: int) -> int:
    if x > 1:
        raise ValueError(x)
    return x
