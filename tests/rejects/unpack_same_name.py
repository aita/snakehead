# error: 3:5: a name assigned twice in one unpacking
def f() -> int:
    x, x = 1, 2
    return x
