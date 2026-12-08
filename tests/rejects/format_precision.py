# error: 3:15: Too many decimal digits in format string
def f(x: float) -> str:
    return f"{x:.99999999999999999999f}"
