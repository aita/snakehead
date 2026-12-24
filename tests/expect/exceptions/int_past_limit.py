# expect: ValueError: <exception str() failed>
def f(n: int) -> None:
    raise ValueError(n)


f(10**5000)
