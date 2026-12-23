# error: 7:9: expected int | None, got bool: a bool where an int is expected is not supported yet
# mypy accepts a bool where an int is expected (bool derives from int); a compiled int cannot
# hold a bool, which CPython keeps (f(True) prints True), so it is rejected for now, saying how
# to write it.
def f(x: int | None) -> int:
    return 0 if x is None else x
print(f(True))
