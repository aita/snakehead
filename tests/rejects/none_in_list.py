# error: 7:11: a list of None is not supported
def g() -> None:
    pass


def f() -> None:
    xs = [g()]
