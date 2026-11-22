# error: 3:23: isinstance() is supported only on a union yet (this is int)
def f(v: int) -> bool:
    return isinstance(v, int)
