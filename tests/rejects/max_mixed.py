# error: 3:19: max() mixing int and float: CPython gives either type back
def f(a: int, b: float) -> float:
    return max(a, b)
