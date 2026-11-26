# error: 3:23: isinstance() is supported only on an object or a union yet (this is int)
def f(v: int) -> bool:
    return isinstance(v, int)
