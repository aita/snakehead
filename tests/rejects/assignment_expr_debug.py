# error: 3:13: cannot assign to __debug__ (CPython's SyntaxError)
def f() -> bool:
    return (__debug__ := 1) > 0
