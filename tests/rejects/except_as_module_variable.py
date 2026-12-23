# error: 10:11: module variable e may be unbound here
e = ValueError("first")
try:
    raise ValueError("b")
except ValueError as e:
    pass


def f() -> None:
    print(e)


f()
