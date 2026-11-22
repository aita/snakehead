# error: 2:10: bool derives from int: isinstance could not tell them apart in a union
def f(v: int | bool) -> None:
    pass
