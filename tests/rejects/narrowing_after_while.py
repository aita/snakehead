# error: 8:12: unsupported operand types int | str and str
def last(v: int | str) -> str:
    while isinstance(v, int):
        if v > 5:
            break
        v = str(v)
    # mypy refuses this too: the break leaves the loop with an int
    return v + "!"
