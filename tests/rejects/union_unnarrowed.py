# error: 3:12: unsupported operand types int | str and int
def f(v: int | str) -> int:
    return v + 1
