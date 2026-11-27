# error: 3:11: creating the built-in exception ValueError is not supported
def f(n: int) -> None:
    err = ValueError("bad")
    print(n, err)
