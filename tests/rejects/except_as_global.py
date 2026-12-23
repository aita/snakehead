# error: 9:5: `as e` of a name declared global is not supported
e: Exception = ValueError("first")


def g() -> None:
    global e
    try:
        raise ValueError("b")
    except ValueError as e:
        pass


def f() -> None:
    print(e)


g()
f()
