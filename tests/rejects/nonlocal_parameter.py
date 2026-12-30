# error: 6:9: name 'x' is parameter and nonlocal
def f() -> None:
    x = 1

    def g(x: int) -> None:
        nonlocal x
    g(x)


f()
