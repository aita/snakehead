# error: 9:9: `as e` of a name declared nonlocal is not supported
def h() -> None:
    e: Exception = ValueError("first")

    def g() -> None:
        nonlocal e
        try:
            raise ValueError("b")
        except ValueError as e:
            pass

    g()
    print(e)


h()
