# error: 3:1: module variable x has no value

x: int


def f() -> None:
    global x
    x = 3


f()
print(x)
