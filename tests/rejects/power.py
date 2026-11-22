# error: 3:12: int ** int needs a constant exponent (its sign decides whether CPython gives an int or a float): write float(a) ** b for a float
def f(a: int, n: int) -> int:
    return a ** n
