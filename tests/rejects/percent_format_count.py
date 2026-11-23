# error: 3:12: not all arguments converted during string formatting
def f(n: int) -> str:
    return "%d" % (n, n)
