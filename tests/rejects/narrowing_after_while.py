# error: 6:12: unsupported operand types int | str and str
def last(v: int | str) -> str:
    while isinstance(v, int):
        v = str(v)
    # mypy narrows v to a str here (the loop's condition is false); snakehead does not
    return v + "!"
