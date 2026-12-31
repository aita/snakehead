# error: 7:9: name 'x' is used prior to nonlocal declaration
def f() -> None:
    x = 1

    def g() -> None:
        print(x)
        nonlocal x
    g()


f()
