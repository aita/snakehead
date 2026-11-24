# error: 8:15: unsupported operand types int | None and int
def total(x: int | None) -> int:
    try:
        if x is None:
            return 0
        return x * 2
    finally:
        print(x + 1)   # the return above runs this with x None
