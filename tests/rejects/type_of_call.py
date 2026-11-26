# error: 7:17: type() of a int is supported on a name, a field or a literal yet
def g() -> int:
    return 3


def f() -> str:
    return type(g()).__name__
