# error: 3:26: isinstance() with a type that is not a member of int | str
def f(v: int | str) -> bool:
    return isinstance(v, float)
