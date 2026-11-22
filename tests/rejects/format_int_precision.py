# error: 3:15: format spec ".2d": precision not allowed in integer format specifier
def f(n: int) -> str:
    return f"{n:.2d}"
