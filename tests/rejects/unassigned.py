# error: 5:12: b may be used before it is assigned
def f(a: int) -> int:
    if a > 0:
        b = 1
    return b
