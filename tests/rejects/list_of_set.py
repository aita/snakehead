# error: 3:12: list() of a set[int] is not supported yet
def f(s: set[int]) -> list[int]:
    return list(s)
