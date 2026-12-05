# error: 4:14: printing a ValueError is not supported yet
def f(n: int) -> None:
    err = ValueError("bad")
    print(n, err)
