# error: 4:23: isinstance() is supported only on an object or a union yet (this is int)
# (isinstance(v, int) of an int is True, as mypy reads it; another type is not supported yet)
def f(v: int) -> bool:
    return isinstance(v, str)
