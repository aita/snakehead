# error: 5:12: except () catches nothing
def f(xs: list[int]) -> int:
    try:
        return xs[0]
    except ():
        return 0
