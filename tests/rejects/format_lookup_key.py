# error: 3:12: the lookup [x] in a format field on a list[int] is not supported
def f(xs: list[int]) -> str:
    return "{0[x]}".format(xs)
