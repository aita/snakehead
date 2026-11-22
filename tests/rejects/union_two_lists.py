# error: 2:10: two list types in a union: isinstance could not tell them apart
def f(v: list[int] | list[str]) -> None:
    pass
