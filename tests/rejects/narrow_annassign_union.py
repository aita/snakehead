# error: 5:15: unsupported operand types float | int and int: a float has no bitwise operators
def f(x: int | float, v: int | float) -> None:
    if isinstance(x, int):
        x: int | float = v
        print(x << 2)
