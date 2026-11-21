# error: 5:12: except IndexError: this is a fault
def f(xs: list[int]) -> int:
    try:
        return xs[3]
    except IndexError:
        return 0
