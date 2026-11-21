# error: 3:15: the precision of .Nf must be at most 100
def f(x: float) -> str:
    return f"{x:.99999999999999999999f}"
