# error: 3:15: format spec "q": unknown format code 'q' for a float
def f(x: float) -> str:
    return f"{x:q}"
